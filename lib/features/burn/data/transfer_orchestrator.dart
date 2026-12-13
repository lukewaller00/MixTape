/// Complete cross-platform BurnDrop transfer protocol orchestrator
/// (`docs/TRANSFER_PROTOCOL.md` §2 & §5).
///
/// Drives both Sender (Server) and Receiver (Client) over any
/// [DataPlaneTransport] (Dart TCP Socket, Pigeon P2P byte-pipe, or in-memory
/// test pipe) with:
/// - 66-byte plaintext `0x01 HELLO` + anti-reflection & OOB pubkey pinning
/// - Transcript-bound `HKDF-SHA256` directional `ChaCha20-Poly1305` AEAD + 6-digit SAS
/// - `0x02 ALBUM_OFFER` validation, free-space check, duplicate policy decision
/// - `0x03 OFFER_ACCEPT` (`accepted==0` clean cancel, `resume_file_index==track_count` skip)
/// - `0x04 FILE_CHUNK` (256 KiB) + `0x05 FILE_ACK` checkpointing & throughput/ETA
/// - Mid-stream disconnect -> `pausedResumable` with exact byte-offset resume
/// - Full-file `0..EOF` streaming SHA-256 verification + atomic library commit
/// - `0x06 BURN_COMPLETE` / `0xFF ERROR` handling.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;
import 'package:meta/meta.dart';

import '../../../core/models/models.dart';
import '../../../core/storage/library_storage.dart';
import '../domain/burn_ports.dart';
import '../domain/protocol_constants.dart';
import '../domain/transfer_models.dart';
import '../domain/transfer_state.dart';
import 'crypto_engine.dart';
import 'data_plane_transport.dart';
import 'staging_manager.dart';
import 'wire_codec.dart';

/// Cooperative cancellation token checked across I/O and chunk loops.
class TransferCancelToken {
  bool _cancelled = false;
  String? _reason;
  final Completer<void> _completer = Completer<void>();

  bool get isCancelled => _cancelled;
  String? get reason => _reason;
  Future<void> get onCancel => _completer.future;

  void cancel([String reason = 'Cancelled by user']) {
    if (_cancelled) return;
    _cancelled = true;
    _reason = reason;
    if (!_completer.isCompleted) {
      _completer.complete();
    }
  }
}

/// Receiver UI decision on an incoming [PendingIncomingOffer].
@immutable
class OfferDecision {
  const OfferDecision.accept({
    this.duplicatePolicy = DuplicatePolicy.keepBoth,
    this.replaceAlbumId,
  }) : accepted = true;

  const OfferDecision.decline()
      : accepted = false,
        duplicatePolicy = DuplicatePolicy.keepBoth,
        replaceAlbumId = null;

  final bool accepted;
  final DuplicatePolicy duplicatePolicy;
  final String? replaceAlbumId;
}

/// Fatal protocol, cryptographic, disk-space, or integrity failure.
class TransferFailedException implements Exception {
  const TransferFailedException(this.code, this.message, {this.cause});

  final TransferErrorCode code;
  final String message;
  final Object? cause;

  TransferFailure toFailure() => TransferFailure(code, message);

  @override
  String toString() => 'TransferFailedException(${code.wireName}): $message';
}

/// Sealed outcome for [TransferOrchestrator.runSender].
sealed class SendOutcome {
  const SendOutcome();
}

class SendCompleted extends SendOutcome {
  const SendCompleted(this.result);
  final SendAlbumResult result;
}

class SendPaused extends SendOutcome {
  const SendPaused({
    required this.sessionId,
    required this.lastAckedPoint,
    required this.reason,
  });
  final String sessionId;
  final ResumePoint lastAckedPoint;
  final String reason;
}

class SendCancelled extends SendOutcome {
  const SendCancelled(this.reason);
  final String reason;
}

/// Sealed outcome for [TransferOrchestrator.runReceiver].
sealed class ReceiveOutcome {
  const ReceiveOutcome();
}

class ReceiveCompleted extends ReceiveOutcome {
  const ReceiveCompleted(this.result);
  final ReceivedAlbumResult result;
}

class ReceivePaused extends ReceiveOutcome {
  const ReceivePaused({
    required this.sessionId,
    required this.resumePoint,
    required this.bytesTransferred,
    required this.reason,
  });
  final String sessionId;
  final ResumePoint resumePoint;
  final int bytesTransferred;
  final String reason;
}

class ReceiveCancelled extends ReceiveOutcome {
  const ReceiveCancelled(this.reason);
  final String reason;
}

/// Sliding-window throughput estimator (MB/s & ETA).
class _ThroughputMeter {
  _ThroughputMeter() : _watch = Stopwatch()..start();

  final Stopwatch _watch;
  final List<({int elapsedMs, int bytes})> _samples = [];
  static const int _windowMs = 2500;

  double record(int chunkBytes) {
    final now = _watch.elapsedMilliseconds;
    _samples.add((elapsedMs: now, bytes: chunkBytes));
    final cutoff = now - _windowMs;
    while (_samples.length > 1 && _samples.first.elapsedMs < cutoff) {
      _samples.removeAt(0);
    }
    if (_samples.isEmpty) return 0;
    final total = _samples.fold<int>(0, (sum, s) => sum + s.bytes);
    final spanMs = (now - _samples.first.elapsedMs).clamp(50, _windowMs);
    return total / (spanMs / 1000.0);
  }
}

/// Callback invoked on Receiver when a validated `ALBUM_OFFER` arrives.
typedef OfferApprovalCallback = Future<OfferDecision> Function(
  PendingIncomingOffer pendingOffer,
);

/// Executes the BurnDrop v1 binary wire protocol for Sender and Receiver roles.
class TransferOrchestrator {
  TransferOrchestrator({
    BurnCryptoEngine? crypto,
    this.chunkSize = BurnProtocol.chunkSize,
    this.ackInterval = BurnProtocol.ackInterval,
    this.handshakeTimeout = BurnProtocol.handshakeTimeout,
    this.offerDecisionTimeout = BurnProtocol.offerDecisionTimeout,
    this.idleTimeout = BurnProtocol.idleTimeout,
  }) : _crypto = crypto ?? BurnCryptoEngine();

  final BurnCryptoEngine _crypto;
  final int chunkSize;
  final int ackInterval;
  final Duration handshakeTimeout;
  final Duration offerDecisionTimeout;
  final Duration idleTimeout;

  // -------------------------------------------------------------------------
  // SENDER (Server) — listens on data plane, responds to Client HELLO
  // -------------------------------------------------------------------------

