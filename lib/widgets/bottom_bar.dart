import 'package:Mirarr/functions/navigation_provider.dart';
import 'package:Mirarr/widgets/tv_focus_wrapper.dart';
import 'package:Mirarr/utils/expressive_motion.dart';
import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:Mirarr/widgets/expressive_interactive_container.dart';
import 'package:Mirarr/widgets/retro_pixel_widgets.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class BottomBar extends StatelessWidget {
  const BottomBar({Key? key}) : super(key: key);

  static double getHeight(BuildContext context) {
    if (TvFocusModeManager.isTvDevice) return 0.0;
    final double bottomPadding = MediaQuery.paddingOf(context).bottom;
    return 72.0 + (bottomPadding > 0 ? bottomPadding : 16.0);
  }

  @override
  Widget build(BuildContext context) {
    final navProvider = Provider.of<NavigationProvider>(context);
    final bool isTv = TvFocusModeManager.isTvDevice;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final retroExt = RetroPixelThemeExtension.maybeOf(context);
    final bool isRetro = retroExt?.isRetroPixel ?? false;

    const items = [
      _NavItemData(
        activeIcon: Icons.movie,
        inactiveIcon: Icons.movie_outlined,
        pixelAsset: RetroPixelAssets.movies,
        label: 'Movies',
      ),
      _NavItemData(
        activeIcon: Icons.tv,
        inactiveIcon: Icons.tv_outlined,
        pixelAsset: RetroPixelAssets.tv,
        label: 'Series',
      ),
      _NavItemData(
        activeIcon: Icons.search,
        inactiveIcon: Icons.search_outlined,
        pixelAsset: RetroPixelAssets.search,
        label: 'Search',
      ),
      _NavItemData(
        activeIcon: Icons.video_library,
        inactiveIcon: Icons.video_library_outlined,
        pixelAsset: RetroPixelAssets.bookshelf,
        label: 'Shelf',
      ),
      _NavItemData(
        activeIcon: Icons.person,
        inactiveIcon: Icons.person_outline,
        pixelAsset: RetroPixelAssets.account,
        label: 'Account',
      ),
    ];

    if (isTv) {
      return Focus(
        focusNode: TvFocusModeManager.bottomBarFocusNode,
        canRequestFocus: false,
        child: BottomNavigationBar(
          selectedItemColor: colorScheme.primary,
          selectedIconTheme: IconThemeData(color: colorScheme.primary),
          selectedFontSize: 16,
          unselectedItemColor: colorScheme.onSurfaceVariant,
          currentIndex: navProvider.currentIndex,
          onTap: (int index) {
            navProvider.setIndex(index);
            Navigator.popUntil(context, (route) => route.isFirst);
          },
          items: items.map((item) {
            return BottomNavigationBarItem(
              icon: isRetro
                  ? RetroPixelSprite(
                      assetPath: item.pixelAsset,
                      size: 22,
                      opacity: 0.65,
                    )
                  : Icon(item.inactiveIcon),
              activeIcon: isRetro
                  ? RetroPixelSprite(assetPath: item.pixelAsset, size: 24)
                  : Icon(item.activeIcon),
              label: item.label,
            );
          }).toList(),
        ),
      );
    }

    final double bottomPadding = MediaQuery.paddingOf(context).bottom;

    return Center(
      heightFactor: 1.0,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16.0, 8.0, 16.0, bottomPadding > 0 ? bottomPadding : 16.0),
        child: RepaintBoundary(
          child: DecoratedBox(
            decoration: isRetro
                ? RetroPixelThemeExtension.panelDecoration(
                    context,
                    color: colorScheme.surfaceContainerHigh,
                  )
                : BoxDecoration(
                    color: colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(36.0),
                    border: Border.all(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.3),
                      width: 1.0,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 8,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
            child: SizedBox(
              height: 66,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(items.length, (index) {
                    return _buildM3ExpressiveItem(
                      context,
                      navProvider,
                      index,
                      items[index],
                    );
                  }),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildM3ExpressiveItem(
    BuildContext context,
    NavigationProvider navProvider,
    int index,
    _NavItemData itemData,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bool isSelected = navProvider.currentIndex == index;
    final retroExt = RetroPixelThemeExtension.maybeOf(context);
    final bool isRetro = retroExt?.isRetroPixel ?? false;

    return ExpressiveInteractiveContainer(
      onTap: () {
        navProvider.setIndex(index);
        Navigator.popUntil(context, (route) => route.isFirst);
      },
      borderRadius: isRetro ? (retroExt?.pixelRadius ?? 2.0) : 24,
      pressedBorderRadius: isRetro ? (retroExt?.pixelRadius ?? 2.0) : 28,
      speed: ExpressiveSpeed.fast,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: ExpressiveSpeed.fast.duration,
            curve: ExpressiveMotion.spatialFast,
            width: isSelected ? 52 : 38,
            height: 32,
            decoration: BoxDecoration(
              color: isSelected
                  ? colorScheme.primaryContainer
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(
                isRetro ? (retroExt?.pixelRadius ?? 2.0) : 20,
              ),
              border: isRetro && isSelected
                  ? Border.all(color: colorScheme.primary, width: 1.5)
                  : null,
            ),
            child: Center(
              child: isRetro
                  ? RetroPixelSprite(
                      key: ValueKey('retro_${itemData.label}_$isSelected'),
                      assetPath: itemData.pixelAsset,
                      size: isSelected ? 22 : 20,
                      opacity: isSelected ? 1.0 : 0.68,
                    )
                  : AnimatedSwitcher(
                      duration: ExpressiveSpeed.fast.duration,
                      transitionBuilder: (child, anim) => ScaleTransition(scale: anim, child: child),
                      child: Icon(
                        isSelected ? itemData.activeIcon : itemData.inactiveIcon,
                        key: ValueKey(isSelected),
                        color: isSelected
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                        size: 22,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 2),
          AnimatedDefaultTextStyle(
            duration: ExpressiveSpeed.fast.duration,
            style: TextStyle(
              fontFamily: theme.textTheme.labelMedium?.fontFamily,
              color: isSelected
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
              fontSize: 10,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              letterSpacing: isRetro ? 0.5 : 0.2,
            ),
            child: Text(itemData.label),
          ),
        ],
      ),
    );
  }
}

class _NavItemData {
  final IconData activeIcon;
  final IconData inactiveIcon;
  final String pixelAsset;
  final String label;

  const _NavItemData({
    required this.activeIcon,
    required this.inactiveIcon,
    required this.pixelAsset,
    required this.label,
  });
}

