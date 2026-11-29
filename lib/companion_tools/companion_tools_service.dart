import 'dart:async';

import 'package:flutter/widgets.dart';

import '../profiles/local_profile_service.dart';
import '../reliability/safe_boot.dart';
import '../startup/neura_prefs_cache.dart';
import 'companion_privacy.dart';
import 'companion_tools_models.dart';
import 'companion_tools_store.dart';

class CompanionToolsPermit {
  CompanionToolsPermit._(
      this.owner, this.epoch, this.revision, this.issued, this.current);
  final CompanionToolsService owner;
  final int epoch, revision;
  final DateTime issued;
  final bool Function() current;
  bool used = false, revoked = false;
  void revoke() => revoked = true;
}

/// Encrypted authored routines, decisions and bookmarks, kept apart from memory.
/// One active operation; lifecycle revocation precedes asynchronous shutdown.
class CompanionToolsService extends ChangeNotifier with WidgetsBindingObserver {
  CompanionToolsService(
      {CompanionToolsStore? store,
      DateTime Function()? now,
      bool Function()? profileMode,
      bool requirePreferences = true})
      : _store = store ?? EncryptedCompanionToolsStore(),
        _now = now ?? DateTime.now,
        _profileMode =
            profileMode ?? (() => LocalProfileService.instance.enabled),
        _requirePreferences = requirePreferences {
    WidgetsBinding.instance.addObserver(this);
    SafeBoot.instance.safeMode.addListener(_boundary);
    SafeBoot.instance.restartRequired.addListener(_boundary);
    LocalProfileService.instance.addListener(_boundary);
    CompanionPrivacy.active.addListener(_boundary);
    _owners.add(this);
  }
  static final instance = CompanionToolsService();
  static final _owners = <CompanionToolsService>{};
  static final _active = <Future<void>>{};
  static bool _suspended = false;
  @visibleForTesting
  static Duration drainTimeout = const Duration(seconds: 30);
  static void suspendAllForDataWipe() {
    _suspended = true;
    for (final owner in _owners.toList()) {
      owner._invalidate();
    }
  }

  static Future<void> drainAllForDataWipe() =>
      Future.wait(_active.toList()).timeout(drainTimeout);
  @visibleForTesting
  static void resetWipeForTesting() {
    if (_active.isNotEmpty) throw StateError('Tools operations are pending.');
    _suspended = false;
    drainTimeout = const Duration(seconds: 30);
  }

