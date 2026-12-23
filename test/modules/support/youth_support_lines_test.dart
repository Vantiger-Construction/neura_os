import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/guardrails/support_resources.dart';
import 'package:neuro_companion/modules/support/human_support_screen.dart';
import 'package:neuro_companion/reliability/safe_boot.dart';

void main() {
  setUp(() {
    SafeBoot.instance.safeMode.value = false;
    SafeBoot.instance.restartRequired.value = false;
  });

  Future<void> pickRegion(
      WidgetTester tester, bool youth, String region) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(850, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
        MaterialApp(home: HumanSupportScreen(urgentOnly: true, youth: youth)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(region));
    await tester.tap(find.text(region));
    await tester.pumpAndSettle();
  }

  testWidgets('a young person sees the youth line for their country',
      (tester) async {
    await pickRegion(tester, true, 'Australia');
    expect(find.text('Call 13 11 14'), findsOneWidget);
    expect(find.byKey(const ValueKey('youth-line')), findsOneWidget);
    expect(find.textContaining('Kids Helpline: call 1800 55 1800'),
        findsOneWidget);
    expect(find.text(SupportResources.youthTrustedAdult), findsOneWidget);
  });

  testWidgets('a young person elsewhere still hears about a trusted adult',
      (tester) async {
    await pickRegion(tester, true, 'Germany');
    expect(find.byKey(const ValueKey('youth-line')), findsNothing);
    expect(find.text(SupportResources.youthTrustedAdult), findsOneWidget);
  });

  testWidgets('adults see no youth line', (tester) async {
    await pickRegion(tester, false, 'Canada');
    expect(find.text('Call or text 9-8-8'), findsOneWidget);
    expect(find.byKey(const ValueKey('youth-line')), findsNothing);
    expect(find.text(SupportResources.youthTrustedAdult), findsNothing);
  });

  test('every youth region on screen has a youth line in the chat wording', () {
    const screenToCode = {
      SupportRegion.canada: 'ca',
      SupportRegion.ukIreland: 'gb',
      SupportRegion.australia: 'au',
      SupportRegion.newZealand: 'nz',
    };
    for (final region in SupportRegion.values) {
      expect(region.youth.isNotEmpty, screenToCode.containsKey(region),
          reason: region.name);
    }
    screenToCode.forEach((region, code) {
      expect(SupportResources.youthByRegion, contains(code));
    });
  });
}
