import 'dart:convert';
import 'dart:ui';

import 'package:Mirarr/functions/fetchers/fetch_serie_details.dart';
import 'package:Mirarr/functions/get_base_url.dart';
import 'package:Mirarr/functions/regionprovider_class.dart';
import 'package:Mirarr/moviesPage/functions/on_tap_gridview_movie.dart';
import 'package:Mirarr/seriesPage/function/on_tap_gridview_serie.dart';
import 'package:Mirarr/widgets/rss_screen.dart';
import 'package:Mirarr/widgets/settings_screen.dart';
import 'package:Mirarr/widgets/watchlist_calendar_screen.dart';
import 'package:Mirarr/utils/expressive_motion.dart';
import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:Mirarr/widgets/expressive_interactive_container.dart';
import 'package:Mirarr/widgets/expressive_page_route.dart';
import 'package:Mirarr/widgets/retro_pixel_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:hive/hive.dart';
import 'package:Mirarr/moviesPage/UI/customMovieWidget.dart';
import 'package:Mirarr/seriesPage/UI/customSeriesWidget.dart';
import 'package:Mirarr/seriesPage/models/serie.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:Mirarr/services/session_store.dart';
import 'package:Mirarr/moviesPage/models/movie.dart';
import 'package:Mirarr/widgets/async_error_retry.dart';
import 'package:provider/provider.dart';
import 'package:Mirarr/moviesPage/movieDetailPage.dart';
import 'package:Mirarr/seriesPage/serieDetailPage.dart';
import 'package:Mirarr/functions/navigation_provider.dart';
import 'package:Mirarr/widgets/bottom_bar.dart';
import 'package:Mirarr/widgets/tv_focus_wrapper.dart';


class ProfilePage extends StatefulWidget {
  final bool fetchOnInit;
  final ApiClient? client;
  final Box? sessionBox;

  const ProfilePage({
    Key? key,
    this.fetchOnInit = true,
    this.client,
    this.sessionBox,
  }) : super(key: key);

  @override
  _ProfilePageState createState() => _ProfilePageState();
}

final ValueNotifier<int> profileRefreshNotifier = ValueNotifier<int>(0);

/// App-lifetime cache of last-air metadata keyed by TMDB serie id.
final Map<int, Map<String, dynamic>> _serieAirCache = {};

class _ProfilePageState extends State<ProfilePage> {
  String? get _apiKey => dotenv.env['TMDB_API_KEY'];
  ApiClient get _client => widget.client ?? apiClient;

  List<Serie> tvWatchList = [];
  List<Movie> moviesWatchList = [];
  List<Serie> tvFavorites = [];
  List<Movie> movieFavorites = [];
  List<Serie> tvRated = [];
  List<Movie> movieRated = [];
  List<Serie> recentEpisodes = [];

  int _lastIndex = -1;
  NavigationProvider? _nav;
  DateTime? _lastSuccessfulFetch;
  bool _isLoading = false;
  String? _loadError;
  static const _profileStaleDuration = Duration(seconds: 60);
  static const _detailConcurrency = 8;
  static const _pageConcurrency = 4;

  Map<String, dynamic>? _accountDetails;

  int _profileFetchId = 0;
  int _movieWatchListFetchId = 0;
  int _tvWatchListFetchId = 0;
  int _movieFavoritesFetchId = 0;
  int _tvFavoritesFetchId = 0;
  int _movieRatedFetchId = 0;
  int _tvRatedFetchId = 0;

  Future<void> _navigateToMovie(String title, int id) async {
    await Navigator.push(
      context,
      ExpressivePageRoute(
        page: MovieDetailPage(movieTitle: title, movieId: id),
      ),
    );
    checkInternetAndFetchData();
  }

  Future<void> _navigateToSerie(String title, int id) async {
    await Navigator.push(
      context,
      ExpressivePageRoute(
        page: SerieDetailPage(serieName: title, serieId: id),
      ),
    );
    checkInternetAndFetchData();
  }

  Future<void> _logout(BuildContext context) async {
    _profileFetchId++;
    _movieWatchListFetchId++;
    _tvWatchListFetchId++;
    _movieFavoritesFetchId++;
    _tvFavoritesFetchId++;
    _movieRatedFetchId++;
    _tvRatedFetchId++;
    _serieAirCache.clear();
    if (mounted) {
      setState(() {
        _accountDetails = null;
        _lastSuccessfulFetch = null;
        _isLoading = false;
        _loadError = null;
        tvWatchList = [];
        moviesWatchList = [];
        tvFavorites = [];
        movieFavorites = [];
        tvRated = [];
        movieRated = [];
        recentEpisodes = [];
      });
    }
    await SessionStore.clearSession(widget.sessionBox);
  }

