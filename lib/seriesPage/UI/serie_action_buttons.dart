import 'package:flutter/material.dart';
import 'package:Mirarr/services/session_store.dart';
import 'package:Mirarr/widgets/m3_expressive_rating_bar.dart';
import 'package:Mirarr/seriesPage/function/series_tmdb_actions.dart';
import 'package:Mirarr/widgets/profile.dart';
import 'package:Mirarr/moviesPage/UI/movie_action_buttons.dart';
import 'package:Mirarr/widgets/expressive_interactive_container.dart';
import 'package:Mirarr/utils/expressive_motion.dart';
import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:Mirarr/widgets/custom_divider.dart';
import 'package:Mirarr/widgets/retro_pixel_widgets.dart';

class SerieWatchlistButton extends StatefulWidget {
  final int serieId;
  final bool? initialIsWatchlist;
  final bool isUserLoggedIn;
  final bool isDesktop;

  const SerieWatchlistButton({
    Key? key,
    required this.serieId,
    required this.initialIsWatchlist,
    required this.isUserLoggedIn,
    required this.isDesktop,
  }) : super(key: key);

  @override
  State<SerieWatchlistButton> createState() => _SerieWatchlistButtonState();
}

class _SerieWatchlistButtonState extends State<SerieWatchlistButton> {
  bool? _isWatchlist;

  @override
  void initState() {
    super.initState();
    _isWatchlist = widget.initialIsWatchlist;
  }

  @override
  void didUpdateWidget(SerieWatchlistButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialIsWatchlist != widget.initialIsWatchlist) {
      _isWatchlist = widget.initialIsWatchlist;
    }
  }

  Future<void> _toggleWatchlist() async {
    if (_isWatchlist == null || !widget.isUserLoggedIn) return;
    final session = SessionStore.getSession();
    if (session == null) return;

    final currentStatus = _isWatchlist!;
    setState(() {
      _isWatchlist = !currentStatus;
    });

    if (currentStatus) {
      await removeFromWatchList(
          session.accountId, session.sessionId, widget.serieId, context);
    } else {
      await addWatchList(
          session.accountId, session.sessionId, widget.serieId, context);
    }
    profileRefreshNotifier.value++;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isUserLoggedIn) return const SizedBox.shrink();

    final isWatchlist = _isWatchlist;
    const activeColor = Colors.lightBlueAccent;

    if (widget.isDesktop) {
      return buildActionButton(
        context: context,
        icon: isWatchlist == true ? Icons.bookmark : Icons.bookmark_border,
        pixelAsset: RetroPixelAssets.bookmark,
        pixelOpacity: isWatchlist == true ? 1.0 : 0.45,
        iconColor: isWatchlist == true ? activeColor : Colors.white,
        tooltip: isWatchlist == true ? 'Remove from Watchlist' : 'Add to Watchlist',
        onTap: _toggleWatchlist,
      );
    } else {
      return buildM3FloatingActionButton(
        context: context,
        backgroundColor: isWatchlist == true
            ? activeColor.withValues(alpha: 0.25)
            : null,
        borderColor: isWatchlist == true
            ? activeColor.withValues(alpha: 0.6)
            : null,
        onTap: _toggleWatchlist,
        child: RetroAdaptiveIcon(
          icon: isWatchlist == true ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
          pixelAsset: RetroPixelAssets.bookmark,
          pixelOpacity: isWatchlist == true ? 1.0 : 0.45,
          color: isWatchlist == true ? activeColor : Colors.white,
          size: 22,
        ),
      );
    }
  }
}

class SerieFavoriteButton extends StatefulWidget {
  final int serieId;
  final bool? initialIsFavorite;
  final bool isUserLoggedIn;
  final bool isDesktop;

  const SerieFavoriteButton({
    Key? key,
    required this.serieId,
    required this.initialIsFavorite,
    required this.isUserLoggedIn,
    required this.isDesktop,
  }) : super(key: key);

  @override
  State<SerieFavoriteButton> createState() => _SerieFavoriteButtonState();
}

class _SerieFavoriteButtonState extends State<SerieFavoriteButton> {
  bool? _isFavorite;

  @override
  void initState() {
    super.initState();
    _isFavorite = widget.initialIsFavorite;
  }

  @override
  void didUpdateWidget(SerieFavoriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialIsFavorite != widget.initialIsFavorite) {
      _isFavorite = widget.initialIsFavorite;
    }
  }

  Future<void> _toggleFavorite() async {
    if (_isFavorite == null || !widget.isUserLoggedIn) return;
    final session = SessionStore.getSession();
    if (session == null) return;

    final currentStatus = _isFavorite!;
    setState(() {
      _isFavorite = !currentStatus;
    });

    if (currentStatus) {
      await removeFromFavorite(
          session.accountId, session.sessionId, widget.serieId, context);
    } else {
      await addFavorite(
          session.accountId, session.sessionId, widget.serieId, context);
    }
    profileRefreshNotifier.value++;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isUserLoggedIn) return const SizedBox.shrink();

    final isFavorite = _isFavorite;

    if (widget.isDesktop) {
      return buildActionButton(
        context: context,
        icon: isFavorite == true ? Icons.favorite : Icons.favorite_border,
        pixelAsset: RetroPixelAssets.heart,
        pixelOpacity: isFavorite == true ? 1.0 : 0.45,
        iconColor: isFavorite == true ? Colors.redAccent : Colors.white,
        tooltip: isFavorite == true ? 'Remove from Favorites' : 'Add to Favorites',
        onTap: _toggleFavorite,
      );
    } else {
      return buildM3FloatingActionButton(
        context: context,
        backgroundColor: isFavorite == true
            ? Colors.redAccent.withValues(alpha: 0.25)
            : null,
        borderColor: isFavorite == true
            ? Colors.redAccent.withValues(alpha: 0.6)
            : null,
        onTap: _toggleFavorite,
        child: RetroAdaptiveIcon(
          icon: isFavorite == true ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          pixelAsset: RetroPixelAssets.heart,
          pixelOpacity: isFavorite == true ? 1.0 : 0.45,
          color: isFavorite == true ? Colors.redAccent : Colors.white,
          size: 22,
        ),
      );
    }
  }
}

