import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_care_models.dart';
import 'package:neuro_companion/companion_tools/companion_followup_notifications.dart';
import 'package:neuro_companion/companion_tools/companion_privacy.dart';
import 'package:neuro_companion/companion_tools/companion_tools_models.dart';
import 'package:neuro_companion/companion_tools/companion_tools_service.dart';
import 'package:neuro_companion/companion_tools/companion_tools_store.dart';
import 'package:neuro_companion/planning/neura_daily_plan.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';

class _Disk implements CompanionToolsStore {
  CompanionToolsData value = CompanionToolsData();
  Completer<void>? pending;
  @override
  bool get authorityCurrent => true;
  @override
  Future<CompanionToolsData> read({required bool Function() current}) async {
    if (!current()) throw StateError('Revoked');
    return CompanionToolsData.fromJson(
        jsonDecode(jsonEncode(value.toJson())) as Map<String, dynamic>);
  }

  @override
  Future<void> write(CompanionToolsData next,
      {required bool Function() current}) async {
    await pending?.future;
    if (!current()) throw StateError('Revoked');
    value = next;
  }
}

class _Delivery implements CompanionFollowupDelivery {
  final scheduled = <String>[], cancelled = <String>[];
  Completer<void>? pending;
  bool fail = false;
  @override
  Future<void> sync(CompanionFollowup f,
      {required bool Function() current}) async {
    await pending?.future;
    if (!current() || fail) throw StateError('Notification unconfirmed');
    if (f.notify && !f.done) {
      scheduled.add(f.id);
    } else {
      cancelled.add(f.id);
    }
  }

