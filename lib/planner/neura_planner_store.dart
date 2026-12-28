import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/memory/memory_crypto.dart';
import '../core/memory/session_preference.dart';
import '../notifications/neura_notifications_prefs.dart';
import '../notifications/neura_notifications_service.dart';
import '../profiles/local_profile_service.dart';
import '../startup/neura_prefs_cache.dart';
import 'neura_planner_entry.dart';

/// Schedules and cancels the one reminder a planner entry may have.
abstract interface class PlannerReminderScheduler {
  Future<void> schedulePlannerReminder(NeuraPlannerEntry entry);
  Future<void> cancelPlannerReminder(String entryId);
}

class _NotificationsPlannerReminderScheduler
    implements PlannerReminderScheduler {
  const _NotificationsPlannerReminderScheduler();

  @override
  Future<void> schedulePlannerReminder(NeuraPlannerEntry entry) =>
      NeuraNotificationsService.instance.schedulePlannerReminder(
        entryId: entry.id,
        kind: entry.kind,
        title: entry.title,
        at: entry.reminderAt!,
      );

  @override
  Future<void> cancelPlannerReminder(String entryId) =>
      NeuraNotificationsService.instance.cancelPlannerReminder(entryId);
}

/// The person's private daily planner: appointments, bills that are due,
/// events and notes, kept encrypted on this device only.
///
/// Writes are serialized, re-checked against Safe Mode-independent session
/// gates (data wipe, profile switch) at every await, and drained before a
/// wipe, matching [PromiseService]. Local profile sessions (Kids and other
/// profiles) have no planner.
class NeuraPlannerStore extends ChangeNotifier {
  NeuraPlannerStore._({
    PlannerReminderScheduler? scheduler,
    bool Function()? remindersEnabled,
  })  : _scheduler =
            scheduler ?? const _NotificationsPlannerReminderScheduler(),
        _remindersEnabled = remindersEnabled ??
            (() => NeuraNotificationsPrefsController
                .instance.prefs.value.plannerReminderEnabled);

  static final NeuraPlannerStore instance = NeuraPlannerStore._();

  @visibleForTesting
  factory NeuraPlannerStore.forTesting({
    required PlannerReminderScheduler scheduler,
    bool Function()? remindersEnabled,
  }) =>
      NeuraPlannerStore._(
        scheduler: scheduler,
        remindersEnabled: remindersEnabled ?? () => true,
      );

  static const storageKey = 'neura_planner_entries';

  /// Upper bound on stored entries, so a runaway caller cannot grow the
  /// encrypted blob without limit.
  static const int maxEntries = 2000;

  final _uuid = const Uuid();
  final PlannerReminderScheduler _scheduler;
  final bool Function() _remindersEnabled;

  List<NeuraPlannerEntry>? _cache;
  Future<void> _tail = Future<void>.value();
  int _generation = 0;
  bool _suspended = false;

  void suspendForDataWipe() {
    _suspended = true;
    _generation++;
  }

  void invalidateSession() {
    _generation++;
    _cache = null;
  }

  Future<void> drainForDataWipe() => _tail.timeout(const Duration(seconds: 30));

  void resetAfterDataWipe() {
    _cache = null;
  }

  @visibleForTesting
  static void resetWipeGateForTesting() {
    instance._suspended = false;
    instance._generation++;
    instance._cache = null;
  }

