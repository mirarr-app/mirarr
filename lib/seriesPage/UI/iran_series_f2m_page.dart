import 'package:Mirarr/functions/regionprovider_class.dart';
import 'package:Mirarr/moviesPage/functions/f2m_parser.dart';
import 'package:Mirarr/seriesPage/checkers/custom_tmdb_ids_effects_series.dart';
import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:Mirarr/widgets/iran_watch_components.dart';
import 'package:Mirarr/widgets/m3_expressive_spinner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher_string.dart';

class IranSeriesF2MPage extends StatefulWidget {
  final int serieId;
  final String serieName;
  final String imdbId;
  final List<F2MSeasonGroup> f2mGroups;
  final Future<List<F2MSeasonGroup>> Function(String imdbId)? f2mLoader;

  const IranSeriesF2MPage({
    super.key,
    required this.serieId,
    required this.serieName,
    required this.imdbId,
    required this.f2mGroups,
    this.f2mLoader,
  });

  @override
  State<IranSeriesF2MPage> createState() => _IranSeriesF2MPageState();
}

class _IranSeriesF2MPageState extends State<IranSeriesF2MPage> {
  late List<F2MSeasonGroup> _groups;
  bool _isLoading = false;
  String _selectedSeasonFilter = 'All';

  @override
  void initState() {
    super.initState();
    _groups = widget.f2mGroups;
    if (_groups.isEmpty) {
      _refreshF2M();
    }
  }

  String _readRegion() {
    try {
      return Provider.of<RegionProvider>(context, listen: false).currentRegion;
    } catch (_) {
      return 'iran';
    }
  }