  Future<SendOutcome> runSender({
    required DataPlaneTransport transport,
    required OutgoingAlbum outgoing,
    required String sessionId,
    c.SimpleKeyPair? localKeyPair,
    Uint8List? expectedPeerPublicKey,
    Uint8List? oobBlePsk,
    bool allowZeroSessionIdJoin = true,
    String? peerName,
    PeerOs peerOs = PeerOs.unknown,
    TransferSessionRepository? sessionRepository,
    void Function(TransferState state)? onStateChange,
    void Function(String sasCode)? onSasReady,
    void Function(TransferProgressSnapshot progress)? onProgress,
    TransferCancelToken? cancelToken,
  }) async {
    final token = cancelToken ?? TransferCancelToken();
    final sm = TransferStateMachine(initial: TransferState.dataPlaneConnecting);
    void move(TransferState next) {
      if (sm.tryTransition(next)) {
        onStateChange?.call(next);
      }
    }

    onStateChange?.call(sm.state);
    final channel = FrameChannel(transport);
    final sessionIdBytes = SessionIdCodec.parseToBytes(sessionId);
    final keyPair = localKeyPair ?? await _crypto.generateKeyPair();
    final pubS = await _crypto.extractPublicKeyBytes(keyPair);
    final now = DateTime.now().toUtc();

    // Persist initial send session record if repository supplied.
    await _safeUpsertSession(
      sessionRepository,
      TransferSessionRecord(
        sessionId: sessionId,
        direction: TransferDirection.send,
        peerName: peerName,
        peerOs: peerOs.dbValue,
        albumId: outgoing.albumId,
        albumTitle: outgoing.manifest.albumTitle,
        contentFingerprint: outgoing.manifest.contentFingerprint,
        state: TransferSessionStates.dataPlaneConnecting,
        totalBytes: outgoing.manifest.totalBytes,
        manifestJson: outgoing.manifest.toJsonString(),
        createdAt: now,
        updatedAt: now,
        expiresAt: now.add(BurnProtocol.stagingRetention),
      ),
    );

    var lastAckPoint = ResumePoint.start;
    String? sasCode;

    try {
      // 1. Read Client HELLO (plaintext).
      final cFrame = await _readOrCancel(
        channel,
        timeout: handshakeTimeout,
        cancelToken: token,
      );
      if (cFrame.type == MessageType.error) {
        final err = ErrorMessage.decode(cFrame.payload);
        throw TransferFailedException(err.code, err.message);
      }
      if (cFrame.type != MessageType.hello) {
        await channel.trySendError(
          TransferErrorCode.protocolViolation,
          'Expected HELLO, got ${cFrame.type.name}',
        );
        throw TransferFailedException(
          TransferErrorCode.protocolViolation,
          'Expected HELLO, got ${cFrame.type.name}',
        );
      }

      final HelloMessage cHello;
      try {
        cHello = HelloMessage.decode(cFrame.payload);
      } on WireProtocolException catch (e) {
        await channel.trySendError(e.code, e.message);
        throw TransferFailedException(e.code, e.message, cause: e);
      }

      // Anti-reflection check: Client MUST be receiver.
      if (cHello.role != BurnRole.receiver) {
        await channel.trySendError(
          TransferErrorCode.protocolViolation,
          'HELLO role reflection rejected (expected receiver)',
        );
        throw const TransferFailedException(
          TransferErrorCode.protocolViolation,
          'HELLO role reflection rejected',
        );
      }

      // Session ID validation: exact match OR 16x 0x00 Radar join when armed.
      final clientSentZeroSid = SessionIdCodec.isAllZero(cHello.sessionIdBytes);
      if (!clientSentZeroSid &&
          !BurnCryptoEngine.constantTimeEquals(
            cHello.sessionIdBytes,
            sessionIdBytes,
          )) {
        await channel.trySendError(
          TransferErrorCode.sessionUnknown,
          'Unknown session_id',
        );
        throw const TransferFailedException(
          TransferErrorCode.sessionUnknown,
          'Peer requested unknown session_id',
        );
      }
      if (clientSentZeroSid && !allowZeroSessionIdJoin) {
        await channel.trySendError(
          TransferErrorCode.sessionUnknown,
          'Zero session_id not permitted for this session',
        );
        throw const TransferFailedException(
          TransferErrorCode.sessionUnknown,
          'Zero session_id not permitted',
        );
      }

      // Constant-time OOB client pubkey pinning (when BLE handshake supplied pubC).
      if (expectedPeerPublicKey != null &&
          !BurnCryptoEngine.constantTimeEquals(
            cHello.publicKey,
            expectedPeerPublicKey,
          )) {
        await channel.trySendError(
          TransferErrorCode.authFailed,
          'Client public key mismatch',
        );
        throw const TransferFailedException(
          TransferErrorCode.authFailed,
          'Client public key pin mismatch',
        );
      }

      // 2. Send Server HELLO (plaintext, exact 66 bytes).
      final nonceS = _crypto.randomBytes(BurnProtocol.connectionNonceBytes);
      final sHello = HelloMessage(
        protocolVersion: BurnProtocol.version,
        role: BurnRole.sender,
        sessionIdBytes: sessionIdBytes,
        publicKey: pubS,
        connectionNonce: nonceS,
      );
      final sHelloRaw = sHello.encode();
      await channel.sendFrame(MessageType.hello, sHelloRaw, flush: true);

      // 3. Derive transcript-bound directional keys & enable ChaCha20-Poly1305 AEAD.
      final keys = await _crypto.deriveDataPlaneKeys(
        localKeyPair: keyPair,
        remotePublicKey: cHello.publicKey,
        clientHello66: cFrame.payload,
        serverHello66: sHelloRaw,
        oobBlePsk: oobBlePsk,
      );
      sasCode = keys.sasCode;
      onSasReady?.call(sasCode);
      channel.enableEncryption(keys.createCipherFor(BurnRole.sender));

      // 4. Send AEAD-encrypted ALBUM_OFFER.
      final offerPayload = AlbumOfferCodec.encode(
        AlbumOffer(
          manifest: outgoing.manifest,
          coverBytes: outgoing.coverBytes,
        ),
      );
      await channel.sendFrame(MessageType.albumOffer, offerPayload, flush: true);

      // 5. Await OFFER_ACCEPT (or ERROR).
      final acceptFrame = await _readOrCancel(
        channel,
        timeout: offerDecisionTimeout,
        cancelToken: token,
      );
      if (acceptFrame.type == MessageType.error) {
        final err = ErrorMessage.decode(acceptFrame.payload);
        if (err.code == TransferErrorCode.userCancelled ||
            err.code == TransferErrorCode.offerDeclined) {
          move(TransferState.cancelled);
          await _safeUpdateState(
            sessionRepository,
            sessionId,
            TransferSessionStates.cancelled,
          );
          return SendCancelled(err.message);
        }
        throw TransferFailedException(err.code, err.message);
      }
      if (acceptFrame.type != MessageType.offerAccept) {
        await channel.trySendError(
          TransferErrorCode.protocolViolation,
          'Expected OFFER_ACCEPT, got ${acceptFrame.type.name}',
        );
        throw TransferFailedException(
          TransferErrorCode.protocolViolation,
          'Expected OFFER_ACCEPT, got ${acceptFrame.type.name}',
        );
      }

      final accept = OfferAcceptCodec.decode(acceptFrame.payload);

      // Clean decline (`accepted == 0`).
      if (!accept.accepted) {
        move(TransferState.cancelled);
        await _safeUpdateState(
          sessionRepository,
          sessionId,
          TransferSessionStates.cancelled,
        );
        return const SendCancelled('Receiver declined album offer');
      }

      // Bounds check resume coordinates (`TRANSFER_PROTOCOL.md` §5).
      final trackCount = outgoing.manifest.trackCount;
      if (accept.resumeFileIndex > trackCount ||
          (accept.resumeFileIndex == trackCount &&
              accept.resumeByteOffset != 0) ||
          (accept.resumeFileIndex < trackCount &&
              accept.resumeByteOffset >
                  outgoing.manifest.tracks[accept.resumeFileIndex].sizeBytes)) {
        await channel.trySendError(
          TransferErrorCode.protocolViolation,
          'Resume coordinates out of bounds (${accept.resumeFileIndex}, ${accept.resumeByteOffset})',
        );
        throw const TransferFailedException(
          TransferErrorCode.protocolViolation,
          'Receiver sent out-of-bounds resume coordinates',
        );
      }

      lastAckPoint = ResumePoint(
        accept.resumeFileIndex,
        accept.resumeByteOffset,
      );
      var bytesSentThisConnection = 0;

      // Edge case: `resume_file_index == track_count` & offset 0 -> skip straight
      // to `verifying` and await `BURN_COMPLETE` with ZERO FILE_CHUNK frames!
      if (accept.resumeFileIndex == trackCount) {
        move(TransferState.verifying);
        onProgress?.call(
          TransferProgressSnapshot(
            totalBytes: outgoing.manifest.totalBytes,
            transferredBytes: outgoing.manifest.totalBytes,
            currentFileIndex: trackCount > 0 ? trackCount - 1 : 0,
            fileCount: trackCount,
            currentTrackTitle:
                trackCount > 0 ? outgoing.manifest.tracks.last.title : '',
          ),
        );
        final completeFrame = await _readOrCancel(
          channel,
          timeout: idleTimeout,
          cancelToken: token,
        );
        return await _handleSenderBurnComplete(
          frame: completeFrame,
          sessionId: sessionId,
          bytesSent: 0,
          sasCode: sasCode,
          sessionRepository: sessionRepository,
          move: move,
        );
      }

      // 6. Stream FILE_CHUNKs starting at `(resumeFileIndex, resumeByteOffset)`
      // while concurrently reading inbound FILE_ACK / BURN_COMPLETE / ERROR.
      move(TransferState.burning);
      await _safeUpdateProgress(
        sessionRepository,
        sessionId,
        resumeFileIndex: accept.resumeFileIndex,
        resumeByteOffset: accept.resumeByteOffset,
        bytesTransferred: outgoing.manifest.bytesBefore(accept.resumeFileIndex) +
            accept.resumeByteOffset,
        state: TransferSessionStates.burning,
      );

      final burnCompleteCompleter = Completer<RawFrame>();
      Object? inboundFatalError;
      bool inboundPausedDisconnect = false;
      final meter = _ThroughputMeter();
      final lastTrackIndex = trackCount - 1;
      final lastTrackSize = outgoing.manifest.tracks[lastTrackIndex].sizeBytes;

      // Single inbound reader loop while burning + verifying.
      final readerDone = () async {
        try {
          while (!burnCompleteCompleter.isCompleted) {
            final frame = await channel.readFrame(timeout: idleTimeout);
            if (frame.type == MessageType.fileAck) {
              final ack = FileAckMessage.decode(frame.payload);
              lastAckPoint = ResumePoint(ack.fileIndex, ack.committedOffset);
              final confirmedAlbumBytes =
                  outgoing.manifest.bytesBefore(ack.fileIndex) +
                      ack.committedOffset;
              await _safeUpdateProgress(
                sessionRepository,
                sessionId,
                resumeFileIndex: ack.fileIndex,
                resumeByteOffset: ack.committedOffset,
                bytesTransferred: confirmedAlbumBytes,
                state: TransferSessionStates.burning,
              );
              // Transition burning -> verifying ONLY once Receiver ACKs final EOF!
              if (ack.fileIndex == lastTrackIndex &&
                  ack.committedOffset == lastTrackSize) {
                move(TransferState.verifying);
              }
            } else if (frame.type == MessageType.burnComplete ||
                frame.type == MessageType.error) {
              if (!burnCompleteCompleter.isCompleted) {
                burnCompleteCompleter.complete(frame);
              }
              return;
            } else {
              throw WireProtocolException(
                TransferErrorCode.protocolViolation,
                'Unexpected frame ${frame.type.name} during burn',
              );
            }
          }
        } on WireDisconnectedException catch (e) {
          inboundPausedDisconnect = true;
          inboundFatalError = e;
          if (!burnCompleteCompleter.isCompleted) {
            burnCompleteCompleter.completeError(e);
          }
        } on WireTimeoutException catch (e) {
          inboundPausedDisconnect = true;
          inboundFatalError = e;
          if (!burnCompleteCompleter.isCompleted) {
            burnCompleteCompleter.completeError(e);
          }
        } catch (e) {
          inboundFatalError = e;
          if (!burnCompleteCompleter.isCompleted) {
            burnCompleteCompleter.completeError(e);
          }
        }
      }();

      // Suppress unhandled error if sender aborts before awaiting burnComplete.
      burnCompleteCompleter.future.ignore();

      var stopStreamingEarly = false;
      for (var i = accept.resumeFileIndex;
          i < trackCount && !stopStreamingEarly;
          i++) {
        final track = outgoing.manifest.tracks[i];
        final file = outgoing.trackFiles[i];
        final startOffset =
            (i == accept.resumeFileIndex) ? accept.resumeByteOffset : 0;
        var offset = startOffset;
        final baseAlbumBytes = outgoing.manifest.bytesBefore(i);

        final raf = await file.open(mode: FileMode.read);
        try {
          if (startOffset > 0) {
            await raf.setPosition(startOffset);
          }
          while (offset < track.sizeBytes) {
            if (token.isCancelled) {
              await channel.trySendError(
                TransferErrorCode.userCancelled,
                token.reason ?? 'Cancelled by sender',
              );
              move(TransferState.cancelled);
              await _safeUpdateState(
                sessionRepository,
                sessionId,
                TransferSessionStates.cancelled,
              );
              return SendCancelled(token.reason ?? 'Cancelled by sender');
            }
            if (burnCompleteCompleter.isCompleted) {
              stopStreamingEarly = true;
              break;
            }
            if (inboundFatalError != null) {
              throw inboundFatalError!;
            }

            final remaining = track.sizeBytes - offset;
            final toRead = remaining < chunkSize ? remaining : chunkSize;
            final chunk = await raf.read(toRead);
            if (chunk.isEmpty) {
              throw TransferFailedException(
                TransferErrorCode.internal,
                'Unexpected EOF reading source track $i at offset $offset',
              );
            }

            final chunkMsg = FileChunkMessage(
              fileIndex: i,
              byteOffset: offset,
              bytes: chunk,
            );
            final isEof = (offset + chunk.length) >= track.sizeBytes;
            try {
              await channel.sendFrame(
                MessageType.fileChunk,
                chunkMsg.encode(),
                flush: isEof,
              );
            } on Object {
              // Give the inbound reader a microtask to deliver any final
              // BURN_COMPLETE(hashMismatch) or ERROR frame before treating
              // this write failure as a mid-stream disconnect.
              await Future<void>.delayed(const Duration(milliseconds: 20));
              if (burnCompleteCompleter.isCompleted &&
                  inboundFatalError == null) {
                stopStreamingEarly = true;
                break;
              }
              rethrow;
            }

            offset += chunk.length;
            bytesSentThisConnection += chunk.length;
            final bps = meter.record(chunk.length);
            onProgress?.call(
              TransferProgressSnapshot(
                totalBytes: outgoing.manifest.totalBytes,
                transferredBytes: baseAlbumBytes + offset,
                currentFileIndex: i,
                fileCount: trackCount,
                currentTrackTitle: track.title,
                currentFileBytes: offset,
                currentFileSize: track.sizeBytes,
                bytesPerSecond: bps,
              ),
            );
          }
        } finally {
          await raf.close();
        }
      }

      if (!stopStreamingEarly) {
        try {
          await channel.flush();
        } on Object {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          if (!burnCompleteCompleter.isCompleted || inboundFatalError != null) {
            rethrow;
          }
        }
      }

      // 7. Await BURN_COMPLETE from Receiver (staying in `burning` until
      // Receiver ACKs the final EOF or delivers BURN_COMPLETE so mid-flight
      // disconnects pause cleanly instead of failing in `verifying`).
      final completeFrame = await _raceWithCancel(
        burnCompleteCompleter.future,
        token,
      );
      await readerDone.catchError((_) {});

      if (inboundPausedDisconnect && !burnCompleteCompleter.isCompleted) {
        throw const WireDisconnectedException('Connection dropped during burn');
      }

      if (sm.state == TransferState.burning) {
        move(TransferState.verifying);
      }

      return await _handleSenderBurnComplete(
        frame: completeFrame,
        sessionId: sessionId,
        bytesSent: bytesSentThisConnection,
        sasCode: sasCode,
        sessionRepository: sessionRepository,
        move: move,
      );
    } on _CancelledSignal {
      await channel.trySendError(
        TransferErrorCode.userCancelled,
        token.reason ?? 'Cancelled by sender',
      );
      move(TransferState.cancelled);
      await _safeUpdateState(
        sessionRepository,
        sessionId,
        TransferSessionStates.cancelled,
      );
      return SendCancelled(token.reason ?? 'Cancelled by sender');
    } on WireDisconnectedException catch (e) {
      if (sm.state == TransferState.burning ||
          sm.state == TransferState.verifying) {
        if (sm.canTransition(TransferState.pausedResumable)) {
          move(TransferState.pausedResumable);
          await _safeUpdateState(
            sessionRepository,
            sessionId,
            TransferSessionStates.pausedResumable,
          );
          return SendPaused(
            sessionId: sessionId,
            lastAckedPoint: lastAckPoint,
            reason: e.message,
          );
        }
      }
      move(TransferState.failed);
      await _safeUpdateState(
        sessionRepository,
        sessionId,
        TransferSessionStates.failed,
        errorCode: TransferErrorCode.timeout.wireName,
        errorMessage: e.message,
      );
      throw TransferFailedException(
        TransferErrorCode.timeout,
        e.message,
        cause: e,
      );
    } on SocketException catch (e) {
      if (sm.canTransition(TransferState.pausedResumable) &&
          sm.state == TransferState.burning) {
        move(TransferState.pausedResumable);
        await _safeUpdateState(
          sessionRepository,
          sessionId,
          TransferSessionStates.pausedResumable,
        );
        return SendPaused(
          sessionId: sessionId,
          lastAckedPoint: lastAckPoint,
          reason: e.message,
        );
      }
      move(TransferState.failed);
      await _safeUpdateState(
        sessionRepository,
        sessionId,
        TransferSessionStates.failed,
        errorCode: TransferErrorCode.timeout.wireName,
        errorMessage: e.message,
      );
      throw TransferFailedException(
        TransferErrorCode.timeout,
        e.message,
        cause: e,
      );
    } on AeadAuthenticationException catch (e) {
      move(TransferState.failed);
      await _safeUpdateState(
        sessionRepository,
        sessionId,
        TransferSessionStates.failed,
        errorCode: TransferErrorCode.authFailed.wireName,
        errorMessage: e.message,
      );
      throw TransferFailedException(
        TransferErrorCode.authFailed,
        e.message,
        cause: e,
      );
    } on WireProtocolException catch (e) {
      await channel.trySendError(e.code, e.message);
      move(TransferState.failed);
      await _safeUpdateState(
        sessionRepository,
        sessionId,
        TransferSessionStates.failed,
        errorCode: e.code.wireName,
        errorMessage: e.message,
      );
      throw TransferFailedException(e.code, e.message, cause: e);
    } on WireTimeoutException catch (e) {
      if (sm.state == TransferState.burning &&
          sm.canTransition(TransferState.pausedResumable)) {
        move(TransferState.pausedResumable);
        await _safeUpdateState(
          sessionRepository,
          sessionId,
          TransferSessionStates.pausedResumable,
        );
        return SendPaused(
          sessionId: sessionId,
          lastAckedPoint: lastAckPoint,
          reason: e.message,
        );
      }
      move(TransferState.failed);
      await _safeUpdateState(
        sessionRepository,
        sessionId,
        TransferSessionStates.failed,
        errorCode: TransferErrorCode.timeout.wireName,
        errorMessage: e.message,
      );
      throw TransferFailedException(
        TransferErrorCode.timeout,
        e.message,
        cause: e,
      );
    } on TransferFailedException catch (e) {
      move(TransferState.failed);
      await _safeUpdateState(
        sessionRepository,
        sessionId,
        TransferSessionStates.failed,
        errorCode: e.code.wireName,
        errorMessage: e.message,
      );
      rethrow;
    } finally {
      await channel.close();
    }
  }

