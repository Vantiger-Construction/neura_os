import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/avatar/avatar_controller.dart';
import 'package:neuro_companion/avatar/avatar_controller_viseme_ext.dart';
import 'package:neuro_companion/avatar/motion/neura_gesture.dart';
import 'package:neuro_companion/avatar/motion/neura_motion_engine.dart';
import 'package:neuro_companion/avatar/renderers/neura_live_view.dart';
import 'package:neuro_companion/avatar/renderers/neura_mouth_layer.dart';
import 'package:neuro_companion/avatar/rig/neura_rig.dart';
import 'package:neuro_companion/core/neura_events_extra.dart';

const _standingKey = Key('standing');

class _MissingBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      throw StateError('Synthetic missing atlas');
}

late AvatarController _controller;
late NeuraMotionEngine _engine;

Widget _host({
  bool enabled = true,
  bool reduceMotion = false,
  bool tickers = true,
  Color? room,
  AssetBundle? bundle,
}) {
  final view = NeuraLiveView(
    controller: _controller,
    engine: _engine,
    enabled: enabled,
    standing: const SizedBox(key: _standingKey),
  );
  return MaterialApp(
    home: DefaultAssetBundle(
      bundle: bundle ?? rootBundle,
      child: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: TickerMode(
          enabled: tickers,
          child: Center(
            child: SizedBox.square(
              dimension: 300,
              child: room == null
                  ? view
                  : NeuraRoomLight(color: room, child: view),
            ),
          ),
        ),
      ),
    ),
  );
}

Finder get _alive => find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is NeuraRigPainter,
    );

NeuraRig _rig(WidgetTester tester) =>
    (tester.widget<CustomPaint>(_alive).painter! as NeuraRigPainter).rig;

Future<void> _decode(WidgetTester tester) async {
  await tester.runAsync(
    () => precacheImage(
      const ExactAssetImage(kNeuraRigAsset),
      tester.element(find.byType(NeuraLiveView)),
    ),
  );
  await tester.pump();
  await tester.pump();
}

Future<void> _run(WidgetTester tester, int frames) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    _controller = AvatarController();
    _engine = NeuraMotionEngine();
  });
  tearDown(() => _controller.dispose());

  testWidgets('she follows the shared body phase', (tester) async {
    await tester.pumpWidget(_host());
    await _decode(tester);
    expect(_alive, findsOneWidget);
    expect(find.byKey(_standingKey), findsNothing);
    await _run(tester, 60);
    expect(_rig(tester).walkAmount, greaterThan(0.9));

    for (final (phase, activity) in [
      (NeuraBodyPhase.listening, NeuraRigActivity.listening),
      (NeuraBodyPhase.thinking, NeuraRigActivity.thinking),
      (NeuraBodyPhase.speaking, NeuraRigActivity.speaking),
      (NeuraBodyPhase.error, NeuraRigActivity.concerned),
    ]) {
      _engine.setPhase(phase);
      await _run(tester, 60);
      expect(_rig(tester).activity, activity);
      expect(_rig(tester).walkAmount, lessThan(0.1));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('her mouth moves only while she is talking', (tester) async {
    await tester.pumpWidget(_host());
    await _decode(tester);
    _controller
      ..setVisemeIndex(NeuraViseme.AI.index)
      ..setMouthOpen(0.7);
    await _run(tester, 2);
    expect(_rig(tester).mouth, NeuraRigMouth.rest);
    _controller.setTalking(true);
    await _run(tester, 2);
    expect(_rig(tester).mouth, NeuraRigMouth.wide);
    _controller.setTalking(false);
    await _run(tester, 2);
    expect(_rig(tester).mouth, NeuraRigMouth.rest);
  });

  test('every viseme has a painted mouth', () {
    NeuraRigMouth shape(NeuraViseme viseme, double open) => neuraRigMouthFor(
          NeuraMouthPose.fromInputs(viseme.index.toDouble(), open),
        );
    expect(shape(NeuraViseme.rest, 1), NeuraRigMouth.rest);
    expect(shape(NeuraViseme.MBP, 0.1), NeuraRigMouth.pressed);
    expect(shape(NeuraViseme.O, 0.5), NeuraRigMouth.round);
    expect(shape(NeuraViseme.FV, 0.2), NeuraRigMouth.teeth);
    expect(shape(NeuraViseme.E, 0.2), NeuraRigMouth.small);
    expect(shape(NeuraViseme.AI, 0.4), NeuraRigMouth.open);
    expect(shape(NeuraViseme.AI, double.nan), NeuraRigMouth.rest);
  });

  testWidgets('a wave and a blink each play once', (tester) async {
    await tester.pumpWidget(_host());
    await _decode(tester);
    await _run(tester, 60);
    _controller.pulseBlink();
    await _run(tester, 6);
    expect(_rig(tester).eyes, NeuraRigEyes.closed);
    expect(_engine.gesture(NeuraGesture.wave), isTrue);
    await _run(tester, 60);
    expect(_rig(tester).walkAmount, lessThan(0.1));
    await _run(tester, 200);
    expect(_rig(tester).walkAmount, greaterThan(0.9));
  });

  testWidgets('the room tints her light', (tester) async {
    await tester.pumpWidget(_host(room: const Color(0xFF0E3B43)));
    await _decode(tester);
    expect(_rig(tester).lightRed, lessThan(_rig(tester).lightBlue));
    expect(_rig(tester).lightRed, greaterThan(0.8));
  });

  testWidgets('she stands whenever motion is off and comes back after',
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
      expect(_alive, findsOneWidget);
    }

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byKey(_standingKey), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await _decode(tester);
    expect(_alive, findsOneWidget);
  });

  testWidgets('missing artwork leaves her standing', (tester) async {
    await tester.pumpWidget(_host(bundle: _MissingBundle()));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(_standingKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
