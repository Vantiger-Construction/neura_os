/// Process-local revocation only. No API here can authorize migration.
final class RecordMigrationRevocation {
  RecordMigrationRevocation._();
  static int _epoch = 0;
  static int _childDepth = 0;
  static bool _wipeStarted = false;
  static final _listeners = <void Function()>{};

  static int get epoch => _epoch;
  static bool get restricted => _wipeStarted || _childDepth != 0;
  static void addListener(void Function() listener) => _listeners.add(listener);
  static void removeListener(void Function() listener) =>
      _listeners.remove(listener);
  static void revoke({bool invalidateCaches = true}) {
    ++_epoch;
    if (!invalidateCaches) return;
    for (final listener in List.of(_listeners)) {
      listener();
    }
  }

  static void revokeForWipe() {
    _wipeStarted = true;
    revoke();
  }

  /// Nestable and idempotent; leaving child mode never restores a grant.
  static void Function() enterChild() {
    ++_childDepth;
    revoke();
    var closed = false;
    return () {
      if (closed) return;
      closed = true;
      --_childDepth;
      revoke();
    };
  }
}