  Future<SendOutcome> _handleSenderBurnComplete({
    required RawFrame frame,
    required String sessionId,
    required int bytesSent,
    required String? sasCode,
    required TransferSessionRepository? sessionRepository,
    required void Function(TransferState) move,
  }) async {
    if (frame.type == MessageType.error) {
      final err = ErrorMessage.decode(frame.payload);
      if (err.code == TransferErrorCode.userCancelled) {
        move(TransferState.cancelled);
        await _safeUpdateState(
          sessionRepository,
          sessionId,
          TransferSessionStates.cancelled,
        );
        return SendCancelled(err.message);
      }
      throw TransferFailedException(err.code, err.message);
    }
    if (frame.type != MessageType.burnComplete) {
      throw TransferFailedException(
        TransferErrorCode.protocolViolation,
        'Expected BURN_COMPLETE, got ${frame.type.name}',
      );
    }
    final complete = BurnCompleteMessage.decode(frame.payload);
    if (!complete.isOk) {
      throw TransferFailedException(
        TransferErrorCode.hashMismatch,
        complete.summary.isEmpty
            ? 'Receiver reported SHA-256 hash mismatch'
            : complete.summary,
      );
    }
    move(TransferState.completed);
    await _safeUpdateState(
      sessionRepository,
      sessionId,
      TransferSessionStates.completed,
    );
    return SendCompleted(
      SendAlbumResult(
        sessionId: sessionId,
        bytesSent: bytesSent,
        summary: complete.summary,
        sasCode: sasCode,
      ),
    );
  }

