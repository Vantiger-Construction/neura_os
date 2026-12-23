import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/memory/memory_crypto.dart';

/// A check-in the person asked for after a hard moment.
///
/// Only two times are kept: when they asked and when Neura should ask how
/// they are. No words from the moment are stored, and nothing is scheduled
/// with the operating system: the check-in waits on Today inside the app.
@immutable
class CareCheckInLater {
  const CareCheckInLater({required this.askedAt, required this.dueAt});

  /// How long a check-in waits on Today after it is due before it lapses.
  static const lapseAfter = Duration(days: 3);

  final DateTime askedAt;
  final DateTime dueAt;

  bool isDue(DateTime now) => !now.isBefore(dueAt);
  bool hasLapsed(DateTime now) => !now.isBefore(dueAt.add(lapseAfter));

  Map<String, Object> toMap() => <String, Object>{
        'asked': askedAt.toUtc().toIso8601String(),
        'due': dueAt.toUtc().toIso8601String(),
      };

  static CareCheckInLater fromMap(Map<String, dynamic> map) => CareCheckInLater(
        askedAt: DateTime.parse(map['asked'] as String).toLocal(),
        dueAt: DateTime.parse(map['due'] as String).toLocal(),
      );

  /// A few hours from [now].
  static DateTime laterToday(DateTime now) => now.add(const Duration(hours: 3));

  /// 9 am on the day after [now].
  static DateTime tomorrowMorning(DateTime now) =>
      DateTime(now.year, now.month, now.day + 1, 9);
}

/// Keeps at most one [CareCheckInLater], encrypted at rest with the app's
/// per-install [MemoryCrypto] key like the safety plan.
///
/// The data wipe suspends writes, drains the queue and then removes
/// [directoryName].
class CareCheckInLaterStore {
  CareCheckInLaterStore._();

  static final CareCheckInLaterStore instance = CareCheckInLaterStore._();

  static const directoryName = 'neura_care_check_in';
  static const _fileName = 'check_in.json';

  @visibleForTesting
  Future<Directory> Function() documentsDirectory =
      getApplicationDocumentsDirectory;

  @visibleForTesting
  Future<MemoryCrypto> Function() cryptoFactory = MemoryCrypto.demo;

  /// Bumped after every change, so Today can show or hide its card.
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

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

  /// The pending check-in, or null. An unreadable file reads as none.
  Future<CareCheckInLater?> load() async {
    if (_writesSuspended) return null;
    final generation = _dataGeneration;
    try {
      final file = await _file();
      if (!_isCurrent(generation) || !await file.exists()) return null;
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final crypto = await _ensureCrypto();
      final map = await crypto.decryptJson(raw['blob'] as String);
      if (!_isCurrent(generation)) return null;
      return CareCheckInLater.fromMap(map);
    } catch (_) {
      return null;
    }
  }

  /// Asks Neura to check in at [dueAt], replacing any earlier request.
  Future<CareCheckInLater> schedule(DateTime dueAt, {DateTime? now}) {
    final saved =
        CareCheckInLater(askedAt: now ?? DateTime.now(), dueAt: dueAt);
    return _enqueue((generation) async {
      final crypto = await _ensureCrypto();
      final blob = await crypto.encryptJson(saved.toMap());
      _requireCurrent(generation);
      final file = await _file(create: true);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode({'blob': blob}), flush: true);
      if (!_isCurrent(generation)) {
        if (await temp.exists()) await temp.delete();
        throw StateError('Check-in write was invalidated.');
      }
      await temp.rename(file.path);
      return saved;
    });
  }

  /// Removes the pending check-in, if any.
  Future<void> clear() => _enqueue((generation) async {
        final file = await _file();
        _requireCurrent(generation);
        if (await file.exists()) await file.delete();
      });

  Future<T> _enqueue<T>(Future<T> Function(int generation) work) {
    if (_writesSuspended) {
      return Future<T>.error(StateError('Check-in writes are suspended.'));
    }
    final generation = _dataGeneration;
    Future<T> run() async {
      _requireCurrent(generation);
      final result = await work(generation);
      changes.value++;
      return result;
    }

    final next = _writeQueue.then<T>((_) => run(), onError: (_) => run());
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
    changes.value++;
    if (drainFailure != null) {
      throw StateError('Check-in writer shutdown could not be verified.');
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
      throw StateError('Check-in operation was invalidated.');
    }
  }
}
