import '../companion_tools/companion_performance.dart';
import 'package:flutter/material.dart';

import 'asset_guard.dart';
import 'avatar_asset.dart';
import 'avatar_controller.dart';
import 'avatar_types.dart';
import 'motion/neura_animated_body.dart';
import 'motion/neura_motion.dart';
import 'renderers/flutter_mouth_avatar_view.dart';
import 'renderers/lottie_avatar_view.dart';
import 'renderers/nebula_avatar_view.dart';
import 'renderers/neura_live_view.dart';
import 'renderers/realistic_nebula_view.dart';
import 'renderers/rive_avatar_view.dart';
import 'renderers/sprite_avatar_view.dart';

/// Neura's full-body artwork. Used whenever no animated asset (Rive/Lottie)
/// is installed, so she always renders as herself — never a generic icon.
/// This is her standing pose; [NeuraLiveView] moves her while motion is on.
const String kNeuraBodyArt = 'assets/images/neura_fullbody.png';

class AvatarView extends StatefulWidget {
  final AvatarSpec spec;
  final AvatarController controller;
  final double size;
  final BoxFit fit;

  /// Layer Neura's live procedural body motion over whatever renders.
  final bool animateBody;

  /// Soft mood-tinted aura under her feet.
  final bool showAura;

  const AvatarView({
    super.key,
    required this.spec,
    required this.controller,
    this.size = 128,
    this.fit = BoxFit.contain,
    this.animateBody = true,
    this.showAura = true,
  });

  @override
  State<AvatarView> createState() => _AvatarViewState();
}

class _AvatarViewState extends State<AvatarView> {
  late Future<_Resolved> _resolved;

  AvatarSpec get spec => widget.spec;
  AvatarController get controller => widget.controller;
  double get size => widget.size;
  BoxFit get fit => widget.fit;

  @override
  void initState() {
    super.initState();
    _resolved = _resolve();
  }

  @override
  void didUpdateWidget(AvatarView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.spec;
    if (previous.format != spec.format ||
        previous.assetPath != spec.assetPath ||
        previous.fallbackAssetPath != spec.fallbackAssetPath ||
        previous.lottie?.variants['idle'] != spec.lottie?.variants['idle']) {
      _resolved = _resolve();
    }
  }