  Future<void> _refreshF2M() async {
    setState(() {
      _isLoading = true;
    });
    try {
      final region = _readRegion();
      final fetched = widget.f2mLoader != null
          ? await widget.f2mLoader!(widget.imdbId)
          : await fetchF2MDownloadLinks(widget.imdbId, region: region);
      if (mounted) {
        setState(() {
          _groups = fetched;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _launchUrl(String url) async {
    try {
      if (await canLaunchUrlString(url)) {
        await launchUrlString(url);
      }
    } catch (_) {}
  }

  Future<void> _copyToClipboard(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.check_circle_rounded, color: Colors.greenAccent, size: 20),
              SizedBox(width: 8),
              Text('URL copied to clipboard'),
            ],
          ),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final mainColor = getSeriesColor(context, widget.serieId);

    final availableSeasons = <String>['All'];
    final seasonCounts = <String, int>{};
    for (final group in _groups) {
      if (group.seasonName.isNotEmpty) {
        if (!availableSeasons.contains(group.seasonName)) {
          availableSeasons.add(group.seasonName);
        }
        seasonCounts[group.seasonName] =
            (seasonCounts[group.seasonName] ?? 0) + group.items.length;
      }
    }
    final totalOptionsCount =
        _groups.fold<int>(0, (sum, group) => sum + group.items.length);

    final filteredGroups = _groups.where((group) {
      if (_selectedSeasonFilter == 'All') return true;
      return group.seasonName == _selectedSeasonFilter;
    }).toList();

    return Scaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        scrolledUnderElevation: 0,
        backgroundColor: colorScheme.surface,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.serieName,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Flexible(
                  child: Text(
                    'F2M Downloads',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IranRegionBadge(accentColor: mainColor),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh Downloads',
            onPressed: _refreshF2M,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;

          if (_isLoading) {
            return const Center(child: M3ExpressiveSpinner());
          }
          if (_groups.isEmpty) {
            return _buildEmptyState(theme, colorScheme, mainColor);
          }

          final bool useDesktopSidebar =
              width >= 1050 && availableSeasons.length > 2;

          if (useDesktopSidebar) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    key: const ValueKey('season_filter_dropdown_header'),
                    width: 260,
                    child: _buildDesktopSeasonSidebar(
                      theme: theme,
                      colorScheme: colorScheme,
                      mainColor: mainColor,
                      availableSeasons: availableSeasons,
                      seasonCounts: seasonCounts,
                      totalOptionsCount: totalOptionsCount,
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: _refreshF2M,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        padding: EdgeInsets.zero,
                        children: [
                          for (var i = 0; i < filteredGroups.length; i++)
                            _SeasonDropdownCard(
                              key: ObjectKey(filteredGroups[i]),
                              group: filteredGroups[i],
                              theme: theme,
                              mainColor: mainColor,
                              initiallyExpanded:
                                  filteredGroups.length == 1 || i == 0,
                              horizontalPadding: 0,
                              onLaunchUrl: _launchUrl,
                              onCopyUrl: _copyToClipboard,
                            ),
                          const SizedBox(
                              key: ValueKey('bottom_spacing'), height: 24),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          final horizontalPadding = width >= 700 ? 24.0 : 16.0;
          final isTablet = width >= 700;

          return RefreshIndicator(
            onRefresh: _refreshF2M,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                if (availableSeasons.length > 2)
                  isTablet
                      ? _buildTabletSeasonChips(
                          theme: theme,
                          colorScheme: colorScheme,
                          mainColor: mainColor,
                          availableSeasons: availableSeasons,
                          horizontalPadding: horizontalPadding,
                        )
                      : _buildMobileSeasonDropdown(
                          theme: theme,
                          colorScheme: colorScheme,
                          mainColor: mainColor,
                          availableSeasons: availableSeasons,
                          horizontalPadding: horizontalPadding,
                        ),
                for (var i = 0; i < filteredGroups.length; i++)
                  _SeasonDropdownCard(
                    key: ObjectKey(filteredGroups[i]),
                    group: filteredGroups[i],
                    theme: theme,
                    mainColor: mainColor,
                    initiallyExpanded:
                        filteredGroups.length == 1 || (isTablet && i == 0),
                    horizontalPadding: horizontalPadding,
                    onLaunchUrl: _launchUrl,
                    onCopyUrl: _copyToClipboard,
                  ),
                const SizedBox(key: ValueKey('bottom_spacing'), height: 24),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState(
      ThemeData theme, ColorScheme colorScheme, Color mainColor) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: mainColor.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.tv_off_outlined,
                size: 40,
                color: mainColor,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'No F2M Downloads Available',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'No F2M downloads were found for this series right now.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.tonalIcon(
              onPressed: _refreshF2M,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopSeasonSidebar({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required Color mainColor,
    required List<String> availableSeasons,
    required Map<String, int> seasonCounts,
    required int totalOptionsCount,
  }) {
    final radius = RetroPixelThemeExtension.radiusOr(context, 12);

    return Container(
      decoration: RetroPixelThemeExtension.adaptiveDecoration(
        context,
        fallbackRadius: 20,
        color: colorScheme.surfaceContainerLow.withValues(alpha: 0.75),
        fallbackBorderColor: colorScheme.outlineVariant.withValues(alpha: 0.3),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
            child: Row(
              children: [
                Icon(Icons.filter_list_rounded, size: 18, color: mainColor),
                const SizedBox(width: 8),
                Text(
                  'Seasons',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: availableSeasons.length,
              separatorBuilder: (_, __) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final season = availableSeasons[index];
                final selected = _selectedSeasonFilter == season;
                final count = season == 'All'
                    ? totalOptionsCount
                    : (seasonCounts[season] ?? 0);
                final label = season == 'All' ? 'All Seasons' : season;

                return Material(
                  color: selected
                      ? mainColor.withValues(alpha: 0.16)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(radius),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      setState(() {
                        _selectedSeasonFilter = season;
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected
                                    ? mainColor
                                    : colorScheme.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: selected
                                  ? mainColor.withValues(alpha: 0.2)
                                  : colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '$count',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: selected
                                    ? mainColor
                                    : colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabletSeasonChips({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required Color mainColor,
    required List<String> availableSeasons,
    required double horizontalPadding,
  }) {
    final radius = RetroPixelThemeExtension.radiusOr(context, 20);
    return Padding(
      key: const ValueKey('season_filter_dropdown_header'),
      padding: EdgeInsets.fromLTRB(horizontalPadding, 4, horizontalPadding, 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: availableSeasons.map((season) {
          final selected = _selectedSeasonFilter == season;
          return ChoiceChip(
            label: Text(season == 'All' ? 'All Seasons' : season),
            selected: selected,
            selectedColor: mainColor.withValues(alpha: 0.2),
            labelStyle: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? mainColor : colorScheme.onSurfaceVariant,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radius),
            ),
            side: BorderSide(
              color: selected
                  ? mainColor.withValues(alpha: 0.5)
                  : colorScheme.outlineVariant.withValues(alpha: 0.35),
            ),
            onSelected: (_) {
              setState(() {
                _selectedSeasonFilter = season;
              });
            },
          );
        }).toList(),
      ),
    );
  }

  Widget _buildMobileSeasonDropdown({
    required ThemeData theme,
    required ColorScheme colorScheme,
    required Color mainColor,
    required List<String> availableSeasons,
    required double horizontalPadding,
  }) {
    return Padding(
      key: const ValueKey('season_filter_dropdown_header'),
      padding: EdgeInsets.fromLTRB(horizontalPadding, 4, horizontalPadding, 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        decoration: RetroPixelThemeExtension.adaptiveDecoration(
          context,
          fallbackRadius: 14,
          color: colorScheme.surfaceContainerHigh,
          fallbackBorderColor: colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
        child: Row(
          children: [
            Icon(Icons.filter_list_rounded, size: 20, color: mainColor),
            const SizedBox(width: 10),
            Text(
              'Season:',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: availableSeasons.contains(_selectedSeasonFilter)
                      ? _selectedSeasonFilter
                      : 'All',
                  isExpanded: true,
                  icon: Icon(Icons.arrow_drop_down_rounded, color: mainColor),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: mainColor,
                  ),
                  dropdownColor: colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(
                    RetroPixelThemeExtension.radiusOr(context, 14),
                  ),
                  onChanged: (String? newValue) {
                    if (newValue != null && newValue != _selectedSeasonFilter) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) {
                          setState(() {
                            _selectedSeasonFilter = newValue;
                          });
                        }
                      });
                    }
                  },
                  items: availableSeasons.map((season) {
                    return DropdownMenuItem<String>(
                      value: season,
                      child: Text(season),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SeasonDropdownCard extends StatefulWidget {
  final F2MSeasonGroup group;
  final ThemeData theme;
  final Color mainColor;
  final bool initiallyExpanded;
  final double horizontalPadding;
  final Future<void> Function(String url) onLaunchUrl;
  final Future<void> Function(String url) onCopyUrl;

  const _SeasonDropdownCard({
    super.key,
    required this.group,
    required this.theme,
    required this.mainColor,
    required this.initiallyExpanded,
    required this.horizontalPadding,
    required this.onLaunchUrl,
    required this.onCopyUrl,
  });

  @override
  State<_SeasonDropdownCard> createState() => _SeasonDropdownCardState();
}

class _SeasonDropdownCardState extends State<_SeasonDropdownCard> {
  late bool _isExpanded;

  @override
  void initState() {
    super.initState();
    _isExpanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final theme = widget.theme;
    final colorScheme = theme.colorScheme;
    final mainColor = widget.mainColor;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: widget.horizontalPadding,
        vertical: 6,
      ),
      child: Container(
        decoration: RetroPixelThemeExtension.adaptiveDecoration(
          context,
          fallbackRadius: 18,
          color: colorScheme.surfaceContainerHigh.withValues(alpha: 0.45),
          fallbackBorderColor: colorScheme.outlineVariant.withValues(alpha: 0.3),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            // Dropdown Header Button
            InkWell(
              onTap: () {
                setState(() {
                  _isExpanded = !_isExpanded;
                });
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: mainColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(
                          RetroPixelThemeExtension.radiusOr(context, 10),
                        ),
                      ),
                      child: Icon(
                        Icons.video_library_rounded,
                        color: mainColor,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            group.seasonName.isNotEmpty
                                ? group.seasonName
                                : 'Downloads',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${group.items.length} quality ${group.items.length == 1 ? 'option' : 'options'}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        shape: BoxShape.circle,
                      ),
                      child: AnimatedRotation(
                        turns: _isExpanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 250),
                        child: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 22,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Dropdown Content (responsive 1–3 column grid)
            AnimatedCrossFade(
              firstChild: const SizedBox(width: double.infinity),
              secondChild: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: IranResponsiveCardGrid(
                  maxColumns: 3,
                  spacing: 10,
                  children: [
                    for (final item in group.items)
                      IranF2MItemCard(
                        item: item,
                        accentColor: mainColor,
                        margin: EdgeInsets.zero,
                        onLaunchUrl: widget.onLaunchUrl,
                        onCopyUrl: widget.onCopyUrl,
                      ),
                  ],
                ),
              ),
              crossFadeState: _isExpanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              duration: const Duration(milliseconds: 250),
            ),
          ],
        ),
      ),
    );
  }
}