class SerieRatingButton extends StatefulWidget {
  final int serieId;
  final bool isUserLoggedIn;
  final dynamic initialIsRated;
  final double? initialUserRating;
  final bool isDesktop;

  const SerieRatingButton({
    Key? key,
    required this.serieId,
    required this.isUserLoggedIn,
    required this.initialIsRated,
    required this.initialUserRating,
    required this.isDesktop,
  }) : super(key: key);

  @override
  State<SerieRatingButton> createState() => _SerieRatingButtonState();
}

class _SerieRatingButtonState extends State<SerieRatingButton> {
  dynamic _isRated;
  double? _userRating;

  @override
  void initState() {
    super.initState();
    _isRated = widget.initialIsRated;
    _userRating = widget.initialUserRating;
  }

  @override
  void didUpdateWidget(SerieRatingButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialIsRated != widget.initialIsRated ||
        oldWidget.initialUserRating != widget.initialUserRating) {
      _isRated = widget.initialIsRated;
      _userRating = widget.initialUserRating;
    }
  }

  void _showRatingModal() {
    showModalBottomSheet(
      context: context,
      builder: (BuildContext sheetContext) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.all(8.0),
              child: ExpressiveRatingBar(
                initialRating: _userRating ?? 5.0,
                minRating: 1.0,
                maxRating: 10.0,
                itemCount: 10,
                itemSize: 32.0,
                allowHalfRating: true,
                onRatingUpdate: (rating) {
                  setState(() {
                    _isRated = {'value': rating};
                    _userRating = rating;
                  });
                },
                onRatingEnd: (rating) async {
                  final sessionData = SessionStore.getSessionId();
                  if (sessionData == null) return;
                  await addRating(sessionData, widget.serieId, rating, context);
                  profileRefreshNotifier.value++;
                },
              ),
            ),
            if (_userRating != null) ...[
              const CustomDivider(),
              const SizedBox(height: 10),
              ExpressiveInteractiveContainer(
                onTap: () async {
                  final sessionData = SessionStore.getSessionId();
                  if (sessionData == null) return;
                  Navigator.of(sheetContext).pop();
                  if (mounted) {
                    setState(() {
                      _isRated = false;
                      _userRating = null;
                    });
                  }
                  await removeRating(sessionData, widget.serieId, context);
                  profileRefreshNotifier.value++;
                },
                borderRadius: RetroPixelThemeExtension.radiusOr(context, 16),
                speed: ExpressiveSpeed.fast,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (RetroPixelThemeExtension.isActive(context)) ...[
                        const RetroPixelSprite(
                          assetPath: RetroPixelAssets.trash,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                      ] else
                        const Text(' 🗑️ ', style: TextStyle(fontSize: 18)),
                      const Text(
                        'Delete Rating',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isUserLoggedIn) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final hasRating = _isRated != null && _isRated != false && _userRating != null;

    if (widget.isDesktop) {
      if (hasRating) {
        return GestureDetector(
          onTap: _showRatingModal,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(
                  RetroPixelThemeExtension.radiusOr(context, 16)),
              border: Border.all(
                color: Colors.amber.withValues(
                    alpha: RetroPixelThemeExtension.isActive(context) ? 0.8 : 0.4),
                width: RetroPixelThemeExtension.isActive(context) ? 2.0 : 1.0,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const RetroAdaptiveIcon(
                  icon: Icons.star_rounded,
                  pixelAsset: RetroPixelAssets.star,
                  color: Colors.amber,
                  size: 18,
                ),
                const SizedBox(width: 4),
                Text(
                  _userRating!.toStringAsFixed(1),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: Colors.amber,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        );
      } else {
        return buildActionButton(
          context: context,
          icon: Icons.add_reaction_rounded,
          pixelAsset: RetroPixelAssets.star,
          pixelOpacity: 0.55,
          iconColor: Colors.white,
          tooltip: 'Rate Show',
          onTap: _showRatingModal,
        );
      }
    } else {
      if (hasRating) {
        return buildM3FloatingPillButton(
          context: context,
          backgroundColor: Colors.amber.withValues(alpha: 0.25),
          borderColor: Colors.amber.withValues(alpha: 0.6),
          onTap: _showRatingModal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const RetroAdaptiveIcon(
                icon: Icons.star_rounded,
                pixelAsset: RetroPixelAssets.star,
                color: Colors.amber,
                size: 18,
              ),
              const SizedBox(width: 4),
              Text(
                _userRating!.toStringAsFixed(1),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: Colors.amber,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        );
      } else {
        return buildM3FloatingActionButton(
          context: context,
          onTap: _showRatingModal,
          child: const RetroAdaptiveIcon(
            icon: Icons.star_outline_rounded,
            pixelAsset: RetroPixelAssets.star,
            pixelOpacity: 0.55,
            color: Colors.white,
            size: 22,
          ),
        );
      }
    }
  }
}
