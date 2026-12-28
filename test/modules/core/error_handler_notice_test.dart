import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/modules/core/error_handler.dart';

/// Reports an error notice from inside a build, as a framework error caught
/// mid-frame does. Synthetic text only.
class _NoticeDuringBuild extends StatelessWidget {
  const _NoticeDuringBuild(this.times);
  final int times;

  @override
  Widget build(BuildContext context) {
    for (var i = 0; i < times; i++) {
      ErrorHandler.debugNotice('Synthetic notice');
    }
    return const SizedBox();
  }
}

void main() {
  Future<void> pumpWith(WidgetTester tester, int times) => tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: ErrorHandler.scaffoldMessengerKey,
          home: Scaffold(body: _NoticeDuringBuild(times)),
        ),
      );

  testWidgets('a notice raised during a build waits for the frame to end', (
    tester,
  ) async {
    await pumpWith(tester, 1);
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.text('Synthetic notice'), findsOneWidget);
  });

  testWidgets('several notices in one frame show one snackbar', (
    tester,
  ) async {
    await pumpWith(tester, 3);
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.text('Synthetic notice'), findsOneWidget);
  });
}
