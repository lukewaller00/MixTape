/// Data-plane byte-stream transport abstraction with real Dart TCP sockets,
/// native Pigeon P2P byte-pipe adapter (MultipeerConnectivity / Nearby
/// Connections STREAM), and in-memory test transport.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:burn_transport/burn_transport.dart';

import '../domain/protocol_constants.dart';

/// Bidirectional byte stream carrying BurnDrop length-prefixed frames.
abstract interface class DataPlaneTransport {
  /// Stream of inbound byte chunks from the remote peer.
  Stream<Uint8List> get incoming;

  /// Writes [data] with flow-control / backpressure.
  Future<void> write(Uint8List data);

  /// Flushes buffered outbound data to the OS / native transport.
  Future<void> flush();

  /// Closes the transport cleanly (idempotent).
  Future<void> close();

  /// Human-readable peer endpoint description for logs & diagnostics.
  String get remoteDescription;
}

/// Real Dart TCP socket data-plane transport used over Same-LAN mDNS,
/// Android LocalOnlyHotspot / WifiP2p SoftAP, Wi-Fi Aware IP, and localhost tests.
class TcpDataPlaneTransport implements DataPlaneTransport {
  TcpDataPlaneTransport(this._socket)
      : _remoteDescription =
            '${_socket.remoteAddress.address}:${_socket.remotePort}' {
    try {
      _socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {
      // Best-effort; some platforms reject tcpNoDelay on certain socket states.
    }
    _sub = _socket.listen(
      (data) {
        if (!_incoming.isClosed) {
          _incoming.add(data);
        }
      },
      onError: (Object err, StackTrace st) {
        if (!_incoming.isClosed) {
          _incoming.addError(err, st);
        }
      },
      onDone: () {
        if (!_incoming.isClosed) {
          _incoming.close();
        }
      },
      cancelOnError: false,
    );
  }

  final Socket _socket;
  final String _remoteDescription;
  final StreamController<Uint8List> _incoming = StreamController<Uint8List>();
  StreamSubscription<Uint8List>? _sub;
  bool _closed = false;
  int _unflushedBytes = 0;

  /// Flush every 512 KiB to keep OS TCP window full while bounding Dart heap.
  static const int _autoFlushWatermark = 512 * 1024;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  String get remoteDescription => _remoteDescription;

  @override
  Future<void> write(Uint8List data) async {
    if (_closed) {
      throw const SocketException('TCP transport closed');
    }
    _socket.add(data);
    _unflushedBytes += data.length;
    if (_unflushedBytes >= _autoFlushWatermark) {
      _unflushedBytes = 0;
      await _socket.flush();
    }
  }

  @override
  Future<void> flush() async {
    if (_closed) return;
    _unflushedBytes = 0;
    await _socket.flush();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _socket.flush();
    } catch (_) {}
    try {
      // Graceful TCP FIN (never RST via destroy()) so final BURN_COMPLETE /
      // ERROR frames already flushed to the kernel buffer reach the peer!
      await _socket.close();
    } catch (_) {
      try {
        _socket.destroy();
      } catch (_) {}
    }
    try {
      await _sub?.cancel();
    } catch (_) {}
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }

  /// Immediately destroys the underlying TCP socket (simulates abrupt radio drop).
  Future<void> destroyAbruptly() async {
    if (_closed) return;
    _closed = true;
    try {
      _socket.destroy();
    } catch (_) {}
    try {
      await _sub?.cancel();
    } catch (_) {}
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }
}

/// Sender-side TCP server listening for incoming Receiver connections.
class TcpBurnServer {
  TcpBurnServer._(this._server) {
    _sub = _server.listen(
      (socket) {
        if (!_connections.isClosed) {
          _connections.add(TcpDataPlaneTransport(socket));
        } else {
          socket.destroy();
        }
      },
      onError: (Object err, StackTrace st) {
        if (!_connections.isClosed) {
          _connections.addError(err, st);
        }
      },
      onDone: () {
        if (!_connections.isClosed) {
          _connections.close();
        }
      },
    );
  }

  final ServerSocket _server;
  final StreamController<TcpDataPlaneTransport> _connections =
      StreamController<TcpDataPlaneTransport>.broadcast();
  StreamSubscription<Socket>? _sub;
  bool _closed = false;

  int get port => _server.port;
  InternetAddress get address => _server.address;
  Stream<TcpDataPlaneTransport> get incomingConnections => _connections.stream;

  /// Binds a TCP server socket (`port: 0` lets the OS pick an ephemeral port).
  static Future<TcpBurnServer> bind({
    InternetAddress? address,
    int port = 0,
  }) async {
    final server = await ServerSocket.bind(
      address ?? InternetAddress.anyIPv4,
      port,
      shared: false,
    );
    return TcpBurnServer._(server);
  }

