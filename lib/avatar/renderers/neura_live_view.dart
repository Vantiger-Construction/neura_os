import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/neura_events_extra.dart';
import '../avatar_controller.dart';
import '../avatar_rive_inputs.dart';
import '../motion/neura_motion.dart';
import '../motion/neura_motion_engine.dart';
import '../rig/neura_rig.dart';
import 'neura_mouth_layer.dart';

const kNeuraRigAsset = 'assets/images/neura_rig.webp';

/// The light of the room Neura is standing in.
class NeuraRoomLight extends InheritedWidget {
  const NeuraRoomLight({super.key, required this.color, required super.child});

  final Color color;

  /// A gentle tint with the hue of the room. White when there is no room.
  static Color of(BuildContext context) {
    final room =
        context.dependOnInheritedWidgetOfExactType<NeuraRoomLight>()?.color;
    if (room == null) return Colors.white;
    final peak = math.max(room.r, math.max(room.g, room.b));
    if (peak <= 0) return Colors.white;
    final hue = Color.from(
      alpha: 1,
      red: room.r / peak,
      green: room.g / peak,
      blue: room.b / peak,
    );
    return Color.lerp(Colors.white, hue, 0.16)!;
  }

  @override
  bool updateShouldNotify(NeuraRoomLight oldWidget) => color != oldWidget.color;
}

/// Neura's full body, alive: she walks when idle, listens with a hand on her
/// heart, thinks with a hand to her chin, talks with her hands, blinks, looks
/// around and moves her mouth with the speech engine's visemes.
///
/// She stands still, as [standing], whenever motion is off: [enabled] false
/// (Safe Mode, Still), reduced motion, a hidden route, the app in the
/// background, or artwork that is missing or still loading.
///
/// Presentation only. No microphone, model, network or message content is used.
class NeuraLiveView extends StatefulWidget {
  const NeuraLiveView({
    super.key,
    required this.controller,
    required this.standing,
    this.enabled = true,
    this.engine,
  });

  final AvatarController controller;
  final Widget standing;
  final bool enabled;

  /// Supplies what she is doing. Defaults to the app-wide body engine.
  final NeuraMotionEngine? engine;

  @override
  State<NeuraLiveView> createState() => _NeuraLiveViewState();
}

class _NeuraLiveViewState extends State<NeuraLiveView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker;
  late final ImageStreamListener _listener =
      ImageStreamListener(_onImage, onError: _onError);
  final NeuraRig _rig = NeuraRig();
  final ValueNotifier<int> _tick = ValueNotifier(0);
  ImageStream? _stream;
  ImageInfo? _atlas;
  ui.ImageShader? _shader;
  Duration _last = Duration.zero;
  int _waves = 0;
  int _blinks = 0;
  bool _foreground = true;

  NeuraMotionEngine get _engine => widget.engine ?? NeuraMotion.instance.engine;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _ticker = createTicker(_onTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final light = NeuraRoomLight.of(context);
    _rig
      ..lightRed = light.r
      ..lightGreen = light.g
      ..lightBlue = light.b;
    _sync();
  }

  @override
  void didUpdateWidget(NeuraLiveView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    setState(() {
      _foreground = state == AppLifecycleState.resumed;
      _sync();
    });
  }

  void _sync() {
    final live = widget.enabled &&
        _foreground &&
        TickerMode.valuesOf(context).enabled &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (!live) {
      _ticker.stop();
      _release();
      return;
    }
    if (_stream != null) return;
    _stream = const ExactAssetImage(kNeuraRigAsset)
        .resolve(createLocalImageConfiguration(context))
      ..addListener(_listener);
  }

  void _onImage(ImageInfo info, bool synchronous) {
    if (!mounted ||
        info.image.width != kNeuraRigAtlasWidth ||
        info.image.height != kNeuraRigAtlasHeight) {
      info.dispose();
      return;
    }
    void apply() {
      _shader?.dispose();
      _atlas?.dispose();
      _atlas = info;
      _shader = ui.ImageShader(
        info.image,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.identity().storage,
        filterQuality: FilterQuality.medium,
      );
      // Start from standing, so she eases out of the still picture and never
      // replays a wave or blink from before she was on screen.
      _rig.reset();
      _waves = _engine.waves;
      _blinks = widget.controller.signals.blinkSeq;
      _last = Duration.zero;
      if (!_ticker.isActive) _ticker.start();
    }

    // A cached atlas can arrive while this widget is already building.
    if (synchronous) {
      apply();
    } else {
      setState(apply);
    }
  }

  // Missing artwork leaves her standing.
  void _onError(Object error, StackTrace? stack) {}

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    final engine = _engine;
    final signals = widget.controller.signals;
    _rig
      ..activity = switch (engine.phase) {
        NeuraBodyPhase.idle => NeuraRigActivity.walking,
        NeuraBodyPhase.listening => NeuraRigActivity.listening,
        NeuraBodyPhase.thinking => NeuraRigActivity.thinking,
        NeuraBodyPhase.speaking => NeuraRigActivity.speaking,
        NeuraBodyPhase.error => NeuraRigActivity.concerned,
      }
      ..mouth = signals.isTalking
          ? neuraRigMouthFor(
              NeuraMouthPose.fromInputs(
                widget.controller.numberInput(AvatarRiveInputs.viseme),
                widget.controller.numberInput(AvatarRiveInputs.mouthOpen),
              ),
            )
          : NeuraRigMouth.rest;
    if (engine.waves != _waves) {
      _waves = engine.waves;
      _rig.wave();
    }
    if (signals.blinkSeq != _blinks) {
      _blinks = signals.blinkSeq;
      _rig.blink();
    }
    _rig.update(dt);
    _tick.value++;
  }

  void _release() {
    _stream?.removeListener(_listener);
    _stream = null;
    _shader?.dispose();
    _shader = null;
    _atlas?.dispose();
    _atlas = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _release();
    _tick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    if (shader == null) return widget.standing;
    return RepaintBoundary(
      child: CustomPaint(
        painter: NeuraRigPainter(_rig, shader, _tick),
        size: Size.infinite,
      ),
    );
  }
}

