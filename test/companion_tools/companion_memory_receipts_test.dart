import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/companion_tools/companion_privacy.dart';
import 'package:neuro_companion/encrypted_memory/companion_memory_service.dart';
import 'package:neuro_companion/encrypted_memory/encrypted_memory_contracts.dart';
import '../helpers/companion_memory_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(CompanionPrivacy.reveal);
  test(
      'outdated notes retain provenance for review and stay out of prompts across restart',
      () async {
    final f = await CompanionMemoryFixture.create();
    await f.disk.run(() async {
      await f.seed('Fictional preference from last month.');
      final review = f.grant(CompanionMemoryUse.review);
      final record =
          (await f.memory.recall(review, use: CompanionMemoryUse.review))
              .single;
      final oldPrompt = f.grant(CompanionMemoryUse.prompt);
      final originalDate = record.createdAtUtc;
      f.now = f.now.add(const Duration(days: 1));
      final permit = f.grant(CompanionMemoryUse.correct);
      await f.memory.changeNote(permit,
          recordId: record.id, replacement: record.value, outdated: true);
      expect(oldPrompt.requireCurrent,
          throwsA(isA<EncryptedMemoryPolicyViolation>()));
      final restarted = f.owner();
      final freshReview = restarted.authorize(CompanionMemoryUse.review,
          directUserGesture: true);
      final retired =
          (await restarted.recall(freshReview, use: CompanionMemoryUse.review))
              .single;
      expect(CompanionMemoryService.isOutdated(retired), isTrue);
      expect(retired.createdAtUtc, originalDate);
      expect(retired.provenance.reviewedAtUtc, f.now);
      final prompt = restarted.authorize(CompanionMemoryUse.prompt,
          directUserGesture: true);
      expect(await restarted.recall(prompt, use: CompanionMemoryUse.prompt),
          isEmpty);
      final correction = restarted.authorize(CompanionMemoryUse.correct,
          directUserGesture: true);
      await restarted.changeNote(correction,
          recordId: retired.id, replacement: 'Fictional current preference.');
      final currentPrompt = restarted.authorize(CompanionMemoryUse.prompt,
          directUserGesture: true);
      final current = (await restarted.recall(currentPrompt,
              use: CompanionMemoryUse.prompt))
          .single;
      expect(current.value, 'Fictional current preference.');
      expect(CompanionMemoryService.isOutdated(current), isFalse);
      restarted.revokePermissions();
    });
  });
  test(
      'privacy revokes reviewed and prompt permissions even without the app shell',
      () async {
    final f = await CompanionMemoryFixture.create();
    await f.disk.run(() async {
      await f.seed();
      final review = f.grant(CompanionMemoryUse.review);
      await f.memory.recall(review, use: CompanionMemoryUse.review);
      CompanionPrivacy.hide();
      expect(review.requireCurrent,
          throwsA(isA<EncryptedMemoryPolicyViolation>()));
      expect(() => f.grant(CompanionMemoryUse.prompt),
          throwsA(isA<EncryptedMemoryPolicyViolation>()));
      CompanionPrivacy.reveal();
      expect(review.requireCurrent,
          throwsA(isA<EncryptedMemoryPolicyViolation>()));
    });
  });
}