  @override
  void initState() {
    super.initState();
    try {
      _nav = context.read<NavigationProvider>()..addListener(_onNavChanged);
      _lastIndex = _nav!.currentIndex;
    } catch (_) {
      _nav = null;
    }
    if (widget.fetchOnInit) {
      checkInternetAndFetchData();
    }
    profileRefreshNotifier.addListener(_onProfileRefreshRequest);
  }

  void _onNavChanged() {
    final nav = _nav;
    if (nav == null) return;
    if (nav.currentIndex == 4 && _lastIndex != 4) {
      checkInternetAndFetchData();
    }
    _lastIndex = nav.currentIndex;
  }

  @override
  void dispose() {
    _nav?.removeListener(_onNavChanged);
    profileRefreshNotifier.removeListener(_onProfileRefreshRequest);
    super.dispose();
  }

  void _onProfileRefreshRequest() {
    if (mounted) {
      checkInternetAndFetchData(force: true);
    }
  }

  Movie _movieFromJson(dynamic result) => Movie(
        title: result['title'],
        releaseDate: result['release_date'],
        posterPath: result['poster_path'] ?? '',
        overView: result['overview'] ?? '',
        id: result['id'] ?? '',
        score: result['vote_average'] ?? '',
      );

  Serie _serieFromJson(dynamic result) => Serie(
        name: result['name'],
        posterPath: result['poster_path'] ?? '',
        overView: result['overview'] ?? '',
        id: result['id'],
        score: result['vote_average'] ?? '',
      );

  Future<void> _fetchMovieCollection({
    required String endpoint,
    required int Function() nextFetchId,
    required bool Function(int id) isCurrent,
    required void Function(List<Movie> firstPage) onFirstPage,
    required void Function(List<Movie> extra) onExtraPages,
  }) async {
    final session = SessionStore.getSession(widget.sessionBox);
    if (session == null) return;
    final region =
        Provider.of<RegionProvider>(context, listen: false).currentRegion;
    final baseUrl = getBaseUrl(region);
    final currentFetchId = nextFetchId();

    String urlForPage(int page) =>
        '${baseUrl}account/${session.accountId}/$endpoint?api_key=$_apiKey&session_id=${session.sessionId}&page=$page';

    final response = await _client.get(Uri.parse(urlForPage(1)));
    if (response.statusCode != 200) {
      throw Exception('Failed to load $endpoint (${response.statusCode})');
    }
    if (!isCurrent(currentFetchId) || !mounted) return;

    final Map<String, dynamic> decoded = json.decode(response.body);
    final List<dynamic> results = decoded['results'] ?? [];
    final movies = results.map(_movieFromJson).toList();

    setState(() {
      onFirstPage(movies);
    });

    final int totalPages = decoded['total_pages'] ?? 1;
    if (totalPages > 1) {
      final extra = await _fetchRemainingMoviePages(
        totalPages: totalPages,
        urlForPage: urlForPage,
        isCurrent: () => isCurrent(currentFetchId),
      );
      if (extra.isEmpty || !isCurrent(currentFetchId) || !mounted) return;
      setState(() {
        onExtraPages(extra);
      });
    }
  }

  Future<void> fetchMovieWatchList(BuildContext context) =>
      _fetchMovieCollection(
        endpoint: 'watchlist/movies',
        nextFetchId: () => ++_movieWatchListFetchId,
        isCurrent: (id) => id == _movieWatchListFetchId,
        onFirstPage: (movies) => moviesWatchList = movies,
        onExtraPages: (extra) => moviesWatchList.addAll(extra),
      );

  Future<List<Movie>> _fetchRemainingMoviePages({
    required int totalPages,
    required String Function(int page) urlForPage,
    required bool Function() isCurrent,
  }) async {
    final extra = <Movie>[];
    for (var start = 2; start <= totalPages; start += _pageConcurrency) {
      if (!isCurrent() || !mounted) return extra;
      final end = start + _pageConcurrency - 1 > totalPages
          ? totalPages
          : start + _pageConcurrency - 1;
      final pages = List.generate(end - start + 1, (i) => start + i);
      final pageResults = await Future.wait(pages.map((page) async {
        try {
          final response = await _client.get(Uri.parse(urlForPage(page)));
          if (response.statusCode != 200) return <Movie>[];
          final results =
              json.decode(response.body)['results'] as List<dynamic>? ?? [];
          return results.map(_movieFromJson).toList();
        } catch (_) {
          return <Movie>[];
        }
      }));
      for (final pageMovies in pageResults) {
        extra.addAll(pageMovies);
      }
    }
    return extra;
  }

