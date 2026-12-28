import 'package:flutter/material.dart';

/// Neura's accent colour, chosen in Settings → Themes. Gold is the original.
///
/// Each accent has a bright tone for dark themes and a deeper tone for light
/// themes; the light tones keep at least 4.5:1 contrast against white text,
/// and the dark tones against near-black text.
enum NeuraAccent {
  gold('Gold', Color(0xFFFFC94D), Color(0xFF8A5A00)),
  rose('Rose', Color(0xFFFF8FB1), Color(0xFFAD2858)),
  aqua('Aqua', Color(0xFF5FE3EC), Color(0xFF00666F)),
  violet('Violet', Color(0xFFC3A6FF), Color(0xFF6A3FC0)),
  mint('Mint', Color(0xFF7FE3B0), Color(0xFF1B6B48));

  const NeuraAccent(this.label, this.onDark, this.onLight);

  final String label;

  /// Primary colour in dark themes.
  final Color onDark;

  /// Primary colour in light themes.
  final Color onLight;

  Color primaryFor(Brightness brightness) =>
      brightness == Brightness.dark ? onDark : onLight;

  /// A soft tint of the accent over [surface], for user chat bubbles and
  /// other filled accents that carry body text.
  Color containerOver(Color surface, {required bool highContrast}) {
    final dark =
        ThemeData.estimateBrightnessForColor(surface) == Brightness.dark;
    final alpha = dark ? (highContrast ? 0.34 : 0.24) : 0.16;
    return Color.alphaBlend(
      (dark ? onDark : onLight).withValues(alpha: alpha),
      surface,
    );
  }

  static NeuraAccent fromName(String? name) => NeuraAccent.values.firstWhere(
        (accent) => accent.name == name,
        orElse: () => NeuraAccent.gold,
      );
}