  Widget _placeholder(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
      ),
      child: Icon(Icons.android, size: size * 0.45),
    );
  }

  AvatarFormat _inferFormatFromPath(String path, AvatarFormat fallback) {
    final p = path.toLowerCase();
    if (p.endsWith('.riv')) return AvatarFormat.rive;
    if (p.endsWith('.json')) return AvatarFormat.lottie;
    if (p.endsWith('.png') ||
        p.endsWith('.jpg') ||
        p.endsWith('.jpeg') ||
        p.endsWith('.webp')) {
      return AvatarFormat.image;
    }
    return fallback;
  }

  Future<_Resolved> _resolve() async {
    // Capture the spec for this attempt. A later selection has its own future;
    // an old in-flight asset probe must not resolve using the new widget's spec.
    final spec = widget.spec;
    if (spec.format == AvatarFormat.flutterFace) {
      return const _Resolved(AvatarFormat.flutterFace, '');
    }
    if (spec.format == AvatarFormat.nebula) {
      return const _Resolved(AvatarFormat.nebula, '');
    }
    if (spec.format == AvatarFormat.realisticNebula) {
      return const _Resolved(AvatarFormat.realisticNebula, '');
    }
    // Primary
    if (await AssetGuard.exists(spec.assetPath)) {
      return _Resolved(spec.format, spec.assetPath);
    }

    // Spec-level fallback
    final fb = spec.fallbackAssetPath;
    if (fb != null && await AssetGuard.exists(fb)) {
      return _Resolved(_inferFormatFromPath(fb, spec.format), fb);
    }

    // If the primary format is Rive but we have Lottie variants, prefer those.
    final variants = spec.lottie?.variants ?? const <String, String>{};
    final idle = variants['idle'];
    if (idle != null && await AssetGuard.exists(idle)) {
      return _Resolved(AvatarFormat.lottie, idle);
    }

    // No animated asset installed: use her full-body art, animated
    // procedurally by NeuraAnimatedBody.
    if (await AssetGuard.exists(kNeuraBodyArt)) {
      return const _Resolved(AvatarFormat.image, kNeuraBodyArt);
    }

    return const _Resolved(null, null);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: CompanionPerformance.instance,
      builder: (_, __) => TickerMode(
          enabled: !CompanionPerformance.instance.reduceEffects,
          child: _buildAvatar(context)));

  Widget _buildAvatar(BuildContext context) {
    final fallback = _placeholder(context);

    return FutureBuilder<_Resolved>(
      future: _resolved,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return SizedBox(
            width: size,
            height: size,
            child: const Center(
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }

        final resolved = snap.data;
        if (resolved == null) return fallback;
        final format = resolved.format;
        final path = resolved.path;
        if (format == null || path == null) return fallback;

        return _withBody(_render(context, format, path, fallback));
      },
    );
  }

  Widget _withBody(Widget rendered) {
    if (!widget.animateBody) return rendered;
    return SizedBox(
      width: size,
      height: size,
      child: NeuraAnimatedBody(
        showAura: widget.showAura,
        child: rendered,
      ),
    );
  }

  Widget _render(
    BuildContext context,
    AvatarFormat format,
    String path,
    Widget fallback,
  ) {
    switch (format) {
      case AvatarFormat.flutterFace:
        return ValueListenableBuilder<bool>(
          valueListenable: NeuraMotion.instance.live,
          builder: (_, live, __) => FlutterMouthAvatarView(
            controller: controller,
            size: size,
            enabled: live,
          ),
        );
      case AvatarFormat.nebula:
        return ValueListenableBuilder<bool>(
          valueListenable: NeuraMotion.instance.live,
          builder: (_, live, __) => NebulaAvatarView(
            controller: controller,
            size: size,
            enabled: live,
          ),
        );
      case AvatarFormat.realisticNebula:
        return ValueListenableBuilder<bool>(
          valueListenable: NeuraMotion.instance.live,
          builder: (_, live, __) => RealisticNebulaView(
            controller: controller,
            size: size,
            enabled: live,
          ),
        );
      case AvatarFormat.rive:
        final adjusted = (path == spec.assetPath)
            ? spec
            : AvatarSpec(
                id: spec.id,
                name: spec.name,
                format: AvatarFormat.rive,
                assetPath: path,
                fallbackAssetPath: spec.fallbackAssetPath,
                rive: spec.rive,
                lottie: spec.lottie,
                sprite: spec.sprite,
              );
        return RiveAvatarView(
          spec: adjusted,
          controller: controller,
          size: size,
          fit: fit,
          fallback: fallback,
        );
      case AvatarFormat.lottie:
        // Render using spec.lottie variants, but ensure spec.assetPath points to the resolved path.
        final adjusted = AvatarSpec(
          id: spec.id,
          name: spec.name,
          format: AvatarFormat.lottie,
          assetPath: path,
          fallbackAssetPath: spec.fallbackAssetPath,
          lottie: spec.lottie,
        );
        return AnimatedBuilder(
          animation: controller,
          builder: (_, __) => LottieAvatarView(
            spec: adjusted,
            controller: controller,
            size: size,
            fit: fit,
            fallback: fallback,
          ),
        );
      case AvatarFormat.sprite:
        return SpriteAvatarView(
          spec: spec,
          size: size,
          fit: fit,
          fallback: fallback,
        );
      case AvatarFormat.image:
        final still = Image.asset(
          path,
          fit: fit,
          // Height-only decode keeps the art's aspect ratio (setting both
          // cache dimensions squashed tall art into a square).
          cacheHeight: (size * MediaQuery.devicePixelRatioOf(context)).round(),
          errorBuilder: (_, __, ___) => fallback,
        );
        return SizedBox(
          width: size,
          height: size,
          // Her rig is cut from this art and drawn at its contained size.
          child: path == kNeuraBodyArt &&
                  fit == BoxFit.contain &&
                  widget.animateBody
              ? ValueListenableBuilder<bool>(
                  valueListenable: NeuraMotion.instance.live,
                  builder: (_, live, __) => NeuraLiveView(
                    controller: controller,
                    enabled: live,
                    standing: still,
                  ),
                )
              : still,
        );
    }
  }
}

class _Resolved {
  final AvatarFormat? format;
  final String? path;
  const _Resolved(this.format, this.path);
}