  @override
  Future<void> cancel(String id) async {
    cancelled.add(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Disk disk;
  late _Delivery delivery;
  late CompanionToolsService service;
  var now = DateTime.utc(2026, 11, 29, 12);
  CompanionToolsPermit permit() =>
      service.beginChange(directUserGesture: true, current: () => true);
  setUp(() async {
    now = DateTime.utc(2026, 11, 29, 12);
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
    CompanionPrivacy.reveal();
    CompanionToolsService.resetWipeForTesting();
    disk = _Disk();
    delivery = _Delivery();
    service = CompanionToolsService(
        store: disk,
        delivery: delivery,
        now: () => now,
        requirePreferences: false,
        profileMode: () => false);
    await service.load(current: () => true);
  });
  tearDown(() async {
    await CompanionToolsService.drainAllForDataWipe();
    service.dispose();
    CompanionToolsService.resetWipeForTesting();
    CompanionPrivacy.reveal();
    SafeBoot.instance.safeMode.value = false;
  });
  CompanionChapter chapter({DateTime? review}) => CompanionChapter(
      id: 'chapter-fiction',
      title: 'Fictional move',
      context: 'Packing a fictional room',
      reviewAt: review ?? now.add(const Duration(days: 2)));
  test('new records survive serialization without replacing older routines',
      () async {
    await service.saveChapter(permit(), chapter());
    await service.saveApproach(
        permit(),
        CompanionHelpfulApproach(
            id: 'feedback',
            situation: 'Fictional busy day',
            approach: 'Quiet writing',
            result: CompanionHelpfulness.helped,
            recordedAt: now));
    await service.saveFollowup(
        permit(),
        CompanionFollowup(
            id: 'followup',
            topic: 'Fictional conversation',
            dueAt: now.add(const Duration(days: 1))));
    await service.saveRoutine(
        permit(),
        CompanionRoutine(
            id: 'routine',
            name: 'Fictional task',
            phrase: 'fictional start',
            steps: ['Choose a page'],
            updatedAt: now));
    await service.load(current: () => true);
    expect(service.data.chapters.single.context, 'Packing a fictional room');
    expect(service.data.approaches.single.result, CompanionHelpfulness.helped);
    expect(service.data.followups.single.topic, 'Fictional conversation');
    expect(service.data.routines, hasLength(1));
    await service.remove(permit(), 'routine', 'routine');
    expect(service.data.chapters, hasLength(1));
    expect(service.data.followups, hasLength(1));
  });
  test('version one tool records migrate in memory with empty new collections',
      () {
    final old = CompanionToolsData.fromJson(
        {'version': 1, 'routines': [], 'bookmarks': [], 'decisions': []});
    expect(old.chapters, isEmpty);
    expect(old.followups, isEmpty);
    expect(old.approaches, isEmpty);
    expect(old.toJson()['version'], 2);
  });
  test(
      'chapters require explicit selection, stay one-use, expire and reject outdated context',
      () async {
    await service.saveChapter(permit(), chapter());
    expect(
        () => service.selectCareContext(
            chapterId: 'chapter-fiction', directUserGesture: false),
        throwsStateError);
    final grant = service.selectCareContext(
        chapterId: 'chapter-fiction', directUserGesture: true);
    expect(grant.consume(), contains('Fictional move'));
    expect(grant.consume, throwsStateError);
    final expired = service.selectCareContext(
        chapterId: 'chapter-fiction', directUserGesture: true);
    now = now.add(const Duration(minutes: 2));
    expect(expired.consume, throwsStateError);
    now = now.add(const Duration(days: 3));
    expect(
        () => service.selectCareContext(
            chapterId: 'chapter-fiction', directUserGesture: true),
        throwsStateError);
  });
  test('private context grant is revoked by edits, background and privacy',
      () async {
    await service.saveChapter(permit(), chapter());
    final changed = service.selectCareContext(
        chapterId: 'chapter-fiction', directUserGesture: true);
    await service.saveChapter(permit(), chapter());
    expect(changed.consume, throwsStateError);
    final background = service.selectCareContext(
        chapterId: 'chapter-fiction', directUserGesture: true);
    service.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(background.consume, throwsStateError);
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await service.load(current: () => true);
    final curtain = service.selectCareContext(
        chapterId: 'chapter-fiction', directUserGesture: true);
    CompanionPrivacy.hide();
    expect(curtain.consume, throwsStateError);
  });
  test(
      'follow-up cancellation, completion and postponing retain only explicit intent',
      () async {
    final f = CompanionFollowup(
        id: 'followup',
        topic: 'Fictional meeting',
        dueAt: now.add(const Duration(days: 1)),
        notify: true);
    await service.saveFollowup(permit(), f);
    expect(delivery.scheduled, ['followup']);
    await service.saveFollowup(
        permit(), f.change(dueAt: now.add(const Duration(days: 2))));
    expect(
        service.data.followups.single.dueAt, now.add(const Duration(days: 2)));
    await service.saveFollowup(permit(), f.change(done: true));
    expect(delivery.cancelled, ['followup']);
    await service.remove(permit(), 'followup', f.id);
    expect(delivery.cancelled, ['followup', 'followup']);
  });
  test(
      'a notification failure preserves the saved record and forces a fresh review',
      () async {
    delivery.fail = true;
    await expectLater(
        service.saveFollowup(
            permit(),
            CompanionFollowup(
                id: 'followup',
                topic: 'Fictional meeting',
                dueAt: now.add(const Duration(days: 1)),
                notify: true)),
        throwsStateError);
    expect(disk.value.followups, hasLength(1));
    expect(service.loaded, isFalse);
    await service.load(current: () => true);
    expect(service.data.followups, hasLength(1));
  });
  test('wipe drains pending follow-up work and rejects its late notification',
      () async {
    delivery.pending = Completer<void>();
    final operation = service.saveFollowup(
        permit(),
        CompanionFollowup(
            id: 'followup',
            topic: 'Fictional meeting',
            dueAt: now.add(const Duration(days: 1)),
            notify: true));
    final checked = expectLater(operation, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    CompanionToolsService.suspendAllForDataWipe();
    var drained = false;
    final drain =
        CompanionToolsService.drainAllForDataWipe().then((_) => drained = true);
    await Future<void>.delayed(Duration.zero);
    expect(drained, isFalse);
    delivery.pending!.complete();
    await checked;
    await drain;
    expect(delivery.scheduled, isEmpty);
  });
  test(
      'energy previews preserve finished work, postpone visibly and require renewed approval',
      () {
    final plan = NeuraDailyPlan();
    addTearDown(plan.dispose);
    plan.preview('Fictional day', ['Finished', 'Read', 'Write', 'Review']);
    plan.approve();
    plan.complete(0, true);
    final preview = plan.previewEnergy(CompanionEnergy.low);
    expect(preview.keep, ['Read']);
    expect(preview.postpone, ['Write', 'Review']);
    expect(plan.steps, hasLength(4));
    expect(plan.approved, isTrue);
    plan.applyEnergy(CompanionEnergy.low);
    expect(plan.steps, ['Finished', 'Read']);
    expect(plan.isComplete(0), isTrue);
    expect(plan.postponed, ['Write', 'Review']);
    expect(plan.approved, isFalse);
    plan.undoEdit();
    expect(plan.steps, hasLength(4));
    expect(plan.postponed, isEmpty);
  });
}