  Future<void> fetchFavoriteMovies(BuildContext context) =>
      _fetchMovieCollection(
        endpoint: 'favorite/movies',
        nextFetchId: () => ++_movieFavoritesFetchId,
        isCurrent: (id) => id == _movieFavoritesFetchId,
        onFirstPage: (movies) => movieFavorites = movies,
        onExtraPages: (extra) => movieFavorites.addAll(extra),
      );

  Future<void> fetchRatedMovies(BuildContext context) => _fetchMovieCollection(
        endpoint: 'rated/movies',
        nextFetchId: () => ++_movieRatedFetchId,
        isCurrent: (id) => id == _movieRatedFetchId,
        onFirstPage: (movies) => movieRated = movies,
        onExtraPages: (extra) => movieRated.addAll(extra),
      );

  Future<void> fetchAccountInfo() async {
    if (!mounted) return;

    final sessionData = SessionStore.getSessionId(widget.sessionBox);
    if (sessionData == null) return;
    final region =
        Provider.of<RegionProvider>(context, listen: false).currentRegion;
    final baseUrl = getBaseUrl(region);

    final response = await _client.get(
      Uri.parse(
        '${baseUrl}account?api_key=$_apiKey&session_id=$sessionData',
      ),
    );

    if (response.statusCode == 200) {
      if (!mounted) return;
      setState(() {
        _accountDetails = json.decode(response.body);
      });
    } else {
      throw Exception('Failed to load account info (${response.statusCode})');
    }
  }

  Future<void> checkInternetAndFetchData({bool force = false}) async {
    if (SessionStore.getSession(widget.sessionBox) == null) return;
    if (!force &&
        _lastSuccessfulFetch != null &&
        DateTime.now().difference(_lastSuccessfulFetch!) <
            _profileStaleDuration) {
      return;
    }

    final fetchId = ++_profileFetchId;
    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }

    Object? firstError;
    Future<void> runGuarded(Future<void> Function() task) async {
      try {
        await task();
      } catch (e) {
        firstError ??= e;
      }
    }

    await Future.wait([
      runGuarded(() => fetchAccountInfo()),
      runGuarded(() => fetchMovieWatchList(context)),
      runGuarded(() => fetchTvWatchList(context)),
      runGuarded(() => fetchFavoriteMovies(context)),
      runGuarded(() => fetchRatedMovies(context)),
      runGuarded(() => fetchFavoriteSeries(context)),
      runGuarded(() => fetchRatedTv(context)),
    ]);

