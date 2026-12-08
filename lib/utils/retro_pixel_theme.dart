import 'package:flutter/material.dart';

/// Curated 16x16 CC0 pixel art sprites sourced from
/// https://huggingface.co/datasets/Angais/pixel-art-atlas-1.4m
class RetroPixelAssets {
  RetroPixelAssets._();

  static const String _base = 'assets/images/pixel_retro';

  static const String movies = '$_base/movies.png';
  static const String tv = '$_base/tv.png';
  static const String search = '$_base/search.png';
  static const String bookshelf = '$_base/bookshelf.png';
  static const String account = '$_base/account.png';
  static const String arcade = '$_base/arcade.png';
  static const String star = '$_base/star.png';
  static const String heart = '$_base/heart.png';
  static const String gear = '$_base/gear.png';
  static const String hourglass = '$_base/hourglass.png';
  static const String floppy = '$_base/floppy.png';
  static const String popcorn = '$_base/popcorn.png';
  static const String book = '$_base/book.png';
  static const String vhs = '$_base/vhs.png';
  static const String palette = '$_base/palette.png';
  static const String trophy = '$_base/trophy.png';
}

/// ThemeExtension marking and styling the Retro Pixel theme.
@immutable
class RetroPixelThemeExtension
    extends ThemeExtension<RetroPixelThemeExtension> {
  final bool isRetroPixel;
  final Color borderColor;
  final Color highlightBorderColor;
  final Color shadowColor;
  final Color accentCyan;
  final Color accentPink;
  final double pixelRadius;
  final double borderWidth;

  const RetroPixelThemeExtension({
    required this.isRetroPixel,
    required this.borderColor,
    required this.highlightBorderColor,
    required this.shadowColor,
    required this.accentCyan,
    required this.accentPink,
    this.pixelRadius = 2.0,
    this.borderWidth = 2.0,
  });

  static const RetroPixelThemeExtension retro = RetroPixelThemeExtension(
    isRetroPixel: true,
    borderColor: Color(0xFF6B5FA6),
    highlightBorderColor: Color(0xFFFFC83D),
    shadowColor: Color(0xFF06050B),
    accentCyan: Color(0xFF3CF2E6),
    accentPink: Color(0xFFFF5C8A),
    pixelRadius: 2.0,
    borderWidth: 2.0,
  );

  static RetroPixelThemeExtension? maybeOf(BuildContext context) {
    return Theme.of(context).extension<RetroPixelThemeExtension>();
  }

  static bool isActive(BuildContext context) {
    return maybeOf(context)?.isRetroPixel ?? false;
  }

  static double radiusOr(BuildContext context, double fallback) {
    final ext = maybeOf(context);
    if (ext != null && ext.isRetroPixel) {
      return ext.pixelRadius;
    }
    return fallback;
  }

  static BoxDecoration panelDecoration(
    BuildContext context, {
    Color? color,
    Color? borderColor,
    bool selected = false,
    double? borderWidth,
    bool includeShadow = true,
  }) {
    final theme = Theme.of(context);
    final ext = maybeOf(context) ?? retro;
    final resolvedBorder = borderColor ??
        (selected ? ext.highlightBorderColor : ext.borderColor);
    final resolvedWidth = borderWidth ?? ext.borderWidth;

    return BoxDecoration(
      color: color ??
          (selected
              ? theme.colorScheme.primaryContainer.withValues(alpha: 0.6)
              : theme.colorScheme.surfaceContainerHigh),
      borderRadius: BorderRadius.circular(ext.pixelRadius),
      border: Border.all(
        color: resolvedBorder,
        width: resolvedWidth,
      ),
      boxShadow: includeShadow
          ? [
              BoxShadow(
                color: ext.shadowColor,
                blurRadius: 0,
                offset: const Offset(3, 3),
              ),
            ]
          : null,
    );
  }

  @override
  RetroPixelThemeExtension copyWith({
    bool? isRetroPixel,
    Color? borderColor,
    Color? highlightBorderColor,
    Color? shadowColor,
    Color? accentCyan,
    Color? accentPink,
    double? pixelRadius,
    double? borderWidth,
  }) {
    return RetroPixelThemeExtension(
      isRetroPixel: isRetroPixel ?? this.isRetroPixel,
      borderColor: borderColor ?? this.borderColor,
      highlightBorderColor: highlightBorderColor ?? this.highlightBorderColor,
      shadowColor: shadowColor ?? this.shadowColor,
      accentCyan: accentCyan ?? this.accentCyan,
      accentPink: accentPink ?? this.accentPink,
      pixelRadius: pixelRadius ?? this.pixelRadius,
      borderWidth: borderWidth ?? this.borderWidth,
    );
  }

  @override
  RetroPixelThemeExtension lerp(
    covariant ThemeExtension<RetroPixelThemeExtension>? other,
    double t,
  ) {
    if (other is! RetroPixelThemeExtension) return this;
    return RetroPixelThemeExtension(
      isRetroPixel: t < 0.5 ? isRetroPixel : other.isRetroPixel,
      borderColor: Color.lerp(borderColor, other.borderColor, t) ?? borderColor,
      highlightBorderColor:
          Color.lerp(highlightBorderColor, other.highlightBorderColor, t) ??
              highlightBorderColor,
      shadowColor: Color.lerp(shadowColor, other.shadowColor, t) ?? shadowColor,
      accentCyan: Color.lerp(accentCyan, other.accentCyan, t) ?? accentCyan,
      accentPink: Color.lerp(accentPink, other.accentPink, t) ?? accentPink,
      pixelRadius: t < 0.5 ? pixelRadius : other.pixelRadius,
      borderWidth: t < 0.5 ? borderWidth : other.borderWidth,
    );
  }
}
