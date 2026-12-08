import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:flutter/material.dart';

/// Renders a 16x16 pixel art sprite using nearest-neighbor filtering
/// ([FilterQuality.none]) so edges remain crisp at any scale.
class RetroPixelSprite extends StatelessWidget {
  final String assetPath;
  final double size;
  final double opacity;
  final Color? tintColor;
  final String? semanticLabel;

  const RetroPixelSprite({
    super.key,
    required this.assetPath,
    this.size = 24.0,
    this.opacity = 1.0,
    this.tintColor,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    Widget img = Image.asset(
      assetPath,
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.none,
      isAntiAlias: false,
      color: tintColor,
      colorBlendMode: tintColor != null ? BlendMode.srcIn : null,
      semanticLabel: semanticLabel,
      errorBuilder: (context, error, stackTrace) {
        return SizedBox(
          width: size,
          height: size,
          child: Icon(
            Icons.videogame_asset_outlined,
            size: size * 0.85,
            color: tintColor ?? Theme.of(context).colorScheme.primary,
          ),
        );
      },
    );

    if (opacity < 1.0) {
      img = Opacity(opacity: opacity.clamp(0.0, 1.0), child: img);
    }

    return SizedBox(
      width: size,
      height: size,
      child: Center(child: img),
    );
  }
}

/// Renders a [RetroPixelSprite] when the Retro Pixel theme is active,
/// falling back to a standard Material [Icon] otherwise.
class RetroAdaptiveIcon extends StatelessWidget {
  final IconData icon;
  final String pixelAsset;
  final double size;
  final Color? color;
  final double pixelOpacity;
  final double? pixelSize;

  const RetroAdaptiveIcon({
    super.key,
    required this.icon,
    required this.pixelAsset,
    this.size = 24.0,
    this.color,
    this.pixelOpacity = 1.0,
    this.pixelSize,
  });

  @override
  Widget build(BuildContext context) {
    if (RetroPixelThemeExtension.isActive(context)) {
      return RetroPixelSprite(
        assetPath: pixelAsset,
        size: pixelSize ?? size,
        opacity: pixelOpacity,
      );
    }
    return Icon(icon, size: size, color: color);
  }
}

/// Retro 8-bit framed badge displaying a crisp pixel sprite.
class RetroPixelIconFrame extends StatelessWidget {
  final String assetPath;
  final double spriteSize;
  final double padding;
  final bool selected;
  final Color? backgroundColor;
  final Color? borderColor;

  const RetroPixelIconFrame({
    super.key,
    required this.assetPath,
    this.spriteSize = 22.0,
    this.padding = 6.0,
    this.selected = false,
    this.backgroundColor,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ext = RetroPixelThemeExtension.maybeOf(context) ??
        RetroPixelThemeExtension.retro;

    return Container(
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        color: backgroundColor ??
            (selected
                ? theme.colorScheme.primaryContainer
                : theme.colorScheme.surfaceContainer),
        borderRadius: BorderRadius.circular(ext.pixelRadius),
        border: Border.all(
          color: borderColor ??
              (selected ? ext.highlightBorderColor : ext.borderColor),
          width: ext.borderWidth,
        ),
        boxShadow: [
          BoxShadow(
            color: ext.shadowColor,
            blurRadius: 0,
            offset: const Offset(2, 2),
          ),
        ],
      ),
      child: RetroPixelSprite(
        assetPath: assetPath,
        size: spriteSize,
      ),
    );
  }
}