  final CompanionToolsStore _store;
  final DateTime Function() _now;
  final bool Function() _profileMode;
  final bool _requirePreferences;
  CompanionToolsData _data = CompanionToolsData();
  bool _loaded = false, _busy = false, _disposed = false, _foreground = true;
  int _epoch = 0, _revision = 0;
  bool get available =>
      !_disposed &&
      !_suspended &&
      _foreground &&
      !_profileMode() &&
      !SafeBoot.instance.safeMode.value &&
      !SafeBoot.instance.restartRequired.value &&
      !CompanionPrivacy.active.value &&
      (!_requirePreferences || NeuraPrefsCache.prefsOrNull != null) &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);
  bool get loaded => available && _loaded && _store.authorityCurrent;
  bool get busy => _busy;
  CompanionToolsData get data => loaded ? _data : CompanionToolsData();
  Future<void> _track(Future<void> Function() work) {
    final operation = Future<void>.sync(work);
    final drain =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _active.add(drain);
    unawaited(drain.whenComplete(() => _active.remove(drain)));
    return operation;
  }

  Future<void> load({required bool Function() current}) {
    if (!available || _busy || !current()) {
      return Future.error(StateError('Tools review is unavailable.'));
    }
    final epoch = _epoch;
    _busy = true;
    return _track(() async {
      try {
        final value = await _store.read(
            current: () => available && current() && epoch == _epoch);
        if (!available || !current() || epoch != _epoch) {
          throw StateError('Tools review ended.');
        }
        _data = value;
        _loaded = true;
      } catch (_) {
        _data = CompanionToolsData();
        _loaded = false;
        rethrow;
      } finally {
        _busy = false;
        if (!_disposed) notifyListeners();
      }
    });
  }

  CompanionToolsPermit beginChange(
      {required bool directUserGesture, required bool Function() current}) {
    if (!directUserGesture || !loaded || _busy || !current()) {
      throw StateError('Review saved tools before making this change.');
    }
    return CompanionToolsPermit._(this, _epoch, _revision, _now(), current);
  }

  bool _valid(CompanionToolsPermit p) =>
      identical(p.owner, this) &&
      loaded &&
      !p.revoked &&
      p.epoch == _epoch &&
      p.revision == _revision &&
      p.current() &&
      !_now().isBefore(p.issued) &&
      _now().isBefore(p.issued.add(const Duration(minutes: 2)));
  Future<void> _save(CompanionToolsPermit permit, CompanionToolsData next) {
    if (!_valid(permit) || permit.used || _busy) {
      return Future.error(StateError('This change expired.'));
    }
    permit.used = true;
    _busy = true;
    return _track(() async {
      try {
        await _store.write(next, current: () => _valid(permit));
        if (!_valid(permit)) throw StateError('This tools session ended.');
        _data = next;
        _revision++;
      } catch (_) {
        _loaded = false;
        _data = CompanionToolsData();
        rethrow;
      } finally {
        permit.revoke();
        _busy = false;
        if (!_disposed) notifyListeners();
      }
    });
  }

  Future<void> saveRoutine(CompanionToolsPermit p, CompanionRoutine routine) =>
      _save(
          p,
          CompanionToolsData(routines: [
            ...data.routines.where((r) => r.id != routine.id),
            routine
          ], bookmarks: data.bookmarks, decisions: data.decisions));
  Future<void> saveBookmark(
          CompanionToolsPermit p, CompanionBookmark bookmark) =>
      _save(
          p,
          CompanionToolsData(
              routines: data.routines,
              bookmarks: [
                ...data.bookmarks.where((b) => b.id != bookmark.id),
                bookmark
              ],
              decisions: data.decisions));
  Future<void> saveDecision(
          CompanionToolsPermit p, CompanionDecision decision) =>
      _save(
          p,
          CompanionToolsData(
              routines: data.routines,
              bookmarks: data.bookmarks,
              decisions: [
                ...data.decisions.where((d) => d.id != decision.id),
                decision
              ]));
  Future<void> remove(CompanionToolsPermit p, String kind, String id) {
    if (!{'routine', 'bookmark', 'decision'}.contains(kind)) {
      throw ArgumentError('Unknown tool.');
    }
    return _save(
        p,
        CompanionToolsData(
            routines: data.routines
                .where((r) => kind != 'routine' || r.id != id)
                .toList(),
            bookmarks: data.bookmarks
                .where((r) => kind != 'bookmark' || r.id != id)
                .toList(),
            decisions: data.decisions
                .where((r) => kind != 'decision' || r.id != id)
                .toList()));
  }

  CompanionRoutine? matchRoutine(String request) {
    if (!loaded) return null;
    final matches = data.routines.where((r) => r.matches(request)).toList();
    return matches.length == 1 ? matches.single : null;
  }

  void _invalidate() {
    _epoch++;
    _loaded = false;
    _data = CompanionToolsData();
    if (!_disposed) notifyListeners();
  }

  void _boundary() {
    if (!available) _invalidate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _invalidate();
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _data = CompanionToolsData();
    _owners.remove(this);
    WidgetsBinding.instance.removeObserver(this);
    SafeBoot.instance.safeMode.removeListener(_boundary);
    SafeBoot.instance.restartRequired.removeListener(_boundary);
    LocalProfileService.instance.removeListener(_boundary);
    CompanionPrivacy.active.removeListener(_boundary);
    super.dispose();
  }
}