    if (!mounted || fetchId != _profileFetchId) return;
    setState(() {
      _isLoading = false;
      if (firstError == null) {
        _lastSuccessfulFetch = DateTime.now();
        _loadError = null;
      } else {
        _lastSuccessfulFetch = null;
        _loadError = formatNetworkError(firstError!);
      }
    });
  }

  /// Fetch last-air fields for [series] with a concurrency pool and app-lifetime cache.
  Future<List<Map<String, dynamic>?>> _fetchSerieAirDetailsPooled(
    List<Serie> series,
    String region,
  ) async {
    final results = List<Map<String, dynamic>?>.filled(series.length, null);

    for (var i = 0; i < series.length; i += _detailConcurrency) {
      final end = (i + _detailConcurrency < series.length)
          ? i + _detailConcurrency
          : series.length;
      final chunkIndexes = List.generate(end - i, (k) => i + k);

      await Future.wait(chunkIndexes.map((idx) async {
        final serieId = series[idx].id;
        final cached = _serieAirCache[serieId];
        if (cached != null) {
          results[idx] = cached;
          return;
        }
        try {
          final details =
              await fetchSerieDetails(serieId, region, client: _client);
          final entry = <String, dynamic>{
            'last_air_date': details['last_air_date'],
            'last_episode_to_air': details['last_episode_to_air'],
          };
          _serieAirCache[serieId] = entry;
          results[idx] = entry;
        } catch (_) {
          results[idx] = null;
        }
      }));
    }

    return results;
  }

  List<Serie> _recentEpisodesFromDetails(
    List<Serie> series,
    List<Map<String, dynamic>?> allSerieDetails,
    DateTime today,
  ) {
    final pageRecentEpisodes = <Serie>[];
    for (var i = 0; i < series.length; i++) {
      final serie = series[i];
      final serieDetails = allSerieDetails[i];
      if (serieDetails == null) continue;

      final serieLatestAir = serieDetails['last_air_date'];
      if (serieLatestAir == null) continue;

      final serieLastEpisodeSeasonNumber =
          serieDetails['last_episode_to_air']?['season_number'];
      final serieLastEpisodeEpisodeNumber =
          serieDetails['last_episode_to_air']?['episode_number'];
      final serieLatestAirDate = DateTime.parse(serieLatestAir);

      final difference = today.difference(serieLatestAirDate).inDays;
      if (difference <= 14) {
        pageRecentEpisodes.add(Serie(
          name: serie.name,
          posterPath: serie.posterPath,
          overView: serie.overView,
          id: serie.id,
          score: serie.score,
          lastAirDate: serieLatestAir,
          lastEpisodeSeasonNumber: serieLastEpisodeSeasonNumber,
          lastEpisodeEpisodeNumber: serieLastEpisodeEpisodeNumber,
        ));
      }
    }
    return pageRecentEpisodes;
  }

  Future<void> fetchTvWatchList(BuildContext context) async {
    final session = SessionStore.getSession(widget.sessionBox);
    if (session == null) return;
    final region =
        Provider.of<RegionProvider>(context, listen: false).currentRegion;
    final baseUrl = getBaseUrl(region);

    final currentFetchId = ++_tvWatchListFetchId;

    final response = await _client.get(
      Uri.parse(
        '${baseUrl}account/${session.accountId}/watchlist/tv?api_key=$_apiKey&session_id=${session.sessionId}&page=1',
      ),
    );

    if (response.statusCode == 200) {
      if (currentFetchId != _tvWatchListFetchId || !mounted) return;
      final Map<String, dynamic> decoded = json.decode(response.body);
      final List<dynamic> results = decoded['results'] ?? [];
      final series = results.map(_serieFromJson).toList();
      recentEpisodes.clear();

      setState(() {
        tvWatchList = series;
      });

      final today = DateTime.now();
      final allSerieDetails =
          await _fetchSerieAirDetailsPooled(series, region);

      if (currentFetchId != _tvWatchListFetchId || !mounted) return;

      final pageRecentEpisodes =
          _recentEpisodesFromDetails(series, allSerieDetails, today);

      // Sort recentEpisodes by lastAirDate in descending order (newest first)
      pageRecentEpisodes.sort((a, b) =>
          DateTime.parse(b.lastAirDate!).compareTo(DateTime.parse(a.lastAirDate!)));
      setState(() {
        recentEpisodes = pageRecentEpisodes;
      });

      final int totalPages = decoded['total_pages'] ?? 1;
      if (totalPages > 1) {
        _fetchRemainingTvWatchList(currentFetchId, totalPages, baseUrl,
            session.accountId, session.sessionId, region);
      }
    } else {
      throw Exception('Failed to load TV watchlist (${response.statusCode})');
    }
  }

  Future<List<Serie>> _fetchRemainingSeriePages({
    required int totalPages,
    required String Function(int page) urlForPage,
    required bool Function() isCurrent,
  }) async {
    final extra = <Serie>[];
    for (var start = 2; start <= totalPages; start += _pageConcurrency) {
      if (!isCurrent() || !mounted) return extra;
      final end = start + _pageConcurrency - 1 > totalPages
          ? totalPages
          : start + _pageConcurrency - 1;
      final pages = List.generate(end - start + 1, (i) => start + i);
      final pageResults = await Future.wait(pages.map((page) async {
        try {
          final response = await _client.get(Uri.parse(urlForPage(page)));
          if (response.statusCode != 200) return <Serie>[];
          final results =
              json.decode(response.body)['results'] as List<dynamic>? ?? [];
          return results.map(_serieFromJson).toList();
        } catch (_) {
          return <Serie>[];
        }
      }));
      for (final pageSeries in pageResults) {
        extra.addAll(pageSeries);
      }
    }
    return extra;
  }

  void _fetchRemainingTvWatchList(int fetchId, int totalPages, String baseUrl, String accountId, String sessionData, String region) async {
    final today = DateTime.now();
    final extra = await _fetchRemainingSeriePages(
      totalPages: totalPages,
      urlForPage: (page) =>
          '${baseUrl}account/$accountId/watchlist/tv?api_key=$_apiKey&session_id=$sessionData&page=$page',
      isCurrent: () => fetchId == _tvWatchListFetchId,
    );
    if (extra.isEmpty || fetchId != _tvWatchListFetchId || !mounted) return;

    setState(() {
      tvWatchList.addAll(extra);
    });

    final allSerieDetails = await _fetchSerieAirDetailsPooled(extra, region);
    if (fetchId != _tvWatchListFetchId || !mounted) return;

    final newRecentEpisodes =
        _recentEpisodesFromDetails(extra, allSerieDetails, today);
    if (newRecentEpisodes.isEmpty) return;

    final updatedRecentEpisodes = List<Serie>.from(recentEpisodes)
      ..addAll(newRecentEpisodes);
    updatedRecentEpisodes.sort((a, b) =>
        DateTime.parse(b.lastAirDate!).compareTo(DateTime.parse(a.lastAirDate!)));
    setState(() {
      recentEpisodes = updatedRecentEpisodes;
    });
  }

  Future<void> _fetchSerieCollection({
    required String endpoint,
    required int Function() nextFetchId,
    required bool Function(int id) isCurrent,
    required void Function(List<Serie> firstPage) onFirstPage,
    required void Function(List<Serie> extra) onExtraPages,
  }) async {
    final session = SessionStore.getSession(widget.sessionBox);
    if (session == null) return;
    final region =
        Provider.of<RegionProvider>(context, listen: false).currentRegion;
    final baseUrl = getBaseUrl(region);
    final currentFetchId = nextFetchId();

    String urlForPage(int page) =>
        '${baseUrl}account/${session.accountId}/$endpoint?api_key=$_apiKey&session_id=${session.sessionId}&page=$page';

    final response = await _client.get(Uri.parse(urlForPage(1)));
    if (response.statusCode != 200) {
      throw Exception('Failed to load $endpoint (${response.statusCode})');
    }
    if (!isCurrent(currentFetchId) || !mounted) return;

    final Map<String, dynamic> decoded = json.decode(response.body);
    final List<dynamic> results = decoded['results'] ?? [];
    final series = results.map(_serieFromJson).toList();

    setState(() {
      onFirstPage(series);
    });

    final int totalPages = decoded['total_pages'] ?? 1;
    if (totalPages > 1) {
      final extra = await _fetchRemainingSeriePages(
        totalPages: totalPages,
        urlForPage: urlForPage,
        isCurrent: () => isCurrent(currentFetchId),
      );
      if (extra.isEmpty || !isCurrent(currentFetchId) || !mounted) return;
      setState(() {
        onExtraPages(extra);
      });
    }
  }

  Future<void> fetchFavoriteSeries(BuildContext context) =>
      _fetchSerieCollection(
        endpoint: 'favorite/tv',
        nextFetchId: () => ++_tvFavoritesFetchId,
        isCurrent: (id) => id == _tvFavoritesFetchId,
        onFirstPage: (series) => tvFavorites = series,
        onExtraPages: (extra) => tvFavorites.addAll(extra),
      );

  Future<void> fetchRatedTv(BuildContext context) => _fetchSerieCollection(
        endpoint: 'rated/tv',
        nextFetchId: () => ++_tvRatedFetchId,
        isCurrent: (id) => id == _tvRatedFetchId,
        onFirstPage: (series) => tvRated = series,
        onExtraPages: (extra) => tvRated.addAll(extra),
      );


  void _showLogoutDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        final colorScheme = Theme.of(context).colorScheme;
        final textTheme = Theme.of(context).textTheme;
        final bool isRetro = RetroPixelThemeExtension.isActive(context);
        final double radius = isRetro ? 2.0 : 24.0;

        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(isRetro ? 2.0 : 28.0),
            side: BorderSide(
              color: isRetro
                  ? colorScheme.primary
                  : colorScheme.outlineVariant.withValues(alpha: 0.3),
              width: isRetro ? 2.0 : 1.0,
            ),
          ),
          icon: RetroAdaptiveIcon(
            icon: Icons.logout_rounded,
            pixelAsset: RetroPixelAssets.power,
            color: colorScheme.error,
            size: 32,
          ),
          title: Text(
            'Logout',
            style: textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
          content: Text(
            'Are you sure you want to logout from your account?',
            style: textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          actions: <Widget>[
            OutlinedButton(
              onPressed: () {
                Navigator.of(context).pop();
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: colorScheme.onSurface,
                side: BorderSide(color: colorScheme.outlineVariant),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(radius),
                ),
              ),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(context).pop();
                _logout(context);
              },
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(radius),
                ),
              ),
              child: const Text('Logout'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildActionTile({
    required IconData icon,
    required String pixelAsset,
    required String label,
    required VoidCallback onTap,
    Color? iconColor,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bool isRetro = RetroPixelThemeExtension.isActive(context);

    return Expanded(
      child: ExpressiveInteractiveContainer(
        onTap: onTap,
        borderRadius: isRetro ? 2 : 20,
        pressedBorderRadius: isRetro ? 2 : 26,
        speed: ExpressiveSpeed.fast,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        decoration: RetroPixelThemeExtension.adaptiveDecoration(
          context,
          fallbackRadius: 20,
          color: colorScheme.surfaceContainerHigh,
          fallbackBorderColor: colorScheme.outlineVariant.withValues(alpha: 0.2),
          includeShadow: true,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (iconColor ?? colorScheme.primary).withValues(alpha: 0.12),
                shape: isRetro ? BoxShape.rectangle : BoxShape.circle,
                borderRadius: isRetro ? BorderRadius.circular(2) : null,
                border: isRetro
                    ? Border.all(
                        color: (iconColor ?? colorScheme.primary)
                            .withValues(alpha: 0.5),
                        width: 1.5,
                      )
                    : null,
              ),
              child: RetroAdaptiveIcon(
                icon: icon,
                pixelAsset: pixelAsset,
                color: iconColor ?? colorScheme.primary,
                size: 22,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileHeader() {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final String username = _accountDetails?['username'] ?? 'Mirarr User';
    final bool isRetro = RetroPixelThemeExtension.isActive(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      decoration: BoxDecoration(
        color: colorScheme.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (isRetro)
                const RetroPixelIconFrame(
                  assetPath: RetroPixelAssets.account,
                  spriteSize: 28,
                  padding: 8,
                  selected: true,
                )
              else
                CircleAvatar(
                  radius: 24,
                  backgroundColor: colorScheme.primaryContainer,
                  child: Icon(Icons.person_rounded, color: colorScheme.onPrimaryContainer, size: 26),
                ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Welcome back',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    username,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildActionTile(
                icon: Icons.calendar_month_outlined,
                pixelAsset: RetroPixelAssets.clock,
                label: 'Calendar',
                onTap: () {
                  Navigator.push(
                    context,
                    ExpressivePageRoute(page: const WatchlistCalendarScreen()),
                  );
                },
              ),
              const SizedBox(width: 8),
              _buildActionTile(
                icon: Icons.rss_feed_rounded,
                pixelAsset: RetroPixelAssets.rss,
                label: 'RSS Feed',
                onTap: () {
                  Navigator.push(
                    context,
                    ExpressivePageRoute(page: const RssScreen()),
                  );
                },
              ),
              const SizedBox(width: 8),
              _buildActionTile(
                icon: Icons.settings_outlined,
                pixelAsset: RetroPixelAssets.gear,
                label: 'Settings',
                onTap: () {
                  Navigator.push(
                    context,
                    ExpressivePageRoute(page: const SettingsPage()),
                  );
                },
              ),
              const SizedBox(width: 8),
              _buildActionTile(
                icon: Icons.logout_rounded,
                pixelAsset: RetroPixelAssets.power,
                label: 'Logout',
                iconColor: colorScheme.error,
                onTap: () {
                  _showLogoutDialog(context);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bool isRetro = RetroPixelThemeExtension.isActive(context);

    return Scaffold(
      extendBody: true,
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: colorScheme.surface,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isRetro) ...[
              const RetroPixelSprite(
                assetPath: RetroPixelAssets.account,
                size: 24,
              ),
              const SizedBox(width: 8),
            ],
            Text(
              'Profile',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () => checkInternetAndFetchData(force: true),
        child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: {
            PointerDeviceKind.touch,
            PointerDeviceKind.mouse,
            PointerDeviceKind.trackpad,
          },
        ),

          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            scrollDirection: Axis.vertical,
            padding: EdgeInsets.only(
              bottom: TvFocusModeManager.isTvDevice ? 0.0 : BottomBar.getHeight(context),
            ),
            child: Column(
              children: [
                _buildProfileHeader(),
                if (_isLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: LinearProgressIndicator(),
                  ),
                if (_loadError != null)
                  AsyncErrorRetry(
                    compact: true,
                    message: _loadError!,
                    onRetry: () => checkInternetAndFetchData(force: true),
                  ),
                Card(
                shadowColor: Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(isRetro ? 2 : 20),
                  side: isRetro
                      ? BorderSide(
                          color: RetroPixelThemeExtension.retro.borderColor,
                          width: 2,
                        )
                      : BorderSide.none,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    children: <Widget>[
                      Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(15, 15, 0, 5),
                            child: GestureDetector(
                              onTap: () =>
                                  onTapGridMovie(moviesWatchList, context),
                              child: Row(
                                children: [
                                  Text(
                                    textAlign: TextAlign.left,
                                    'Movie Watch List',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  RetroAdaptiveIcon(
                                    icon: Icons.arrow_forward_ios,
                                    pixelAsset: RetroPixelAssets.arrowRight,
                                    color: colorScheme.primary,
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      Visibility(
                        visible: moviesWatchList.isNotEmpty,
                        child: SizedBox(
                          height: 320, // Set the height for the movie cards
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(
                              dragDevices: {
                                PointerDeviceKind.touch,
                                PointerDeviceKind.mouse,
                                PointerDeviceKind.trackpad,
                              },
                            ),
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              itemCount: moviesWatchList.length,
                              itemBuilder: (context, index) {
                                final movie = moviesWatchList[index];
                                return Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: GestureDetector(
                                    onTap: () => _navigateToMovie(movie.title, movie.id),
                                    child: CustomMovieWidget(
                                      movie: movie,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      Visibility(
                        visible: moviesWatchList.isEmpty,
                        child: Row(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(18.0),
                              child: Text(
                                'No movies in the watchlist yet',
                                style: TextStyle(
                                    color: colorScheme.primary,
                                    fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ),    const SizedBox(
                        height: 10,
                      ),
                      Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(15, 15, 0, 5),
                            child: GestureDetector(
                              onTap: () => onTapGridSerie(recentEpisodes, context),
                              child: Row(
                                children: [
                                  Text(
                                    'Watchlist Recent Episodes',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  RetroAdaptiveIcon(
                                    icon: Icons.arrow_forward_ios,
                                    pixelAsset: RetroPixelAssets.arrowRight,
                                    color: colorScheme.primary,
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Visibility(
                        visible: recentEpisodes.isNotEmpty,
                        child: SizedBox(
                          height: 300, // Set the height for the movie cards
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(
                              dragDevices: {
                                PointerDeviceKind.touch,
                                PointerDeviceKind.mouse,
                                PointerDeviceKind.trackpad,
                              },
                            ),
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              itemCount: recentEpisodes.length,
                              itemBuilder: (context, index) {

                                final serie = recentEpisodes[index];
                                return Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: GestureDetector(
                                    onTap: () => _navigateToSerie(serie.name, serie.id),
                                    child: Stack(
                                      children: [
                                        CustomSeriesWidget(
                                          serie: serie,
                                        ),
                                      Visibility(
                                        visible: serie.lastAirDate != null,
                                        child: Positioned(
                                          top: 50,
                                          left: 10,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: Colors.black.withValues(alpha: 0.7),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              '${serie.lastAirDate}',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),  Visibility(
                                        visible: serie.lastEpisodeSeasonNumber != null && serie.lastEpisodeEpisodeNumber != null,
                                        child: Positioned(
                                          top: 80,
                                          left: 10,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: Colors.black.withValues(alpha: 0.7),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'S${serie.lastEpisodeSeasonNumber}E${serie.lastEpisodeEpisodeNumber}',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                              },
                            ),
                          ),
                        ),
                      ),
                      Visibility(
                        visible: recentEpisodes.isEmpty,
                        child: Row(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(18.0),
                              child: Text(
                                'No series in your watchlist aired in the last 14 days',
                                style: TextStyle(
                                    color: colorScheme.primary,
                                    fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(
                        height: 10,
                      ),
                      Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(15, 15, 0, 5),
                            child: GestureDetector(
                              onTap: () => onTapGridSerie(tvWatchList, context),
                              child: Row(
                                children: [
                                  Text(
                                    'TV Watch List',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  RetroAdaptiveIcon(
                                    icon: Icons.arrow_forward_ios,
                                    pixelAsset: RetroPixelAssets.arrowRight,
                                    color: colorScheme.primary,
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Visibility(
                        visible: tvWatchList.isNotEmpty,
                        child: SizedBox(
                          height: 300, // Set the height for the movie cards
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(
                              dragDevices: {
                                PointerDeviceKind.touch,
                                PointerDeviceKind.mouse,
                                PointerDeviceKind.trackpad,
                              },
                            ),
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              itemCount: tvWatchList.length,
                              itemBuilder: (context, index) {
                                final serie = tvWatchList[index];
                                return Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: GestureDetector(
                                    onTap: () => _navigateToSerie(serie.name, serie.id),
                                    child: CustomSeriesWidget(
                                      serie: serie,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      Visibility(
                        visible: tvWatchList.isEmpty,
                        child: Row(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(18.0),
                              child: Text(
                                'No TV shows in the watchlist yet',
                                style: TextStyle(
                                    color: colorScheme.primary,
                                    fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(15, 15, 0, 5),
                            child: GestureDetector(
                              onTap: () =>
                                   onTapGridMovie(movieFavorites, context),
                              child: Row(
                                children: [
                                  Text(
                                    textAlign: TextAlign.left,
                                    'Favorite Movies',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  RetroAdaptiveIcon(
                                    icon: Icons.arrow_forward_ios,
                                    pixelAsset: RetroPixelAssets.arrowRight,
                                    color: colorScheme.primary,
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      Visibility(
                        visible: movieFavorites.isNotEmpty,
                        child: SizedBox(
                          height: 320,
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(
                              dragDevices: {
                                PointerDeviceKind.touch,
                                PointerDeviceKind.mouse,
                                PointerDeviceKind.trackpad,
                              },
                            ),
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              itemCount: movieFavorites.length,
                              itemBuilder: (context, index) {
                                final movie = movieFavorites[index];
                                return Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: GestureDetector(
                                    onTap: () => _navigateToMovie(movie.title, movie.id),
                                    child: CustomMovieWidget(
                                      movie: movie,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      Visibility(
                        visible: movieFavorites.isEmpty,
                        child: Row(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(18.0),
                              child: Text(
                                'No favorite movies yet',
                                style: TextStyle(
                                    color: colorScheme.primary,
                                    fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(
                        height: 10,
                      ),
                      Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(15, 15, 0, 5),
                            child: GestureDetector(
                              onTap: () => onTapGridSerie(tvFavorites, context),
                              child: Row(
                                children: [
                                  Text(
                                    'Favorite TV Shows',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  RetroAdaptiveIcon(
                                    icon: Icons.arrow_forward_ios,
                                    pixelAsset: RetroPixelAssets.arrowRight,
                                    color: colorScheme.primary,
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Visibility(
                        visible: tvFavorites.isNotEmpty,
                        child: SizedBox(
                          height: 300, // Set the height for the movie cards
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(
                              dragDevices: {
                                PointerDeviceKind.touch,
                                PointerDeviceKind.mouse,
                                PointerDeviceKind.trackpad,
                              },
                            ),
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              itemCount: tvFavorites.length,
                              itemBuilder: (context, index) {
                                final serie = tvFavorites[index];
                                return Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: GestureDetector(
                                    onTap: () => _navigateToSerie(serie.name, serie.id),
                                    child: CustomSeriesWidget(
                                      serie: serie,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      Visibility(
                        visible: tvFavorites.isEmpty,
                        child: Row(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(18.0),
                              child: Text(
                                'No favorite TV shows yet',
                                style: TextStyle(
                                    color: colorScheme.primary,
                                    fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(
                        height: 10,
                      ),
                      Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(15, 15, 0, 5),
                            child: GestureDetector(
                              onTap: () => onTapGridMovie(movieRated, context),
                              child: Row(
                                children: [
                                  Text(
                                    textAlign: TextAlign.left,
                                    'Rated Movies',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  RetroAdaptiveIcon(
                                    icon: Icons.arrow_forward_ios,
                                    pixelAsset: RetroPixelAssets.arrowRight,
                                    color: colorScheme.primary,
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      Visibility(
                        visible: movieRated.isNotEmpty,
                        child: SizedBox(
                          height: 320, // Set the height for the movie cards
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(
                              dragDevices: {
                                PointerDeviceKind.touch,
                                PointerDeviceKind.mouse,
                                PointerDeviceKind.trackpad,
                              },
                            ),
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              itemCount: movieRated.length,
                              itemBuilder: (context, index) {
                                final movie = movieRated[index];
                                return Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: GestureDetector(
                                    onTap: () => _navigateToMovie(movie.title, movie.id),
                                    child: CustomMovieWidget(
                                      movie: movie,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      Visibility(
                        visible: movieRated.isEmpty,
                        child: Row(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(18.0),
                              child: Text(
                                'No rated movies yet',
                                style: TextStyle(
                                    color: colorScheme.primary,
                                    fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(
                        height: 10,
                      ),
                      Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(15, 15, 0, 5),
                            child: GestureDetector(
                              onTap: () => onTapGridSerie(tvRated, context),
                              child: Row(
                                children: [
                                  Text(
                                    'Rated TV Shows',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  RetroAdaptiveIcon(
                                    icon: Icons.arrow_forward_ios,
                                    pixelAsset: RetroPixelAssets.arrowRight,
                                    color: colorScheme.primary,
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Visibility(
                        visible: tvRated.isNotEmpty,
                        child: SizedBox(
                          height: 300, // Set the height for the movie cards
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(
                              dragDevices: {
                                PointerDeviceKind.touch,
                                PointerDeviceKind.mouse,
                                PointerDeviceKind.trackpad,
                              },
                            ),
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              itemCount: tvRated.length,
                              itemBuilder: (context, index) {
                                final serie = tvRated[index];
                                return Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: GestureDetector(
                                    onTap: () => _navigateToSerie(serie.name, serie.id),
                                    child: CustomSeriesWidget(
                                      serie: serie,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      Visibility(
                        visible: tvRated.isEmpty,
                        child: Row(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(18.0),
                              child: Text(
                                'No rated TV shows yet',
                                style: TextStyle(
                                    color: colorScheme.primary,
                                    fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
