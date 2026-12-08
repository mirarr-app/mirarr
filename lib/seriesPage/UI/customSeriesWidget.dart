import 'package:Mirarr/functions/get_base_url.dart';
import 'package:Mirarr/functions/regionprovider_class.dart';
import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:Mirarr/widgets/retro_pixel_widgets.dart';
import 'package:flutter/material.dart';
import 'package:Mirarr/seriesPage/models/serie.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:provider/provider.dart';

class CustomSeriesWidget extends StatelessWidget {
  final Serie serie;

  const CustomSeriesWidget({super.key, required this.serie});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final region = Provider.of<RegionProvider>(context, listen: false).currentRegion;
    final retroExt = RetroPixelThemeExtension.maybeOf(context);
    final bool isRetro = retroExt?.isRetroPixel ?? false;
    final double cardRadius = isRetro ? retroExt!.pixelRadius : 28.0;

    return Container(
      height: 500,
      width: 250,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(cardRadius),
        color: colorScheme.surfaceContainerHigh,
        border: isRetro
            ? Border.all(
                color: retroExt!.borderColor,
                width: retroExt.borderWidth,
              )
            : null,
        boxShadow: [
          BoxShadow(
            color: isRetro
                ? retroExt!.shadowColor
                : Colors.black.withValues(alpha: 0.2),
            blurRadius: isRetro ? 0 : 16,
            offset: isRetro ? const Offset(4, 4) : const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(cardRadius),
        child: Stack(
          children: [
            if (serie.posterPath.isNotEmpty)
              Positioned.fill(
                child: CachedNetworkImage(
                  imageUrl: '${getImageBaseUrl(region)}/t/p/w342${serie.posterPath}',
                  memCacheWidth: 350,
                  fit: BoxFit.cover,
                  placeholder: (context, url) => Container(color: colorScheme.surfaceContainerHigh),
                  errorWidget: (context, url, error) => Container(
                    color: colorScheme.surfaceContainerHigh,
                    child: isRetro
                        ? const Center(
                            child: RetroPixelSprite(
                              assetPath: RetroPixelAssets.tv,
                              size: 48,
                            ),
                          )
                        : Icon(Icons.tv, size: 48, color: colorScheme.onSurfaceVariant),
                  ),
                ),
              ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.9),
                      Colors.black.withValues(alpha: 0.3),
                      Colors.transparent,
                    ],
                    stops: const [0.0, 0.5, 1.0],
                  ),
                ),
              ),
            ),
            // Rating Badge Pill
            if (serie.score != null && serie.score! > 0)
              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: colorScheme.surface.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(isRetro ? 2 : 16),
                    border: Border.all(
                      color: isRetro
                          ? retroExt!.highlightBorderColor
                          : colorScheme.outlineVariant.withValues(alpha: 0.2),
                      width: isRetro ? 1.5 : 1.0,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isRetro)
                        const RetroPixelSprite(
                          assetPath: RetroPixelAssets.star,
                          size: 16,
                        )
                      else
                        const Icon(Icons.star_rounded, size: 16, color: Colors.amber),
                      const SizedBox(width: 4),
                      Text(
                        serie.score!.toStringAsFixed(1),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    serie.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
