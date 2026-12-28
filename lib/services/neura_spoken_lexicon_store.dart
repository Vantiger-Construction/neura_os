import 'dart:convert';
import 'package:flutter/widgets.dart';

import '../companion_tools/companion_privacy.dart';
import '../core/memory/memory_crypto.dart';
import '../core/memory/session_preference.dart';
import '../profiles/local_profile_service.dart';
import '../reliability/safe_boot.dart';
import '../startup/neura_prefs_cache.dart';
import 'neura_spoken_meaning.dart';

/// Explicitly remembered speech corrections are encrypted on this device.
class NeuraSpokenLexiconStore with WidgetsBindingObserver {
  NeuraSpokenLexiconStore._() {
    WidgetsBinding.instance.addObserver(this);
    SafeBoot.instance.safeMode.addListener(invalidate);
    SafeBoot.instance.restartRequired.addListener(invalidate);
    CompanionPrivacy.active.addListener(invalidate);
  }
  static final instance = NeuraSpokenLexiconStore._();
  static const _prefsKey = 'neura.voice.spoken_lexicon.v1';
  static const _enabledKey = 'neura.voice.use_spoken_corrections';
  final revision = ValueNotifier<int>(0);
  var _lexicon = NeuraSpokenLexicon();
  Future<void>? _tail;
  bool _loaded = false;
  bool _suspended = false;
  int _generation = 0;

  bool get _available {
    final state = WidgetsBinding.instance.lifecycleState;
    return !_suspended &&
        !LocalProfileService.instance.enabled &&
        !SafeBoot.instance.safeMode.value &&
        !SafeBoot.instance.restartRequired.value &&
        !CompanionPrivacy.active.value &&
        (state == null || state == AppLifecycleState.resumed);
  }

  bool get enabled => NeuraPrefsCache.prefsOrNull?.getBool(_enabledKey) ?? true;
  bool get available => _available;
  bool get canLearn => _available && enabled;
  List<NeuraSpokenCorrection> get entries =>
      _available ? _lexicon.entries : const [];
  String apply(String transcript) =>
      canLearn ? _lexicon.apply(transcript) : transcript;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) invalidate();
  }

  void invalidate() {
    _generation++;
    _loaded = false;
    _lexicon = NeuraSpokenLexicon();
    revision.value++;
  }

  Future<void> _run(Future<void> Function(void Function()) op,
      {bool Function()? permitted}) {
    final gen = _generation;
    final epoch = LocalProfileService.instance.epoch;
    void check() {
      if (!_available ||
          gen != _generation ||
          epoch != LocalProfileService.instance.epoch ||
          permitted?.call() == false) {
        throw StateError('Speech correction request expired.');
      }
    }

    Future<void> run() async {
      check();
      try {
        await op(check);
      } catch (_) {
        _loaded = false;
        _lexicon = NeuraSpokenLexicon();
        rethrow;
      }
    }

    final prior = _tail;
    final next =
        prior == null ? Future<void>.sync(run) : prior.then((_) => run());
    final barrier = next.then<void>((_) {}, onError: (Object _) {});
    _tail = barrier;
    barrier.whenComplete(() {
      if (identical(_tail, barrier)) _tail = null;
    });
    return next;
  }

  Future<void> _load(void Function() check) async {
    if (_loaded) return;
    final prefs = NeuraPrefsCache.prefs;
    final raw = prefs.getString(_prefsKey);
    var list = NeuraSpokenLexicon();
    if (raw != null) {
      final legacy = raw.trimLeft().startsWith('[');
      if (legacy) {
        list = NeuraSpokenLexicon.decode(raw);
        await _save(list, check);
      } else {
        final crypto = await MemoryCrypto.demo();
        check();
        final data = await crypto.decryptJson(raw);
        list = NeuraSpokenLexicon.decode(jsonEncode(data['entries']));
      }
    }
    check();
    _loaded = true;
    _lexicon = list;
  }

  Future<void> _save(NeuraSpokenLexicon next, void Function() check) async {
    String? data;
    if (!next.isEmpty) {
      final crypto = await MemoryCrypto.demo();
      check();
      crypto.requireOsBackedKey();
      data = await crypto.encryptJson(
          {'entries': next.entries.map((e) => e.toJson()).toList()});
    }
    await writeSessionPreference(NeuraPrefsCache.prefs, _prefsKey, data, check);
  }

  Future<void> load() => _run(_load);
  Future<void> remember(NeuraSpokenCorrection correction,
          {bool Function()? stillAllowed}) =>
      _run((check) async {
        await _load(check);
        final next = NeuraSpokenLexicon(_lexicon.entries)..add(correction);
        await _save(next, check);
        check();
        _lexicon = next;
        revision.value++;
      }, permitted: () => enabled && (stillAllowed?.call() ?? true));

  Future<void> forget(String heard) => _run((check) async {
        await _load(check);
        final next = NeuraSpokenLexicon(_lexicon.entries);
        if (!next.remove(heard)) return;
        await _save(next, check);
        check();
        _lexicon = next;
        revision.value++;
      });

  Future<void> clear() => _run((check) async {
        await writeSessionPreference(
            NeuraPrefsCache.prefs, _prefsKey, null, check);
        check();
        _lexicon = NeuraSpokenLexicon();
        _loaded = true;
        revision.value++;
      });

  Future<void> setEnabled(bool value) {
    invalidate();
    return _run((check) async {
      check();
      if (!await NeuraPrefsCache.prefs.setBool(_enabledKey, value)) {
        throw StateError('The correction preference could not be saved.');
      }
      revision.value++;
    });
  }

  void suspendForDataWipe() {
    _suspended = true;
    invalidate();
  }

  Future<void> drain() =>
      (_tail ?? Future<void>.value()).timeout(const Duration(seconds: 30));
  void resetAfterDataWipe() => invalidate();
  @visibleForTesting
  void resetForTest() {
    _suspended = false;
    invalidate();
  }
}
