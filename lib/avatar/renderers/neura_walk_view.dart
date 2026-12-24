import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

const kNeuraWalkAsset = 'assets/images/neura_walk_cycle.webp';
const kNeuraWalkFrames = 24;
const kNeuraWalkColumns = 8;
const kNeuraWalkFrameSize = Size(264, 576);
const kNeuraWalkAtlasSize = Size(2112, 1728);
const kNeuraWalkCycle = Duration(milliseconds: 1200);

/// Where a walk frame sits inside her full-body artwork, so that she keeps the
/// same size and place on screen when she starts or stops walking.
const kNeuraWalkArtSize = Size(1100, 1500);
const kNeuraWalkArtCrop = Rect.fromLTWH(286, 172, 528, 1152);

/// Neura walking on the spot, drawn from one local, bounded atlas.
///
/// She stands still, as [standing], whenever motion is off: [enabled] false
/// (Safe Mode, Still), reduced motion, a hidden route, the app in the
/// background, or an atlas that is missing or still loading.
class NeuraWalkView extends StatefulWidget {
  const NeuraWalkView({
    super.key,
    required this.standing,
    this.enabled = true,
  });

  final Widget standing;
  final bool enabled;

  @override
  State<NeuraWalkView> createState() => _NeuraWalkViewState();
}

class _NeuraWalkViewState extends State<NeuraWalkView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker;
  late final ImageStreamListener _listener =
      ImageStreamListener(_onImage, onError: _onError);
  final ValueNotifier<int> _frame = ValueNotifier(0);
  ImageStream? _stream;
  ImageInfo? _atlas;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _ticker = createTicker((elapsed) {
      _frame.value = neuraWalkFrameAt(elapsed);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(NeuraWalkView oldWidget) {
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
    final walk = widget.enabled &&
        _foreground &&
        TickerMode.valuesOf(context).enabled &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (!walk) {
      _ticker.stop();
      _release();
      return;
    }
    if (_stream != null) return;
    _stream = const ExactAssetImage(kNeuraWalkAsset)
        .resolve(createLocalImageConfiguration(context))
      ..addListener(_listener);
  }

  void _onImage(ImageInfo info, bool synchronous) {
    if (!mounted ||
        info.image.width != kNeuraWalkAtlasSize.width ||
        info.image.height != kNeuraWalkAtlasSize.height) {
      info.dispose();
      return;
    }
    void apply() {
      _atlas?.dispose();
      _atlas = info;
      _frame.value = 0;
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

  void _release() {
    _stream?.removeListener(_listener);
    _stream = null;
    _atlas?.dispose();
    _atlas = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _release();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final atlas = _atlas?.image;
    if (atlas == null) return widget.standing;
    return RepaintBoundary(
      child: CustomPaint(
        painter: NeuraWalkPainter(atlas, _frame),
        size: Size.infinite,
      ),
    );
  }
}

@visibleForTesting
int neuraWalkFrameAt(Duration elapsed) =>
    (elapsed.inMicroseconds % kNeuraWalkCycle.inMicroseconds) *
    kNeuraWalkFrames ~/
    kNeuraWalkCycle.inMicroseconds;

class NeuraWalkPainter extends CustomPainter {
  NeuraWalkPainter(this.atlas, this.frame) : super(repaint: frame);

  final ui.Image atlas;
  final ValueListenable<int> frame;

  Rect get sourceRect => Rect.fromLTWH(
        (frame.value % kNeuraWalkColumns) * kNeuraWalkFrameSize.width,
        (frame.value ~/ kNeuraWalkColumns) * kNeuraWalkFrameSize.height,
        kNeuraWalkFrameSize.width,
        kNeuraWalkFrameSize.height,
      );

  /// The frame's place within the full-body art, fitted like the still image.
  static Rect destinationFor(Size size) {
    final fitted = applyBoxFit(BoxFit.contain, kNeuraWalkArtSize, size);
    final art =
        Alignment.center.inscribe(fitted.destination, Offset.zero & size);
    final scale = art.width / kNeuraWalkArtSize.width;
    return Rect.fromLTWH(
      art.left + kNeuraWalkArtCrop.left * scale,
      art.top + kNeuraWalkArtCrop.top * scale,
      kNeuraWalkArtCrop.width * scale,
      kNeuraWalkArtCrop.height * scale,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.drawImageRect(
      atlas,
      sourceRect,
      destinationFor(size),
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(NeuraWalkPainter oldDelegate) =>
      oldDelegate.atlas != atlas || oldDelegate.frame != frame;
}