/// The painted mouth for a speech pose.
@visibleForTesting
NeuraRigMouth neuraRigMouthFor(NeuraMouthPose pose) {
  if (pose.viseme == NeuraViseme.MBP) return NeuraRigMouth.pressed;
  if (pose.open <= 0.04) return NeuraRigMouth.rest;
  return switch (pose.viseme) {
    NeuraViseme.O ||
    NeuraViseme.U ||
    NeuraViseme.WQ ||
    NeuraViseme.R ||
    NeuraViseme.CHJSH =>
      NeuraRigMouth.round,
    NeuraViseme.FV || NeuraViseme.SZN || NeuraViseme.TH => NeuraRigMouth.teeth,
    _ => pose.open < 0.28
        ? NeuraRigMouth.small
        : pose.open < 0.52
            ? NeuraRigMouth.open
            : NeuraRigMouth.wide,
  };
}

class NeuraRigPainter extends CustomPainter {
  NeuraRigPainter(this.rig, this.shader, Listenable tick)
      : super(repaint: tick);

  final NeuraRig rig;
  final ui.ImageShader shader;

  static const _violet = Color(0xFFA06BFF);
  static const _cyan = Color(0xFF5CE1FF);
  static const _rose = Color(0xFFFF9BE8);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // The same fit as her still picture, so she never jumps or resizes.
    const art = Size(kNeuraRigArtWidth, kNeuraRigArtHeight);
    final fitted = applyBoxFit(BoxFit.contain, art, size);
    final box =
        Alignment.center.inscribe(fitted.destination, Offset.zero & size);
    canvas
      ..save()
      ..translate(box.left, box.top)
      ..scale(box.width / art.width);
    _paintNebula(canvas);
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.fromList(rig.positions),
      textureCoordinates: Float32List.fromList(rig.textureCoordinates),
      colors: Int32List.fromList(rig.colors),
      indices: Uint16List.fromList(rig.indices),
    );
    canvas.drawVertices(
      vertices,
      BlendMode.modulate,
      Paint()..shader = shader,
    );
    vertices.dispose();
    _paintHeart(canvas);
    _paintMotes(canvas);
    canvas.restore();
  }

  void _glow(
    Canvas canvas,
    Offset at,
    double radius,
    Color color,
    double alpha,
  ) {
    canvas.drawCircle(
      at,
      radius,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(at, radius, [
          color.withValues(alpha: alpha.clamp(0.0, 1.0)),
          color.withValues(alpha: 0),
        ]),
    );
  }

  /// Slow clouds of light drifting behind her cape.
  void _paintNebula(Canvas canvas) {
    final t = rig.clock;
    const colors = [_violet, _cyan, _rose];
    for (var i = 0; i < 3; i++) {
      final turn = t * (0.22 + i * 0.05) + i * 2.1;
      _glow(
        canvas,
        Offset(549 + 150 * math.sin(turn), 800 + i * 150 + 60 * math.cos(turn)),
        330,
        colors[i],
        0.13 + 0.04 * math.sin(t * 0.7 + i),
      );
    }
  }

  /// Her heart beats, and brightens while she speaks.
  void _paintHeart(Canvas canvas) {
    final speaking = rig.activity == NeuraRigActivity.speaking;
    final beat = (rig.clock * (speaking ? 1.35 : 1.05)) % 1;
    double thump(double at) => math.exp(-math.pow((beat - at) / 0.07, 2));
    final pulse = thump(0.12) + 0.6 * thump(0.34);
    final strength = (speaking ? 0.42 : 0.28) + 0.30 * pulse;
    final at = Offset(rig.heartX, rig.heartY);
    _glow(canvas, at, 70 + 14 * pulse, _violet, strength * 0.6);
    _glow(canvas, at, 30 + 5 * pulse, _rose, strength * 0.35);
  }

  /// Points of light rising along her silhouette.
  void _paintMotes(Canvas canvas) {
    const count = 14;
    const colors = [_cyan, _violet, _rose, Colors.white];
    for (var i = 0; i < count; i++) {
      final seed = i * 0.618034 % 1;
      final life = (rig.clock * (0.07 + 0.05 * seed) + seed * 7.3) % 1;
      final side = i.isEven ? -1.0 : 1.0;
      final spread = 120 + 130 * (1 - life) * (0.5 + seed);
      _glow(
        canvas,
        Offset(
          549 + side * spread + 16 * math.sin(rig.clock * 0.8 + i),
          1260 - 900 * life,
        ),
        9 + 7 * seed,
        colors[i % colors.length],
        0.75 * math.sin(math.pi * life),
      );
    }
  }

  @override
  bool shouldRepaint(NeuraRigPainter oldDelegate) =>
      oldDelegate.rig != rig || oldDelegate.shader != shader;
}
