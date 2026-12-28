// lib/neura_shell/neura_planner_keeper.dart
//
// Lets Neura keep her person's planner, like a secretary.
//
// The model asks with the `keep_planner` tool, only when the person asks
// her to add or change something. Like a room move, the change is made
// only once the reply that asked for it has finished, so the reply is
// always shown first. A reply that is stopped, fails or is replaced drops
// its pending change. Nothing is saved in Safe Mode, and the chat shows
// every saved change with an Undo. Neura can add and change entries, never
// remove them, and saving never shares the planner with the model.

import '../planner/neura_planner_request.dart';

class NeuraPlannerKeeper {
  NeuraPlannerKeeper({required bool Function() safeMode})
      : _safeMode = safeMode;

  final bool Function() _safeMode;

  NeuraPlannerRequest? _pending;
  Object? _owner;

  /// The change waiting for its reply to finish, if any.
  NeuraPlannerRequest? get pending => _pending;

  /// Records [request] to save once the reply [owner] finishes. Returns
  /// true only when it is now queued. Safe Mode, an unresolved change or a
  /// second request in the same reply returns false and leaves the first
  /// request alone.
  bool request(NeuraPlannerRequest request, {required Object owner}) {
    if (_safeMode()) return false;
    if (request.action == NeuraPlannerAction.change &&
        request.entryId == null) {
      return false;
    }
    if (_pending != null && _owner == owner) return false;
    _pending = request;
    _owner = owner;
    return true;
  }

  /// Takes the pending change for the reply [owner], if it still applies.
  NeuraPlannerRequest? settle(Object owner) {
    final pending = _pending;
    if (pending == null || _owner != owner) return null;
    _clear();
    if (_safeMode()) return null;
    return pending;
  }

  /// Forgets the pending change for the reply [owner] without saving it.
  void drop(Object owner) {
    if (_owner != owner) return;
    _clear();
  }

  void _clear() {
    _pending = null;
    _owner = null;
  }
}
