import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/avatar/renderers/neura_walk_view.dart';

const _standingKey = Key('standing');

class _MissingBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      throw StateError('Synthetic missing atlas');
}

Widget _host({
  bool enabled = true,
  bool reduceMotion = false,
  bool tickers = true,
  AssetBundle? bundle,
}) =>
    MaterialApp(
      home: DefaultAssetBundle(
        bundle: bundle ?? rootBundle,
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: TickerMode(
            enabled: tickers,
            child: Center(
              child: SizedBox.square(
                dimension: 300,
                child: NeuraWalkView(
                  enabled: enabled,
                  standing: const SizedBox(key: _standingKey),
                ),
              ),
            ),
          ),
        ),
      ),
    );

Finder get _walking => find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is NeuraWalkPainter,
    );

NeuraWalkPainter _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(_walking).painter! as NeuraWalkPainter;

Future<void> _decode(WidgetTester tester) async {
  await tester.runAsync(
    () => precacheImage(
      const ExactAssetImage(kNeuraWalkAsset),
      tester.element(find.byType(NeuraWalkView)),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  test('the cycle covers every frame once and wraps', () {
    final step = kNeuraWalkCycle ~/ kNeuraWalkFrames;
    expect(
      [for (var i = 0; i < kNeuraWalkFrames; i++) neuraWalkFrameAt(step * i)],
      List.generate(kNeuraWalkFrames, (i) => i),
    );
    expect(neuraWalkFrameAt(kNeuraWalkCycle), 0);
  });

  testWidgets('walks with both arms down inside the art box', (tester) async {
    await tester.pumpWidget(_host());
    await _decode(tester);
    expect(_walking, findsOneWidget);
    expect(find.byKey(_standingKey), findsNothing);

    final first = _painter(tester).frame.value;
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_painter(tester).frame.value, isNot(first));

    final atlas = _painter(tester).atlas;
    expect(atlas.width * atlas.height * 4, lessThan(15 * 1024 * 1024));
    final data = await tester.runAsync(
      () => atlas.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final width = kNeuraWalkFrameSize.width.toInt();
    final height = kNeuraWalkFrameSize.height.toInt();
    for (var frame = 0; frame < kNeuraWalkFrames; frame++) {
      final left = (frame % kNeuraWalkColumns) * width;
      final top = (frame ~/ kNeuraWalkColumns) * height;
      // A T-pose reaches both edges at shoulder height.
      for (var y = 100; y < 190; y++) {
        for (final x in [20, width - 20]) {
          final offset = ((top + y) * atlas.width + left + x) * 4 + 3;
          expect(data!.getUint8(offset), 0, reason: 'frame $frame at $x, $y');
        }
      }
    }
    expect(
      (Offset.zero & const Size.square(300)).contains(
        NeuraWalkPainter.destinationFor(const Size.square(300)).bottomRight,
      ),
      isTrue,
    );
  });

  testWidgets('stands whenever motion is off and walks again after',
      (tester) async {
    await tester.pumpWidget(_host());
    await _decode(tester);
    for (final still in [
      _host(enabled: false),
      _host(reduceMotion: true),
      _host(tickers: false),
    ]) {
      await tester.pumpWidget(still);
      expect(find.byKey(_standingKey), findsOneWidget);
      await tester.pump(); // Drain the frame her last step requested.
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(_host());
      await _decode(tester);
      expect(_walking, findsOneWidget);
    }

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byKey(_standingKey), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await _decode(tester);
    expect(_walking, findsOneWidget);
  });

  testWidgets('a missing atlas leaves her standing', (tester) async {
    await tester.pumpWidget(_host(bundle: _MissingBundle()));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(_standingKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
