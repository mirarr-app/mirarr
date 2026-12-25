import 'package:Mirarr/moviesPage/functions/f2m_parser.dart';
import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:Mirarr/widgets/m3_expressive_spinner.dart';
import 'package:Mirarr/widgets/retro_pixel_widgets.dart';
import 'package:flutter/material.dart';

/// Extracts a concise resolution label (e.g. `4K`, `1080p`, `720p`, `480p`) from [source].
String extractResolutionLabel(String source) {
  final upper = source.toUpperCase();
  if (upper.contains('2160P') || upper.contains('4K')) return '4K';
  if (upper.contains('1080P')) return '1080p';
  if (upper.contains('720P')) return '720p';
  if (upper.contains('480P')) return '480p';
  return '';
}

/// Extracts a concise video codec label (`x265` or `x264`) from [source].
String extractCodecLabel(String source) {
  final upper = source.toUpperCase();
  if (upper.contains('X265') || upper.contains('HEVC')) return 'x265';
  if (upper.contains('X264')) return 'x264';
  return '';
}

/// Compact badge shown in the AppBar subtitle for Iran-region watch pages.
class IranRegionBadge extends StatelessWidget {
  final Color accentColor;

  const IranRegionBadge({super.key, required this.accentColor});

  @override
  Widget build(BuildContext context) {
    final radius = RetroPixelThemeExtension.radiusOr(context, 8);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.28),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.public_rounded, size: 11, color: accentColor),
          const SizedBox(width: 4),
          Text(
            'Iran Region',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: accentColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// Section header with icon, title, optional count pill, and loading indicator.
class IranSectionHeader extends StatelessWidget {
  final IconData icon;
  final String pixelAsset;
  final String title;
  final Color accentColor;
  final int? count;
  final bool isLoading;

  const IranSectionHeader({
    super.key,
    required this.icon,
    required this.pixelAsset,
    required this.title,
    required this.accentColor,
    this.count,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final radius = RetroPixelThemeExtension.radiusOr(context, 10);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: RetroAdaptiveIcon(
              icon: icon,
              pixelAsset: pixelAsset,
              color: accentColor,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
                color: colorScheme.onSurface,
              ),
            ),
          ),
          if (isLoading)
            const SizedBox(
              width: 18,
              height: 18,
              child: M3ExpressiveSpinner(size: 18),
            )
          else if (count != null && count! > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(
                  RetroPixelThemeExtension.radiusOr(context, 20),
                ),
              ),
              child: Text(
                '$count',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Compact metadata pill used inside Iran download cards.
class IranMetaChip extends StatelessWidget {
  final String label;
  final Color backgroundColor;
  final Color textColor;
  final IconData? icon;

  const IranMetaChip({
    super.key,
    required this.label,
    required this.backgroundColor,
    required this.textColor,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final radius = RetroPixelThemeExtension.radiusOr(context, 8);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: textColor),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// Distinct resolution pill or fallback media badge for release cards.
class IranQualityBadge extends StatelessWidget {
  final String quality;
  final Color accentColor;
  final IconData fallbackIcon;

  const IranQualityBadge({
    super.key,
    required this.quality,
    required this.accentColor,
    this.fallbackIcon = Icons.movie_outlined,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final radius = RetroPixelThemeExtension.radiusOr(context, 10);
    final hasQuality = quality.isNotEmpty;

    return Container(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 36),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: hasQuality
            ? accentColor.withValues(alpha: 0.16)
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: hasQuality
              ? accentColor.withValues(alpha: 0.35)
              : colorScheme.outlineVariant.withValues(alpha: 0.3),
        ),
      ),
      alignment: Alignment.center,
      child: hasQuality
          ? Text(
              quality,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: accentColor,
                letterSpacing: -0.2,
              ),
            )
          : Icon(
              fallbackIcon,
              size: 18,
              color: accentColor,
            ),
    );
  }
}

/// Compact, self-sized pill button pairing a download tap target with a copy button.
///
/// Wraps naturally side-by-side instead of stretching full width across cards.
class IranDownloadLinkPill extends StatelessWidget {
  final String label;
  final Color accentColor;
  final VoidCallback onDownload;
  final VoidCallback onCopy;
  final IconData icon;

  const IranDownloadLinkPill({
    super.key,
    required this.label,
    required this.accentColor,
    required this.onDownload,
    required this.onCopy,
    this.icon = Icons.download_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final radius = RetroPixelThemeExtension.radiusOr(context, 20);

    return Material(
      color: accentColor.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(
          color: accentColor.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onDownload,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: accentColor),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 210),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Container(
            width: 1,
            height: 20,
            color: accentColor.withValues(alpha: 0.25),
          ),
          Tooltip(
            message: 'Copy Link',
            child: InkWell(
              onTap: onCopy,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Icon(
                  Icons.copy_rounded,
                  size: 15,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sleek release card for an F2M entry with resolution badge, metadata pills,
/// and compact wrapping link pills.
class IranF2MItemCard extends StatelessWidget {
  final F2MDownloadItem item;
  final Color accentColor;
  final ValueChanged<String> onLaunchUrl;
  final ValueChanged<String> onCopyUrl;
  final EdgeInsetsGeometry margin;

  const IranF2MItemCard({
    super.key,
    required this.item,
    required this.accentColor,
    required this.onLaunchUrl,
    required this.onCopyUrl,
    this.margin = const EdgeInsets.only(bottom: 10),
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final resolution = extractResolutionLabel(
      item.quality.isNotEmpty ? item.quality : item.title,
    );

    final chips = <Widget>[
      for (final tag in item.extraTags)
        _buildTagChip(context, tag),
      if (item.quality.isNotEmpty &&
          item.quality != item.title &&
          item.quality != resolution)
        IranMetaChip(
          label: item.quality,
          backgroundColor: colorScheme.secondaryContainer.withValues(alpha: 0.6),
          textColor: colorScheme.onSecondaryContainer,
        ),
      if (item.encoder.isNotEmpty)
        IranMetaChip(
          label: item.encoder,
          backgroundColor: colorScheme.tertiaryContainer.withValues(alpha: 0.6),
          textColor: colorScheme.onTertiaryContainer,
        ),
    ];

    return Container(
      margin: margin,
      decoration: RetroPixelThemeExtension.adaptiveDecoration(
        context,
        fallbackRadius: 18,
        color: colorScheme.surfaceContainerLow,
        fallbackBorderColor: colorScheme.outlineVariant.withValues(alpha: 0.3),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              IranQualityBadge(
                quality: resolution,
                accentColor: accentColor,
                fallbackIcon: Icons.cloud_download_outlined,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (item.size.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        item.size,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (chips.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: chips,
            ),
          ],
          if (item.links.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final link in item.links)
                  IranDownloadLinkPill(
                    label: link.label,
                    accentColor: accentColor,
                    onDownload: () => onLaunchUrl(link.url),
                    onCopy: () => onCopyUrl(link.url),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTagChip(BuildContext context, String tag) {
    final colorScheme = Theme.of(context).colorScheme;
    if (tag.contains('Dubbed')) {
      return IranMetaChip(
        label: tag,
        backgroundColor: Colors.amber.withValues(alpha: 0.16),
        textColor: Colors.amber.shade700,
        icon: Icons.record_voice_over_rounded,
      );
    }
    if (tag.contains('Sub')) {
      return IranMetaChip(
        label: tag,
        backgroundColor: Colors.blue.withValues(alpha: 0.15),
        textColor: Colors.blue.shade400,
        icon: Icons.subtitles_rounded,
      );
    }
    return IranMetaChip(
      label: tag,
      backgroundColor: colorScheme.primaryContainer.withValues(alpha: 0.55),
      textColor: colorScheme.onPrimaryContainer,
    );
  }
}

/// Compact card for a direct download file (movies or series episodes) with
/// right-aligned pill actions instead of full-width download bars.
class IranDirectDownloadCard extends StatelessWidget {
  final String fileName;
  final String server;
  final String size;
  final String qualitySource;
  final bool mayCensorContent;
  final String? subtitleUrl;
  final Color accentColor;
  final VoidCallback onDownload;
  final VoidCallback onCopy;
  final VoidCallback? onDownloadSubtitle;
  final IconData fallbackIcon;
  final EdgeInsetsGeometry margin;

  const IranDirectDownloadCard({
    super.key,
    required this.fileName,
    required this.server,
    required this.size,
    required this.qualitySource,
    required this.accentColor,
    required this.onDownload,
    required this.onCopy,
    this.mayCensorContent = false,
    this.subtitleUrl,
    this.onDownloadSubtitle,
    this.fallbackIcon = Icons.movie_outlined,
    this.margin = const EdgeInsets.only(bottom: 10),
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final resolution = extractResolutionLabel(qualitySource);
    final codec = extractCodecLabel(qualitySource);
    final pillRadius = RetroPixelThemeExtension.radiusOr(context, 20);

    return Container(
      margin: margin,
      decoration: RetroPixelThemeExtension.adaptiveDecoration(
        context,
        fallbackRadius: 18,
        color: colorScheme.surfaceContainerLow,
        fallbackBorderColor: colorScheme.outlineVariant.withValues(alpha: 0.3),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IranQualityBadge(
                quality: resolution,
                accentColor: accentColor,
                fallbackIcon: fallbackIcon,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fileName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        IranMetaChip(
                          label: server,
                          backgroundColor: colorScheme.surfaceContainerHighest,
                          textColor: colorScheme.onSurfaceVariant,
                          icon: Icons.dns_outlined,
                        ),
                        if (size.isNotEmpty)
                          IranMetaChip(
                            label: size,
                            backgroundColor: accentColor.withValues(alpha: 0.14),
                            textColor: accentColor,
                          ),
                        if (codec.isNotEmpty)
                          IranMetaChip(
                            label: codec,
                            backgroundColor:
                                colorScheme.tertiaryContainer.withValues(alpha: 0.6),
                            textColor: colorScheme.onTertiaryContainer,
                          ),
                        if (subtitleUrl != null)
                          IranMetaChip(
                            label: 'Subs',
                            backgroundColor: Colors.green.withValues(alpha: 0.15),
                            textColor: Colors.green.shade400,
                            icon: Icons.subtitles_rounded,
                          ),
                        if (mayCensorContent)
                          IranMetaChip(
                            label: 'May Contain Censors',
                            backgroundColor: Colors.orange.withValues(alpha: 0.16),
                            textColor: Colors.orange.shade400,
                            icon: Icons.warning_amber_rounded,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (subtitleUrl != null && onDownloadSubtitle != null)
                  OutlinedButton.icon(
                    onPressed: onDownloadSubtitle,
                    icon: const Icon(Icons.subtitles_outlined, size: 16),
                    label: const Text('Subs'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.green.shade400,
                      side: BorderSide(
                        color: Colors.green.withValues(alpha: 0.4),
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(pillRadius),
                      ),
                    ),
                  ),
                Tooltip(
                  message: 'Copy Link',
                  child: OutlinedButton.icon(
                    onPressed: onCopy,
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    label: const Text('Copy'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colorScheme.onSurfaceVariant,
                      side: BorderSide(
                        color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(pillRadius),
                      ),
                    ),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: onDownload,
                  icon: const Icon(Icons.download_rounded, size: 16),
                  label: const Text('Download'),
                  style: FilledButton.styleFrom(
                    backgroundColor: accentColor.withValues(alpha: 0.18),
                    foregroundColor: accentColor,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(pillRadius),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Computes the number of card columns for a given available container width.
int iranGridColumnsForWidth(double width, {int maxColumns = 3}) {
  if (width >= 1260 && maxColumns >= 3) return 3;
  if (width >= 680 && maxColumns >= 2) return 2;
  return 1;
}

/// Builds a single row of [columns] slots from [children] starting at [rowIndex],
/// keeping partial last rows aligned without distorting card widths.
Widget _buildResponsiveGridRow({
  required List<Widget> children,
  required int rowIndex,
  required int columns,
  required double spacing,
}) {
  final start = rowIndex * columns;
  return Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var col = 0; col < columns; col++) ...[
        if (col > 0) SizedBox(width: spacing),
        Expanded(
          child: (start + col < children.length)
              ? children[start + col]
              : const SizedBox.shrink(),
        ),
      ],
    ],
  );
}

/// Non-sliver multi-column card grid that adapts cleanly from 1 column on
/// mobile to 2–3 columns on wide desktop screens without fixed aspect ratios.
class IranResponsiveCardGrid extends StatelessWidget {
  final List<Widget> children;
  final double spacing;
  final int maxColumns;

  const IranResponsiveCardGrid({
    super.key,
    required this.children,
    this.spacing = 12,
    this.maxColumns = 3,
  });

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = iranGridColumnsForWidth(
          constraints.maxWidth,
          maxColumns: maxColumns,
        );
        if (columns == 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(height: spacing),
                children[i],
              ],
            ],
          );
        }

        final rowCount = (children.length + columns - 1) ~/ columns;
        return Column(
          children: [
            for (var r = 0; r < rowCount; r++) ...[
              if (r > 0) SizedBox(height: spacing),
              _buildResponsiveGridRow(
                children: children,
                rowIndex: r,
                columns: columns,
                spacing: spacing,
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Sliver variant of [IranResponsiveCardGrid] for lazy row rendering in
/// [CustomScrollView].
class IranResponsiveSliverCardGrid extends StatelessWidget {
  final List<Widget> children;
  final double availableWidth;
  final EdgeInsetsGeometry padding;
  final double spacing;
  final int maxColumns;

  const IranResponsiveSliverCardGrid({
    super.key,
    required this.children,
    required this.availableWidth,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.spacing = 12,
    this.maxColumns = 3,
  });

  @override
  Widget build(BuildContext context) {
    final columns = iranGridColumnsForWidth(
      availableWidth,
      maxColumns: maxColumns,
    );
    final rowCount = (children.length + columns - 1) ~/ columns;

    return SliverPadding(
      padding: padding,
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final row = columns == 1
                ? children[index]
                : _buildResponsiveGridRow(
                    children: children,
                    rowIndex: index,
                    columns: columns,
                    spacing: spacing,
                  );
            return Padding(
              padding: EdgeInsets.only(bottom: index == rowCount - 1 ? 0 : spacing),
              child: row,
            );
          },
          childCount: rowCount,
        ),
      ),
    );
  }
}