  Future<T> _run<T>(Future<T> Function(void Function()) operation,
      {bool Function()? stillAllowed}) {
    final generation = _generation;
    final epoch = LocalProfileService.instance.epoch;
    void requireCurrent() {
      if (_suspended ||
          generation != _generation ||
          epoch != LocalProfileService.instance.epoch ||
          LocalProfileService.instance.enabled ||
          stillAllowed?.call() == false) {
        throw StateError('This planner request is no longer available.');
      }
    }

    try {
      requireCurrent();
    } catch (e, st) {
      return Future.error(e, st);
    }
    final next = _tail.then((_) async {
      requireCurrent();
      try {
        final result = await operation(requireCurrent);
        requireCurrent();
        return result;
      } catch (_) {
        _cache = null;
        rethrow;
      }
    });
    _tail = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<List<NeuraPlannerEntry>> _load(void Function() requireCurrent) async {
    final cached = _cache;
    if (cached != null) return cached;
    await NeuraPrefsCache.init();
    requireCurrent();
    final raw = NeuraPrefsCache.prefs.getString(storageKey);
    if (raw == null) return _cache = <NeuraPlannerEntry>[];
    final data =
        (await (await MemoryCrypto.demo()).decryptJson(raw))['entries'];
    requireCurrent();
    return _cache = (data as List)
        .cast<Map<String, dynamic>>()
        .map(NeuraPlannerEntry.fromJson)
        .toList();
  }

  Future<void> _save(
      List<NeuraPlannerEntry> entries, void Function() requireCurrent) async {
    await NeuraPrefsCache.init();
    requireCurrent();
    final crypto = await MemoryCrypto.demo();
    crypto.requireOsBackedKey();
    requireCurrent();
    final data = await crypto
        .encryptJson({'entries': entries.map((e) => e.toJson()).toList()});
    await writeSessionPreference(
        NeuraPrefsCache.prefs, storageKey, data, requireCurrent);
    _cache = entries;
  }

  static int _byStart(NeuraPlannerEntry a, NeuraPlannerEntry b) {
    final byStart = a.start.compareTo(b.start);
    if (byStart != 0) return byStart;
    // Whole-day entries sit above timed ones on the same day.
    if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
    return a.createdAt.compareTo(b.createdAt);
  }

  /// Every entry, earliest first.
  Future<List<NeuraPlannerEntry>> all() => _run((requireCurrent) async {
        final entries = await _load(requireCurrent);
        return List<NeuraPlannerEntry>.unmodifiable(
            List<NeuraPlannerEntry>.of(entries)..sort(_byStart));
      });

  /// Entries on local days from [from] through [to], inclusive.
  Future<List<NeuraPlannerEntry>> between(DateTime from, DateTime to) =>
      _run((requireCurrent) async {
        final first = DateTime(from.year, from.month, from.day);
        final last = DateTime(to.year, to.month, to.day);
        final entries = await _load(requireCurrent);
        return List<NeuraPlannerEntry>.unmodifiable(entries
            .where((e) => !e.day.isBefore(first) && !e.day.isAfter(last))
            .toList()
          ..sort(_byStart));
      });

  Future<NeuraPlannerEntry> create({
    NeuraPlannerKind kind = NeuraPlannerKind.event,
    required String title,
    required DateTime day,
    int? minutes,
    String note = '',
    bool remind = false,
    bool addedByNeura = false,
    bool Function()? stillAllowed,
  }) =>
      _run((requireCurrent) async {
        final entries = await _load(requireCurrent);
        if (entries.length >= maxEntries) {
          throw StateError('The planner is full.');
        }
        final now = DateTime.now();
        final entry = NeuraPlannerEntry(
          id: _uuid.v4(),
          kind: kind,
          title: title,
          day: day,
          minutes: minutes,
          note: note,
          remind: remind,
          createdAt: now,
          addedByNeura: addedByNeura,
        );
        if (entry.title.isEmpty) {
          throw ArgumentError('A planner entry needs a title.');
        }
        await _save([...entries, entry], requireCurrent);
        await _syncReminder(entry);
        notifyListeners();
        return entry;
      }, stillAllowed: stillAllowed);

  /// Replaces the stored entry that has [entry]'s id. Returns the entry as
  /// stored, or null when no entry has that id.
  Future<NeuraPlannerEntry?> update(
    NeuraPlannerEntry entry, {
    bool Function()? stillAllowed,
  }) =>
      _run((requireCurrent) async {
        final entries = await _load(requireCurrent);
        final index = entries.indexWhere((e) => e.id == entry.id);
        if (index == -1) return null;
        if (entry.title.isEmpty) {
          throw ArgumentError('A planner entry needs a title.');
        }
        final updated = entry.copyWith(updatedAt: DateTime.now());
        await _save(List.of(entries)..[index] = updated, requireCurrent);
        await _syncReminder(updated);
        notifyListeners();
        return updated;
      }, stillAllowed: stillAllowed);

  /// Removes and returns the entry with [id], or null when there is none.
  Future<NeuraPlannerEntry?> delete(String id) => _run((requireCurrent) async {
        final entries = await _load(requireCurrent);
        final index = entries.indexWhere((e) => e.id == id);
        if (index == -1) return null;
        final removed = entries[index];
        await _save(List.of(entries)..removeAt(index), requireCurrent);
        await _scheduler.cancelPlannerReminder(id);
        notifyListeners();
        return removed;
      });

  /// Puts [entry] back exactly as it was, replacing any entry with its id.
  /// Used by Undo after a change or a delete.
  Future<void> restore(NeuraPlannerEntry entry) => _run((requireCurrent) async {
        final entries = await _load(requireCurrent);
        final next = entries.where((e) => e.id != entry.id).toList()
          ..add(entry);
        await _save(next, requireCurrent);
        await _syncReminder(entry);
        notifyListeners();
      });

  /// Re-applies the planner-reminders preference to every entry.
  Future<void> syncAllReminders() => _run((requireCurrent) async {
        final entries = await _load(requireCurrent);
        for (final entry in entries) {
          requireCurrent();
          await _syncReminder(entry);
        }
      });

  Future<void> _syncReminder(NeuraPlannerEntry entry) async {
    final at = entry.reminderAt;
    if (at == null || !_remindersEnabled() || !at.isAfter(DateTime.now())) {
      await _scheduler.cancelPlannerReminder(entry.id);
      return;
    }
    await _scheduler.schedulePlannerReminder(entry);
  }
}
