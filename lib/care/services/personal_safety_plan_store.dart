import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/memory/memory_crypto.dart';
import '../models/personal_safety_plan.dart';

/// Keeps the person's safety plan encrypted at rest on this device, using
/// the app's per-install [MemoryCrypto] key like the therapy journal.
///
/// The plan is one small file, replaced on each save through a temporary
/// file so a failed write never leaves half a plan. The data wipe suspends
/// writes, drains the queue and then removes the directory.
class PersonalSafetyPlanStore {
  PersonalSafetyPlanStore._();

  static final PersonalSafetyPlanStore instance = PersonalSafetyPlanStore._();

  static const directoryName = 'neura_safety_plan';
  static const _fileName = 'plan.json';

  @visibleForTesting
  Future<Directory> Function() documentsDirectory =
      getApplicationDocumentsDirectory;

  @visibleForTesting
  Future<MemoryCrypto> Function() cryptoFactory = MemoryCrypto.demo;

  MemoryCrypto? _crypto;
  Future<void> _writeQueue = Future<void>.value();
  bool _writesSuspended = false;
  int _dataGeneration = 0;

  Future<MemoryCrypto> _ensureCrypto() async =>
      _crypto ??= await cryptoFactory();

  Future<File> _file({bool create = false}) async {
    final documents = await documentsDirectory();
    final dir =
        Directory('${documents.path}${Platform.pathSeparator}$directoryName');
    if (create && !await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}$_fileName');
  }

  /// The saved plan, or an empty one. An unreadable file reads as empty
  /// rather than throwing, so the screen always opens.
  Future<PersonalSafetyPlan> load() async {
    if (_writesSuspended) return PersonalSafetyPlan();
    final generation = _dataGeneration;
    try {
      final file = await _file();
      if (!_isCurrent(generation) || !await file.exists()) {
        return PersonalSafetyPlan();
      }
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final crypto = await _ensureCrypto();
      final map = await crypto.decryptJson(raw['blob'] as String);
      if (!_isCurrent(generation)) return PersonalSafetyPlan();
      return PersonalSafetyPlan.fromMap(map);
    } catch (_) {
      return PersonalSafetyPlan();
    }
  }

  /// Replaces the saved plan with [plan] and returns what was saved.
  Future<PersonalSafetyPlan> save(PersonalSafetyPlan plan) {
    if (_writesSuspended) {
      return Future<PersonalSafetyPlan>.error(
        StateError('Safety plan writes are suspended.'),
      );
    }
    final generation = _dataGeneration;
    Future<PersonalSafetyPlan> run() async {
      _requireCurrent(generation);
      final saved = PersonalSafetyPlan(
        entries: <SafetyPlanSection, List<String>>{
          for (final section in SafetyPlanSection.values)
            section: <String>[
              for (final item in plan[section])
                item.length > PersonalSafetyPlan.maxItemLength
                    ? item.substring(0, PersonalSafetyPlan.maxItemLength)
                    : item,
            ],
        },
        updatedAt: DateTime.now(),
      );
      final crypto = await _ensureCrypto();
      final blob = await crypto.encryptJson(saved.toMap());
      _requireCurrent(generation);
      final file = await _file(create: true);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode({'blob': blob}), flush: true);
      if (!_isCurrent(generation)) {
        if (await temp.exists()) await temp.delete();
        throw StateError('Safety plan write was invalidated.');
      }
      await temp.rename(file.path);
      return saved;
    }

    final next = _writeQueue.then<PersonalSafetyPlan>(
      (_) => run(),
      onError: (_) => run(),
    );
    _writeQueue = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  /// Called by the data wipe before it removes [directoryName]: stops new
  /// writes and waits for any write already admitted.
  Future<void> resetAfterDataWipe() async {
    _writesSuspended = true;
    _dataGeneration += 1;
    Object? drainFailure;
    try {
      await _writeQueue.timeout(const Duration(seconds: 3));
    } catch (error) {
      drainFailure = error;
    }
    _crypto = null;
    _writeQueue = Future<void>.value();
    if (drainFailure != null) {
      throw StateError('Safety plan writer shutdown could not be verified.');
    }
  }

  @visibleForTesting
  void resetWipeForTesting() {
    _writesSuspended = false;
    _crypto = null;
    _writeQueue = Future<void>.value();
  }

  bool _isCurrent(int generation) =>
      !_writesSuspended && generation == _dataGeneration;

  void _requireCurrent(int generation) {
    if (!_isCurrent(generation)) {
      throw StateError('Safety plan operation was invalidated.');
    }
  }
}