  // -------------------------------------------------------------------------
  // RECEIVER (Client) — connects to Sender and speaks first
  // -------------------------------------------------------------------------

  Future<ReceiveOutcome> runReceiver({
    required DataPlaneTransport transport,
    required BurnStagingManager stagingManager,
    required BurnLibraryGateway libraryGateway,
    required OfferApprovalCallback onOfferReceived,
    String? sessionId,
    c.SimpleKeyPair? localKeyPair,
    Uint8List? expectedPeerPublicKey,
    Uint8List? oobBlePsk,
    String? fallbackPeerName,
    PeerOs peerOs = PeerOs.unknown,
    TransferSessionRepository? sessionRepository,
    void Function(TransferState state)? onStateChange,
    void Function(String sasCode)? onSasReady,
    void Function(TransferProgressSnapshot progress)? onProgress,
    TransferCancelToken? cancelToken,
  }) async {
    final token = cancelToken ?? TransferCancelToken();
    final sm = TransferStateMachine(initial: TransferState.dataPlaneConnecting);
    void move(TransferState next) {
      if (sm.tryTransition(next)) {
        onStateChange?.call(next);
      }
    }

    onStateChange?.call(sm.state);
    final channel = FrameChannel(transport);
    final keyPair = localKeyPair ?? await _crypto.generateKeyPair();
    final pubC = await _crypto.extractPublicKeyBytes(keyPair);
    final requestedSidBytes = (sessionId == null || sessionId.isEmpty)
        ? SessionIdCodec.zeroBytes
        : SessionIdCodec.parseToBytes(sessionId);

    String? effectiveSessionId = sessionId;
    String? sasCode;
    TrackPartWriter? activeWriter;
    var currentFileIndex = 0;
    var currentOffset = 0;
    var currentAlbumBytes = 0;

    try {
      // 1. Send Client HELLO (plaintext, exact 66 bytes).
      final nonceC = _crypto.randomBytes(BurnProtocol.connectionNonceBytes);
      final cHello = HelloMessage(
        protocolVersion: BurnProtocol.version,
        role: BurnRole.receiver,
        sessionIdBytes: requestedSidBytes,
        publicKey: pubC,
        connectionNonce: nonceC,
      );
      final cHelloRaw = cHello.encode();
      await channel.sendFrame(MessageType.hello, cHelloRaw, flush: true);

      // 2. Read Server HELLO (plaintext).
      final sFrame = await _readOrCancel(
        channel,
        timeout: handshakeTimeout,
        cancelToken: token,
      );
      if (sFrame.type == MessageType.error) {
        final err = ErrorMessage.decode(sFrame.payload);
        throw TransferFailedException(err.code, err.message);
      }
      if (sFrame.type != MessageType.hello) {
        await channel.trySendError(
          TransferErrorCode.protocolViolation,
          'Expected Server HELLO, got ${sFrame.type.name}',
        );
        throw TransferFailedException(
          TransferErrorCode.protocolViolation,
          'Expected Server HELLO, got ${sFrame.type.name}',
        );
      }

      final HelloMessage sHello;
      try {
        sHello = HelloMessage.decode(sFrame.payload);
      } on WireProtocolException catch (e) {
        await channel.trySendError(e.code, e.message);
        throw TransferFailedException(e.code, e.message, cause: e);
      }

      // Anti-reflection check: Server MUST be sender.
      if (sHello.role != BurnRole.sender) {
        await channel.trySendError(
          TransferErrorCode.protocolViolation,
          'HELLO role reflection rejected (expected sender)',
        );
        throw const TransferFailedException(
          TransferErrorCode.protocolViolation,
          'HELLO role reflection rejected',
        );
      }

      // Session ID adoption / verification.
      if (SessionIdCodec.isAllZero(sHello.sessionIdBytes)) {
        await channel.trySendError(
          TransferErrorCode.protocolViolation,
          'Server returned all-zero session_id',
        );
        throw const TransferFailedException(
          TransferErrorCode.protocolViolation,
          'Server returned all-zero session_id',
        );
      }
      if (!SessionIdCodec.isAllZero(requestedSidBytes) &&
          !BurnCryptoEngine.constantTimeEquals(
            sHello.sessionIdBytes,
            requestedSidBytes,
          )) {
        await channel.trySendError(
          TransferErrorCode.sessionUnknown,
          'Server session_id mismatch',
        );
        throw const TransferFailedException(
          TransferErrorCode.sessionUnknown,
          'Server session_id mismatch',
        );
      }
      effectiveSessionId = SessionIdCodec.toUuidString(sHello.sessionIdBytes);

      // Constant-time OOB pubS pinning (QR & BLE MITM protection!).
      if (expectedPeerPublicKey != null &&
          !BurnCryptoEngine.constantTimeEquals(
            sHello.publicKey,
            expectedPeerPublicKey,
          )) {
        await channel.trySendError(
          TransferErrorCode.authFailed,
          'Sender public key pin mismatch',
        );
        throw const TransferFailedException(
          TransferErrorCode.authFailed,
          'Sender public key does not match pinned QR/BLE key',
        );
      }

      // 3. Derive transcript-bound directional keys & enable AEAD.
      final keys = await _crypto.deriveDataPlaneKeys(
        localKeyPair: keyPair,
        remotePublicKey: sHello.publicKey,
        clientHello66: cHelloRaw,
        serverHello66: sFrame.payload,
        oobBlePsk: oobBlePsk,
      );
      sasCode = keys.sasCode;
      onSasReady?.call(sasCode);
      channel.enableEncryption(keys.createCipherFor(BurnRole.receiver));

      // 4. Read AEAD-encrypted ALBUM_OFFER.
      final offerFrame = await _readOrCancel(
        channel,
        timeout: handshakeTimeout,
        cancelToken: token,
      );
      if (offerFrame.type == MessageType.error) {
        final err = ErrorMessage.decode(offerFrame.payload);
        throw TransferFailedException(err.code, err.message);
      }
      if (offerFrame.type != MessageType.albumOffer) {
        await channel.trySendError(
          TransferErrorCode.protocolViolation,
          'Expected ALBUM_OFFER, got ${offerFrame.type.name}',
        );
        throw TransferFailedException(
          TransferErrorCode.protocolViolation,
          'Expected ALBUM_OFFER, got ${offerFrame.type.name}',
        );
      }

      final offer = AlbumOfferCodec.decode(offerFrame.payload);
      final manifest = offer.manifest;

      // Verify ALBUM_OFFER manifest.sessionId matches HELLO.session_id.
      final Uint8List manifestSidBytes;
      try {
        manifestSidBytes = SessionIdCodec.parseToBytes(manifest.sessionId);
      } on FormatException catch (e) {
        await channel.trySendError(
          TransferErrorCode.protocolViolation,
          'Invalid ALBUM_OFFER session_id: ${e.message}',
        );
        throw TransferFailedException(
          TransferErrorCode.protocolViolation,
          'Invalid ALBUM_OFFER session_id: ${e.message}',
          cause: e,
        );
      }
      if (!BurnCryptoEngine.constantTimeEquals(
        manifestSidBytes,
        sHello.sessionIdBytes,
      )) {
        await channel.trySendError(
          TransferErrorCode.protocolViolation,
          'ALBUM_OFFER session_id does not match HELLO session_id',
        );
        throw const TransferFailedException(
          TransferErrorCode.protocolViolation,
          'ALBUM_OFFER session_id does not match HELLO session_id',
        );
      }

      // 5. Inspect existing staging for exact resume coordinates.
      final resumePoint = await stagingManager.inspectResumePoint(
        sessionId: effectiveSessionId,
        manifest: manifest,
      );
      final isResume =
          resumePoint.fileIndex > 0 || resumePoint.byteOffset > 0;
      currentFileIndex = resumePoint.fileIndex;
      currentOffset = resumePoint.byteOffset;
      currentAlbumBytes =
          manifest.bytesBefore(resumePoint.fileIndex) + resumePoint.byteOffset;

      // 6. Enforce free disk space (`totalBytes * 1.15 + 50 MiB` on remaining).
      try {
        await stagingManager.assertEnoughFreeSpace(
          manifest: manifest,
          resumePoint: resumePoint,
        );
      } on InsufficientStorageException catch (e) {
        await channel.trySendError(
          TransferErrorCode.diskFull,
          'Insufficient disk space (need ${e.requiredBytes}B, have ${e.availableBytes}B)',
        );
        throw TransferFailedException(
          TransferErrorCode.diskFull,
          e.toString(),
          cause: e,
        );
      }

      // 7. Duplicate album check & Receiver user approval / policy decision.
      final existingDuplicateId = await libraryGateway
          .findExistingAlbumIdByFingerprint(manifest.contentFingerprint);
      final peerDisplayName = (manifest.burnedFromName?.trim().isNotEmpty == true)
          ? manifest.burnedFromName!.trim()
          : (fallbackPeerName?.trim().isNotEmpty == true
              ? fallbackPeerName!.trim()
              : 'BurnDrop Peer');

      final pendingOffer = PendingIncomingOffer(
        sessionId: effectiveSessionId,
        offer: offer,
        isResume: isResume,
        hasIosUnsupportedCodecs: manifest.hasIosUnsupportedCodecsInAlbum,
        existingDuplicateAlbumId: existingDuplicateId,
        peerName: peerDisplayName,
        sasCode: sasCode,
      );

      final decision = await _raceWithCancel(
        onOfferReceived(pendingOffer).timeout(
          offerDecisionTimeout,
          onTimeout: () => throw const WireTimeoutException(
            'Timed out waiting for receiver to accept offer',
          ),
        ),
        token,
      );

      if (!decision.accepted) {
        // Exact 12-byte decline frame (`accepted = 0`).
        await channel.sendFrame(
          MessageType.offerAccept,
          OfferAcceptCodec.encode(const OfferAccept.decline()),
          flush: true,
        );
        move(TransferState.cancelled);
        return const ReceiveCancelled('Album offer declined');
      }

      // 8. Prepare staging directory & persist transfer session row.
      await stagingManager.prepareSession(
        sessionId: effectiveSessionId,
        manifest: manifest,
        coverBytes: offer.coverBytes,
      );
      final now = DateTime.now().toUtc();
      await _safeUpsertSession(
        sessionRepository,
        TransferSessionRecord(
          sessionId: effectiveSessionId,
          direction: TransferDirection.receive,
          peerName: peerDisplayName,
          peerOs: peerOs.dbValue,
          albumTitle: manifest.albumTitle,
          contentFingerprint: manifest.contentFingerprint,
          state: resumePoint.fileIndex == manifest.trackCount
              ? TransferSessionStates.verifying
              : TransferSessionStates.burning,
          resumeFileIndex: resumePoint.fileIndex,
          resumeByteOffset: resumePoint.byteOffset,
          totalBytes: manifest.totalBytes,
          bytesTransferred: currentAlbumBytes,
          stagingDir: effectiveSessionId,
          manifestJson: manifest.toJsonString(),
          createdAt: now,
          updatedAt: now,
          expiresAt: now.add(BurnProtocol.stagingRetention),
        ),
      );

      // 9. Send OFFER_ACCEPT with exact resume point & duplicate policy.
      final acceptMsg = OfferAccept(
        accepted: true,
        duplicatePolicy: decision.duplicatePolicy,
        resumeFileIndex: resumePoint.fileIndex,
        resumeByteOffset: resumePoint.byteOffset,
      );
      await channel.sendFrame(
        MessageType.offerAccept,
        OfferAcceptCodec.encode(acceptMsg),
        flush: true,
      );

      final meter = _ThroughputMeter();

      // 10. Receive remaining FILE_CHUNK frames (skipped if all tracks staged).
      if (resumePoint.fileIndex < manifest.trackCount) {
        move(TransferState.burning);
        for (var i = resumePoint.fileIndex; i < manifest.trackCount; i++) {
          final track = manifest.tracks[i];
          final startOffset =
              (i == resumePoint.fileIndex) ? resumePoint.byteOffset : 0;
          final baseAlbumBytes = manifest.bytesBefore(i);
          currentFileIndex = i;
          currentOffset = startOffset;
          currentAlbumBytes = baseAlbumBytes + startOffset;

          final writer = await stagingManager.openTrackWriter(
            sessionId: effectiveSessionId,
            track: track,
            startOffset: startOffset,
          );
          activeWriter = writer;
          var bytesSinceAck = 0;

          try {
            while (!writer.isComplete) {
              if (token.isCancelled) {
                throw const _CancelledSignal();
              }

              final frame = await _readOrCancel(
                channel,
                timeout: idleTimeout,
                cancelToken: token,
              );
              if (frame.type == MessageType.error) {
                final err = ErrorMessage.decode(frame.payload);
                if (err.code == TransferErrorCode.userCancelled) {
                  await writer.flush();
                  await writer.close();
                  activeWriter = null;
                  move(TransferState.cancelled);
                  await _safeUpdateState(
                    sessionRepository,
                    effectiveSessionId,
                    TransferSessionStates.cancelled,
                  );
                  return ReceiveCancelled(err.message);
                }
                throw TransferFailedException(err.code, err.message);
              }
              if (frame.type != MessageType.fileChunk) {
                await channel.trySendError(
                  TransferErrorCode.protocolViolation,
                  'Expected FILE_CHUNK, got ${frame.type.name}',
                );
                throw TransferFailedException(
                  TransferErrorCode.protocolViolation,
                  'Expected FILE_CHUNK, got ${frame.type.name}',
                );
              }

              final chunk = FileChunkMessage.decode(frame.payload);
              if (chunk.fileIndex != i ||
                  chunk.byteOffset != writer.currentOffset ||
                  writer.currentOffset + chunk.bytes.length > track.sizeBytes) {
                await channel.trySendError(
                  TransferErrorCode.protocolViolation,
                  'Chunk mismatch: expected (file=$i, offset=${writer.currentOffset}), '
                  'got (file=${chunk.fileIndex}, offset=${chunk.byteOffset}, len=${chunk.bytes.length})',
                );
                throw TransferFailedException(
                  TransferErrorCode.protocolViolation,
                  'Out-of-order or overflowing FILE_CHUNK for track $i',
                );
              }

              await writer.writeChunk(chunk.bytes);
              currentOffset = writer.currentOffset;
              currentAlbumBytes = baseAlbumBytes + currentOffset;
              bytesSinceAck += chunk.bytes.length;

              final bps = meter.record(chunk.bytes.length);
              onProgress?.call(
                TransferProgressSnapshot(
                  totalBytes: manifest.totalBytes,
                  transferredBytes: currentAlbumBytes,
                  currentFileIndex: i,
                  fileCount: manifest.trackCount,
                  currentTrackTitle: track.title,
                  currentFileBytes: currentOffset,
                  currentFileSize: track.sizeBytes,
                  bytesPerSecond: bps,
                ),
              );

              if (bytesSinceAck >= ackInterval || writer.isComplete) {
                await writer.flush();
                bytesSinceAck = 0;
                await _safeUpdateProgress(
                  sessionRepository,
                  effectiveSessionId,
                  resumeFileIndex: i,
                  resumeByteOffset: currentOffset,
                  bytesTransferred: currentAlbumBytes,
                  state: TransferSessionStates.burning,
                );
                await channel.sendFrame(
                  MessageType.fileAck,
                  FileAckMessage(
                    fileIndex: i,
                    committedOffset: currentOffset,
                  ).encode(),
                  flush: true,
                );
              }
            }
          } finally {
            if (activeWriter != null) {
              await activeWriter.flush();
              await activeWriter.close();
              activeWriter = null;
            }
          }

          // Full-file 0..EOF SHA-256 verification immediately upon track EOF.
          final trackValid = await stagingManager.verifyTrackFullSha256(
            sessionId: effectiveSessionId,
            track: track,
          );
          if (!trackValid) {
            await stagingManager.deleteTrackPart(effectiveSessionId, i);
            final msg =
                'SHA-256 mismatch on track ${i + 1} ("${track.title}")';
            await channel.sendFrame(
              MessageType.burnComplete,
              BurnCompleteMessage(
                status: BurnCompleteStatus.hashMismatch,
                summary: msg,
              ).encode(),
              flush: true,
            );
            throw TransferFailedException(TransferErrorCode.hashMismatch, msg);
          }

          // Track verified: checkpoint advance to next track index.
          currentFileIndex = i + 1;
          currentOffset = 0;
          currentAlbumBytes = manifest.bytesBefore(i + 1);
          await _safeUpdateProgress(
            sessionRepository,
            effectiveSessionId,
            resumeFileIndex: currentFileIndex,
            resumeByteOffset: 0,
            bytesTransferred: currentAlbumBytes,
            state: TransferSessionStates.burning,
          );
        }
      }

      // 11. Verifying phase: confirm ALL tracks pass 0..EOF SHA-256, then
      // atomically commit into A-Z Library + SQLite in one transaction!
      move(TransferState.verifying);
      await _safeUpdateState(
        sessionRepository,
        effectiveSessionId,
        TransferSessionStates.verifying,
      );

      final failedTrackIndex = await stagingManager.verifyAllTracks(
        sessionId: effectiveSessionId,
        manifest: manifest,
      );
      if (failedTrackIndex != null) {
        await stagingManager.deleteTrackPart(
          effectiveSessionId,
          failedTrackIndex,
        );
        final msg =
            'Final album verification failed on track ${failedTrackIndex + 1}';
        await channel.sendFrame(
          MessageType.burnComplete,
          BurnCompleteMessage(
            status: BurnCompleteStatus.hashMismatch,
            summary: msg,
          ).encode(),
          flush: true,
        );
        throw TransferFailedException(TransferErrorCode.hashMismatch, msg);
      }

      final replaceId = decision.duplicatePolicy == DuplicatePolicy.replace
          ? (decision.replaceAlbumId ?? existingDuplicateId)
          : null;

      final commit = await stagingManager.buildCommit(
        sessionId: effectiveSessionId,
        manifest: manifest,
        burnedFromName: peerDisplayName,
        duplicatePolicy: decision.duplicatePolicy,
        replaceAlbumId: replaceId,
      );

      final committedAlbum = await libraryGateway.commitStagedAlbum(commit);

      // 12. Emit BURN_COMPLETE(ok) and transition to completed.
      await channel.sendFrame(
        MessageType.burnComplete,
        BurnCompleteMessage(
          status: BurnCompleteStatus.ok,
          summary: 'Committed ${manifest.trackCount} tracks to library',
        ).encode(),
        flush: true,
      );

      move(TransferState.completed);
      return ReceiveCompleted(
        ReceivedAlbumResult(
          sessionId: effectiveSessionId,
          album: committedAlbum,
          manifest: manifest,
          replacedAlbumId: replaceId,
          sasCode: sasCode,
        ),
      );
    } on _CancelledSignal {
      if (activeWriter != null) {
        await activeWriter.flush();
        await activeWriter.close();
        activeWriter = null;
      }
      await channel.trySendError(
        TransferErrorCode.userCancelled,
        token.reason ?? 'Cancelled by receiver',
      );
      move(TransferState.cancelled);
      if (effectiveSessionId != null) {
        await _safeUpdateState(
          sessionRepository,
          effectiveSessionId,
          TransferSessionStates.cancelled,
        );
      }
      return ReceiveCancelled(token.reason ?? 'Cancelled by receiver');
    } on WireDisconnectedException catch (e) {
      if (activeWriter != null) {
        currentOffset = activeWriter.currentOffset;
        await activeWriter.flush();
        await activeWriter.close();
        activeWriter = null;
      }
      if (sm.state == TransferState.burning &&
          effectiveSessionId != null &&
          sm.canTransition(TransferState.pausedResumable)) {
        await _safeUpdateProgress(
          sessionRepository,
          effectiveSessionId,
          resumeFileIndex: currentFileIndex,
          resumeByteOffset: currentOffset,
          bytesTransferred: currentAlbumBytes,
          state: TransferSessionStates.pausedResumable,
        );
        move(TransferState.pausedResumable);
        return ReceivePaused(
          sessionId: effectiveSessionId,
          resumePoint: ResumePoint(currentFileIndex, currentOffset),
          bytesTransferred: currentAlbumBytes,
          reason: e.message,
        );
      }
      move(TransferState.failed);
      if (effectiveSessionId != null) {
        await _safeUpdateState(
          sessionRepository,
          effectiveSessionId,
          TransferSessionStates.failed,
          errorCode: TransferErrorCode.timeout.wireName,
          errorMessage: e.message,
        );
      }
      throw TransferFailedException(
        TransferErrorCode.timeout,
        e.message,
        cause: e,
      );
    } on SocketException catch (e) {
      if (activeWriter != null) {
        currentOffset = activeWriter.currentOffset;
        await activeWriter.flush();
        await activeWriter.close();
        activeWriter = null;
      }
      if (sm.state == TransferState.burning &&
          effectiveSessionId != null &&
          sm.canTransition(TransferState.pausedResumable)) {
        await _safeUpdateProgress(
          sessionRepository,
          effectiveSessionId,
          resumeFileIndex: currentFileIndex,
          resumeByteOffset: currentOffset,
          bytesTransferred: currentAlbumBytes,
          state: TransferSessionStates.pausedResumable,
        );
        move(TransferState.pausedResumable);
        return ReceivePaused(
          sessionId: effectiveSessionId,
          resumePoint: ResumePoint(currentFileIndex, currentOffset),
          bytesTransferred: currentAlbumBytes,
          reason: e.message,
        );
      }
      move(TransferState.failed);
      if (effectiveSessionId != null) {
        await _safeUpdateState(
          sessionRepository,
          effectiveSessionId,
          TransferSessionStates.failed,
          errorCode: TransferErrorCode.timeout.wireName,
          errorMessage: e.message,
        );
      }
      throw TransferFailedException(
        TransferErrorCode.timeout,
        e.message,
        cause: e,
      );
    } on WireTimeoutException catch (e) {
      if (activeWriter != null) {
        currentOffset = activeWriter.currentOffset;
        await activeWriter.flush();
        await activeWriter.close();
        activeWriter = null;
      }
      if (sm.state == TransferState.burning &&
          effectiveSessionId != null &&
          sm.canTransition(TransferState.pausedResumable)) {
        await _safeUpdateProgress(
          sessionRepository,
          effectiveSessionId,
          resumeFileIndex: currentFileIndex,
          resumeByteOffset: currentOffset,
          bytesTransferred: currentAlbumBytes,
          state: TransferSessionStates.pausedResumable,
        );
        move(TransferState.pausedResumable);
        return ReceivePaused(
          sessionId: effectiveSessionId,
          resumePoint: ResumePoint(currentFileIndex, currentOffset),
          bytesTransferred: currentAlbumBytes,
          reason: e.message,
        );
      }
      await channel.trySendError(TransferErrorCode.timeout, e.message);
      move(TransferState.failed);
      if (effectiveSessionId != null) {
        await _safeUpdateState(
          sessionRepository,
          effectiveSessionId,
          TransferSessionStates.failed,
          errorCode: TransferErrorCode.timeout.wireName,
          errorMessage: e.message,
        );
      }
      throw TransferFailedException(
        TransferErrorCode.timeout,
        e.message,
        cause: e,
      );
    } on AeadAuthenticationException catch (e) {
      // Do NOT reply on AEAD failure (FrameChannel already closed transport).
      move(TransferState.failed);
      if (effectiveSessionId != null) {
        await _safeUpdateState(
          sessionRepository,
          effectiveSessionId,
          TransferSessionStates.failed,
          errorCode: TransferErrorCode.authFailed.wireName,
          errorMessage: e.message,
        );
      }
      throw TransferFailedException(
        TransferErrorCode.authFailed,
        e.message,
        cause: e,
      );
    } on WireProtocolException catch (e) {
      await channel.trySendError(e.code, e.message);
      move(TransferState.failed);
      if (effectiveSessionId != null) {
        await _safeUpdateState(
          sessionRepository,
          effectiveSessionId,
          TransferSessionStates.failed,
          errorCode: e.code.wireName,
          errorMessage: e.message,
        );
      }
      throw TransferFailedException(e.code, e.message, cause: e);
    } on StagedIntegrityException catch (e) {
      final code = e.code == 'UNSUPPORTED_CODEC'
          ? TransferErrorCode.unsupportedCodec
          : TransferErrorCode.hashMismatch;
      await channel.trySendError(code, e.message);
      move(TransferState.failed);
      if (effectiveSessionId != null) {
        await _safeUpdateState(
          sessionRepository,
          effectiveSessionId,
          TransferSessionStates.failed,
          errorCode: code.wireName,
          errorMessage: e.message,
        );
      }
      throw TransferFailedException(code, e.message, cause: e);
    } on TransferFailedException catch (e) {
      move(TransferState.failed);
      if (effectiveSessionId != null) {
        await _safeUpdateState(
          sessionRepository,
          effectiveSessionId,
          TransferSessionStates.failed,
          errorCode: e.code.wireName,
          errorMessage: e.message,
        );
      }
      rethrow;
    } finally {
      if (activeWriter != null) {
        try {
          await activeWriter.flush();
          await activeWriter.close();
        } catch (_) {}
      }
      await channel.close();
    }
  }