  /// Waits for the next incoming Receiver TCP connection.
  Future<TcpDataPlaneTransport> acceptNext({Duration? timeout}) {
    final fut = _connections.stream.first;
    if (timeout == null) return fut;
    return fut.timeout(timeout);
  }

  /// Enumerates non-loopback IPv4 addresses on local Wi-Fi / hotspot interfaces.
  static Future<List<String>> localIpv4Addresses() async {
    final result = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && addr.address.isNotEmpty) {
            result.add(addr.address);
          }
        }
      }
    } catch (_) {}
    return result;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _sub?.cancel();
    } catch (_) {}
    try {
      await _server.close();
    } catch (_) {}
    if (!_connections.isClosed) {
      await _connections.close();
    }
  }
}

/// Receiver-side TCP client connector.
abstract final class TcpBurnClient {
  static Future<TcpDataPlaneTransport> connect(
    String host,
    int port, {
    Duration timeout = BurnProtocol.connectTimeout,
  }) async {
    // ignore: close_sinks
    final socket = await Socket.connect(host, port, timeout: timeout);
    return TcpDataPlaneTransport(socket);
  }
}

/// Native Pigeon P2P byte-pipe data-plane transport wrapping iOS
/// `MultipeerConnectivity` (AWDL) or Android Nearby Connections `STREAM`
/// (`docs/ARCHITECTURE.md` §10).
class PigeonP2pDataPlaneTransport implements DataPlaneTransport {
  PigeonP2pDataPlaneTransport({
    required this.client,
    required this.channelId,
    required String peerDescription,
  }) : _remoteDescription = 'p2p:$channelId ($peerDescription)' {
    _dataSub = client.p2pChannelData
        .where((e) => e.channelId == channelId)
        .listen((event) {
      if (!_incoming.isClosed) {
        _incoming.add(event.data);
      }
    });
    _closeSub = client.p2pChannelClosed
        .where((e) => e.channelId == channelId)
        .listen((event) {
      _closedByRemote = true;
      if (!_incoming.isClosed) {
        if (event.reason != null && event.reason!.isNotEmpty) {
          _incoming.addError(StateError('P2P channel closed: ${event.reason}'));
        }
        _incoming.close();
      }
    });
  }

  final BurnTransportClient client;
  final String channelId;
  final String _remoteDescription;
  final StreamController<Uint8List> _incoming = StreamController<Uint8List>();
  StreamSubscription<P2pChannelDataEvent>? _dataSub;
  StreamSubscription<P2pChannelClosedEvent>? _closeSub;
  bool _closed = false;
  bool _closedByRemote = false;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  String get remoteDescription => _remoteDescription;

  @override
  Future<void> write(Uint8List data) async {
    if (_closed || _closedByRemote) {
      throw StateError('P2P channel $channelId is closed');
    }
    // Async Pigeon write provides native backpressure per ARCHITECTURE.md §10.
    await client.writeP2pChannel(channelId, data);
  }

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _dataSub?.cancel();
    await _closeSub?.cancel();
    if (!_closedByRemote) {
      try {
        await client.closeP2pChannel(channelId);
      } catch (_) {}
    }
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }
}

/// Paired in-memory [DataPlaneTransport] for deterministic protocol unit tests
/// and mid-stream fault injection (byte flips, truncation, disconnects).
class InMemoryDataPlaneTransport implements DataPlaneTransport {
  InMemoryDataPlaneTransport._(
    this._remoteDescription,
    this._incoming,
    this._outbound,
  );

  final String _remoteDescription;
  final StreamController<Uint8List> _incoming;
  final StreamController<Uint8List> _outbound;
  bool _closed = false;

  /// Optional test hook to inspect/mutate outbound bytes before delivery.
  Uint8List Function(Uint8List data)? outboundInterceptor;

  static (InMemoryDataPlaneTransport client, InMemoryDataPlaneTransport server)
      pair() {
    // ignore: close_sinks
    final c2s = StreamController<Uint8List>();
    // ignore: close_sinks
    final s2c = StreamController<Uint8List>();
    return (
      InMemoryDataPlaneTransport._('mem:server', s2c, c2s),
      InMemoryDataPlaneTransport._('mem:client', c2s, s2c),
    );
  }

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  String get remoteDescription => _remoteDescription;

  @override
  Future<void> write(Uint8List data) async {
    if (_closed || _outbound.isClosed) {
      throw StateError('InMemoryDataPlaneTransport closed');
    }
    final payload = outboundInterceptor != null
        ? outboundInterceptor!(Uint8List.fromList(data))
        : Uint8List.fromList(data);
    _outbound.add(payload);
  }

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_outbound.isClosed) {
      await _outbound.close();
    }
  }
}
