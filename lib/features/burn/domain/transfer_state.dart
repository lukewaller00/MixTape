/// Transfer state machine (`docs/TRANSFER_PROTOCOL.md` §2).
library;

import '../../../core/models/transfer_session.dart';

/// Exact persisted & runtime transfer state values aligned with
/// `transfer_sessions.state` (`TransferSessionStates`).
enum TransferState {
  idle(TransferSessionStates.idle),
  readyToBurn(TransferSessionStates.readyToBurn),
  readyToReceive(TransferSessionStates.readyToReceive),
  proximityLockOn(TransferSessionStates.proximityLockOn),
  bleHandshake(TransferSessionStates.bleHandshake),
  transportNegotiation(TransferSessionStates.transportNegotiation),
  dataPlaneConnecting(TransferSessionStates.dataPlaneConnecting),
  burning(TransferSessionStates.burning),
  verifying(TransferSessionStates.verifying),
  pausedResumable(TransferSessionStates.pausedResumable),
  completed(TransferSessionStates.completed),
  failed(TransferSessionStates.failed),
  cancelled(TransferSessionStates.cancelled);

  const TransferState(this.dbValue);

  /// Exact string persisted in `transfer_sessions.state`.
  final String dbValue;

  bool get isTerminal =>
      this == completed || this == failed || this == cancelled;

  bool get isArmed => this == readyToBurn || this == readyToReceive;

  /// States during which a live transfer handshake or stream is in flight.
  bool get isActive =>
      this == proximityLockOn ||
      this == bleHandshake ||
      this == transportNegotiation ||
      this == dataPlaneConnecting ||
      this == burning ||
      this == verifying;

  static TransferState fromDb(String value) => TransferState.values.firstWhere(
        (s) => s.dbValue == value,
        orElse: () => TransferState.idle,
      );
}

/// Alias kept for convenience.
typedef TransferPhase = TransferState;

class InvalidTransitionException implements Exception {
  const InvalidTransitionException(this.from, this.to);
  final TransferState from;
  final TransferState to;

  @override
  String toString() =>
      'InvalidTransitionException: ${from.name} -> ${to.name}';
}

/// Pure, synchronous state machine enforcing all documented BurnDrop transfer
/// transitions (`docs/TRANSFER_PROTOCOL.md` §2).
class TransferStateMachine {
  TransferStateMachine({TransferState initial = TransferState.idle})
      : _state = initial;

  TransferState _state;
  TransferState get state => _state;
  TransferState get phase => _state;

  final List<void Function(TransferState from, TransferState to)> _listeners =
      [];

  static const Map<TransferState, Set<TransferState>> transitions = {
    TransferState.idle: {
      TransferState.readyToBurn,
      TransferState.readyToReceive,
      TransferState.dataPlaneConnecting, // direct QR scan / Radar connect / resume
      TransferState.pausedResumable, // restoring persisted resumable session
    },
    TransferState.readyToBurn: {
      TransferState.proximityLockOn,
      TransferState.dataPlaneConnecting, // Tier 3 QR / Radar / same-LAN
      TransferState.cancelled,
      TransferState.failed,
      TransferState.idle,
    },
    TransferState.readyToReceive: {
      TransferState.proximityLockOn,
      TransferState.dataPlaneConnecting, // Tier 3 QR / Radar / same-LAN
      TransferState.cancelled,
      TransferState.failed,
      TransferState.idle,
    },
    TransferState.proximityLockOn: {
      TransferState.bleHandshake,
      TransferState.dataPlaneConnecting,
      TransferState.cancelled,
      TransferState.failed,
      TransferState.idle,
    },
    TransferState.bleHandshake: {
      TransferState.transportNegotiation,
      TransferState.cancelled,
      TransferState.failed,
      TransferState.idle,
    },
    TransferState.transportNegotiation: {
      TransferState.dataPlaneConnecting,
      TransferState.cancelled,
      TransferState.failed,
      TransferState.idle,
    },
    TransferState.dataPlaneConnecting: {
      TransferState.burning,
      TransferState.verifying, // resume_file_index == track_count edge case
      TransferState.pausedResumable,
      TransferState.cancelled,
      TransferState.failed,
      TransferState.idle,
    },
    TransferState.burning: {
      TransferState.verifying,
      TransferState.pausedResumable,
      TransferState.cancelled,
      TransferState.failed,
    },
    TransferState.verifying: {
      TransferState.completed,
      TransferState.failed,
      TransferState.cancelled,
    },
    TransferState.pausedResumable: {
      TransferState.dataPlaneConnecting,
      TransferState.cancelled,
      TransferState.failed,
      TransferState.idle,
    },
    TransferState.completed: {
      TransferState.idle,
    },
    TransferState.failed: {
      TransferState.idle,
    },
    TransferState.cancelled: {
      TransferState.idle,
    },
  };

  bool canTransition(TransferState to) =>
      transitions[_state]?.contains(to) ?? false;

  /// Moves to [to] or throws [InvalidTransitionException]. Same-state is a no-op.
  void transition(TransferState to) {
    if (to == _state) return;
    if (!canTransition(to)) throw InvalidTransitionException(_state, to);
    final from = _state;
    _state = to;
    for (final l in List.of(_listeners)) {
      l(from, to);
    }
  }

  /// Attempts to transition to [to]; returns false if disallowed.
  bool tryTransition(TransferState to) {
    if (to == _state) return true;
    if (!canTransition(to)) return false;
    transition(to);
    return true;
  }

  /// Unconditionally returns to [TransferState.idle] via the shortest legal path.
  void reset() {
    if (_state == TransferState.idle) return;
    if (canTransition(TransferState.idle)) {
      transition(TransferState.idle);
    } else if (canTransition(TransferState.cancelled)) {
      transition(TransferState.cancelled);
      transition(TransferState.idle);
    } else {
      transition(TransferState.failed);
      transition(TransferState.idle);
    }
  }

  void addListener(
    void Function(TransferState from, TransferState to) listener,
  ) =>
      _listeners.add(listener);

  void removeListener(
    void Function(TransferState from, TransferState to) listener,
  ) =>
      _listeners.remove(listener);
}