  // -------------------------------------------------------------------------
  // Internal helpers
  // -------------------------------------------------------------------------

  Future<RawFrame> _readOrCancel(
    FrameChannel channel, {
    required Duration timeout,
    required TransferCancelToken cancelToken,
  }) =>
      _raceWithCancel(channel.readFrame(timeout: timeout), cancelToken);

  Future<T> _raceWithCancel<T>(
    Future<T> future,
    TransferCancelToken token,
  ) {
    if (token.isCancelled) {
      return Future<T>.error(const _CancelledSignal());
    }
    final completer = Completer<T>();
    future.then(
      (value) {
        if (!completer.isCompleted) completer.complete(value);
      },
      onError: (Object error, StackTrace st) {
        if (!completer.isCompleted) completer.completeError(error, st);
      },
    );
    token.onCancel.then((_) {
      if (!completer.isCompleted) {
        completer.completeError(const _CancelledSignal());
      }
    });
    return completer.future;
  }

  Future<void> _safeUpsertSession(
    TransferSessionRepository? repo,
    TransferSessionRecord record,
  ) async {
    if (repo == null) return;
    try {
      await repo.upsert(record);
    } catch (_) {}
  }

  Future<void> _safeUpdateProgress(
    TransferSessionRepository? repo,
    String sessionId, {
    required int resumeFileIndex,
    required int resumeByteOffset,
    required int bytesTransferred,
    String? state,
  }) async {
    if (repo == null) return;
    try {
      await repo.updateProgress(
        sessionId,
        resumeFileIndex: resumeFileIndex,
        resumeByteOffset: resumeByteOffset,
        bytesTransferred: bytesTransferred,
        state: state,
      );
    } catch (_) {}
  }

  Future<void> _safeUpdateState(
    TransferSessionRepository? repo,
    String sessionId,
    String state, {
    String? albumId,
    String? errorCode,
    String? errorMessage,
  }) async {
    if (repo == null) return;
    try {
      await repo.updateState(
        sessionId,
        state,
        albumId: albumId,
        errorCode: errorCode,
        errorMessage: errorMessage,
      );
    } catch (_) {}
  }
}

class _CancelledSignal implements Exception {
  const _CancelledSignal();
}
