// lib/neura_shell/neura_screen_opener.dart
//
// Lets Neura open a screen of her app on her own.
//
// The model asks with the `open_screen` tool. Like a room move, the screen
// opens only once the reply that asked for it has finished, so the reply is
// always shown and spoken first. A reply that is stopped, fails or is
// replaced drops its pending screen. Nothing opens in Safe Mode, only
// screens the app map marks as open to Neura can be opened, and the chat
// shows every opened screen with an Undo.
//
// The person always wins: the chat opens the screen only while it is still
// the visible, foreground route, so any navigation of their own cancels it.

import 'app_map/neura_app_map.dart';

class NeuraScreenOpener {
  NeuraScreenOpener({required bool Function() safeMode}) : _safeMode = safeMode;

  final bool Function() _safeMode;

  NeuraAppScreen? _pending;
  Object? _owner;

  /// The screen waiting for its reply to finish, if any.
  NeuraAppScreen? get pending => _pending;

  /// Whether Neura may open [screenId] herself.
  static bool canOpen(String screenId) =>
      NeuraAppMap.openable.any((screen) => screen.id == screenId);

  /// Records Neura's wish to open [screenId] once the reply [owner]
  /// finishes. Returns true only when the screen is now queued. Safe Mode,
  /// an unknown or guide-only screen, or a second request in the same
  /// reply returns false and leaves the first request alone.
  bool request(String screenId, {required Object owner}) {
    if (_safeMode()) return false;
    if (!canOpen(screenId)) return false;
    if (_pending != null && _owner == owner) return false;
    _pending = NeuraAppMap.byId(screenId);
    _owner = owner;
    return true;
  }

  /// Takes the pending screen for the reply [owner], if it still applies.
  /// Returns null when there is nothing to open or Safe Mode is on.
  NeuraAppScreen? settle(Object owner) {
    final screen = _pending;
    if (screen == null || _owner != owner) return null;
    _pending = null;
    _owner = null;
    if (_safeMode()) return null;
    return screen;
  }

  /// Forgets the pending screen for the reply [owner] without opening it.
  void drop(Object owner) {
    if (_owner != owner) return;
    _pending = null;
    _owner = null;
  }
}
