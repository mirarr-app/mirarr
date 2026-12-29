@TestOn('vm')
library;

import 'package:Mirarr/moviesPage/UI/iran_movie_watch_page.dart';
import 'package:Mirarr/moviesPage/functions/f2m_parser.dart';
import 'package:Mirarr/moviesPage/functions/moviejavan_service.dart';
import 'package:Mirarr/moviesPage/functions/watch_links.dart';
import 'package:Mirarr/seriesPage/UI/iran_series_f2m_page.dart';
import 'package:Mirarr/widgets/iran_watch_components.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Iran watch components', () {
    testWidgets('IranF2MItemCard uses compact wrapping pills instead of full-width bars',
        (WidgetTester tester) async {
      String? launchedUrl;
      String? copiedUrl;

      const item = F2MDownloadItem(
        title: '1080p BluRay x265',
        quality: '1080p',
        encoder: 'PSA',
        size: '1.8 GB',
        extraTags: ['Soft Subbed'],
        links: [
          F2MLink(label: 'Direct Link', url: 'https://example.com/1080p.mkv'),
          F2MLink(label: 'Backup', url: 'https://backup.example.com/1080p.mkv'),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 720,
                child: IranF2MItemCard(
                  item: item,
                  accentColor: Colors.orange,
                  onLaunchUrl: (url) => launchedUrl = url,
                  onCopyUrl: (url) => copiedUrl = url,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('1080p'), findsOneWidget);
      expect(find.text('1.8 GB'), findsOneWidget);
      expect(find.text('PSA'), findsOneWidget);
      expect(find.text('Soft Subbed'), findsOneWidget);

      final pills = find.byType(IranDownloadLinkPill);
      expect(pills, findsNWidgets(2));
      // Compact pills stay sized to content rather than stretching across the 720px card.
      expect(tester.getSize(pills.first).width, lessThan(300));
      expect(tester.getSize(pills.last).width, lessThan(300));

      await tester.tap(find.text('Direct Link'));
      expect(launchedUrl, 'https://example.com/1080p.mkv');

      await tester.tap(find.byTooltip('Copy Link').last);
      expect(copiedUrl, 'https://backup.example.com/1080p.mkv');
    });

    testWidgets('IranDirectDownloadCard renders metadata and compact action pills',
        (WidgetTester tester) async {
      var downloaded = false;
      var copied = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 720,
              child: IranDirectDownloadCard(
                fileName: 'Movie.2024.720p.x265.mkv',
                server: 'Berlin',
                size: '950 MB',
                qualitySource: 'Movie.2024.720p.x265.mkv',
                mayCensorContent: true,
                accentColor: Colors.orange,
                onDownload: () => downloaded = true,
                onCopy: () => copied = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('720p'), findsOneWidget);
      expect(find.text('x265'), findsOneWidget);
      expect(find.text('Berlin'), findsOneWidget);
      expect(find.text('950 MB'), findsOneWidget);
      expect(find.text('May Contain Censors'), findsOneWidget);

      final downloadBtn = find.widgetWithText(FilledButton, 'Download');
      expect(downloadBtn, findsOneWidget);
      expect(tester.getSize(downloadBtn).width, lessThan(200));

      await tester.tap(find.text('Copy'));
      expect(copied, isTrue);

      await tester.tap(find.text('Download'));
      expect(downloaded, isTrue);
    });
  });

  group('IranMovieWatchPage', () {
    testWidgets('renders sections and filters direct downloads by server',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: IranMovieWatchPage(
            movieId: 100,
            movieTitle: 'Interstellar',
            releaseDate: '2014-11-07',
            imdbId: 'tt0816692',
            f2mLoader: (_) async => const [
              F2MSeasonGroup(
                seasonName: '',
                items: [
                  F2MDownloadItem(
                    title: '1080p x265',
                    quality: '1080p',
                    encoder: 'PaHe',
                    size: '2.1 GB',
                    extraTags: ['Dual Audio'],
                    links: [
                      F2MLink(label: 'Direct Link', url: 'https://f2m.test/1080'),
                    ],
                  ),
                ],
              ),
            ],
            directLoader: (_, __, ___) async => [
              DownloadItem(
                fileName: 'Interstellar.2014.1080p.mkv',
                url: 'https://berlin.test/1',
                size: '2.0 GB',
                server: 'Berlin',
              ),
              DownloadItem(
                fileName: 'Interstellar.2014.720p.mkv',
                url: 'https://tokyo.test/2',
                size: '1.1 GB',
                server: 'Tokyo',
              ),
            ],
            movieJavanLoader: (_, __, ___) async => const [
              MovieJavanMovieLink(
                quality: '1080p',
                hint: 'Persian Dubbed',
                url: 'https://mj.test/1080',
                size: '1.80 GB',
              ),
            ],
            watchOptionsLoader: () async => {
              'VidSrc': {'url': 'https://vidsrc.test/{movieId}', 'hasSubs': true},
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('F2M Downloads'), findsOneWidget);
      expect(find.text('Direct Server Downloads'), findsOneWidget);
      expect(find.text('MovieJavan Downloads'), findsOneWidget);

      expect(find.text('Interstellar.2014.1080p.mkv'), findsOneWidget);
      expect(find.text('Interstellar.2014.720p.mkv'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Interstellar (1080p - Persian Dubbed)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Interstellar (1080p - Persian Dubbed)'), findsOneWidget);
      expect(find.text('1.80 GB'), findsOneWidget);

      // Filter to Tokyo server only.
      await tester.scrollUntilVisible(
        find.widgetWithText(ChoiceChip, 'Tokyo'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Tokyo'));
      await tester.pumpAndSettle();

      expect(find.text('Interstellar.2014.1080p.mkv'), findsNothing);
      expect(find.text('Interstellar.2014.720p.mkv'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Streaming Watch Options'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Streaming Watch Options'), findsOneWidget);
      expect(find.text('VidSrc'), findsOneWidget);
    });

    testWidgets('shows empty state with Try Again when no sources exist',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: IranMovieWatchPage(
            movieId: 100,
            movieTitle: 'Unknown Movie',
            releaseDate: '2025-01-01',
            imdbId: 'tt0000001',
            f2mLoader: (_) async => const [],
            directLoader: (_, __, ___) async => const [],
            movieJavanLoader: (_, __, ___) async => const [],
            watchOptionsLoader: () async => const {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Options Available'), findsOneWidget);
      expect(find.text('Try Again'), findsOneWidget);
    });
  });

  group('IranSeriesF2MPage', () {
    testWidgets('shows season filter for multiple seasons and expands single season',
        (WidgetTester tester) async {
      const groups = [
        F2MSeasonGroup(
          seasonName: 'Season 1',
          items: [
            F2MDownloadItem(
              title: 'S01 1080p',
              quality: '1080p',
              encoder: 'GalaxyTV',
              size: '450 MB',
              extraTags: [],
              links: [F2MLink(label: 'Episode Folder', url: 'https://f2m.test/s1')],
            ),
          ],
        ),
        F2MSeasonGroup(
          seasonName: 'Season 2',
          items: [
            F2MDownloadItem(
              title: 'S02 720p',
              quality: '720p',
              encoder: 'PSA',
              size: '250 MB',
              extraTags: [],
              links: [F2MLink(label: 'Episode Folder', url: 'https://f2m.test/s2')],
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        const MaterialApp(
          home: IranSeriesF2MPage(
            serieId: 200,
            serieName: 'Severance',
            imdbId: 'tt11280740',
            f2mGroups: groups,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('season_filter_dropdown_header')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('bottom_spacing')), findsOneWidget);
      expect(find.text('Season 1'), findsAtLeastNWidgets(1));
      expect(find.text('Season 2'), findsAtLeastNWidgets(1));
    });

    testWidgets('uses dropdown filter on narrow mobile screen (400x800)',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const groups = [
        F2MSeasonGroup(
          seasonName: 'Season 1',
          items: [
            F2MDownloadItem(
              title: 'S01 1080p',
              quality: '1080p',
              encoder: 'GalaxyTV',
              size: '450 MB',
              extraTags: [],
              links: [F2MLink(label: 'Episode Folder', url: 'https://f2m.test/s1')],
            ),
          ],
        ),
        F2MSeasonGroup(
          seasonName: 'Season 2',
          items: [
            F2MDownloadItem(
              title: 'S02 720p',
              quality: '720p',
              encoder: 'PSA',
              size: '250 MB',
              extraTags: [],
              links: [F2MLink(label: 'Episode Folder', url: 'https://f2m.test/s2')],
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        const MaterialApp(
          home: IranSeriesF2MPage(
            serieId: 200,
            serieName: 'Severance',
            imdbId: 'tt11280740',
            f2mGroups: groups,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DropdownButton<String>), findsOneWidget);
    });

    testWidgets('uses side-by-side desktop sidebar and multi-column grid at 1920x1080',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const groups = [
        F2MSeasonGroup(
          seasonName: 'Season 1',
          items: [
            F2MDownloadItem(
              title: 'S01 1080p',
              quality: '1080p',
              encoder: 'GalaxyTV',
              size: '450 MB',
              extraTags: [],
              links: [F2MLink(label: 'Episode Folder', url: 'https://f2m.test/s1-1080')],
            ),
            F2MDownloadItem(
              title: 'S01 720p',
              quality: '720p',
              encoder: 'PSA',
              size: '250 MB',
              extraTags: [],
              links: [F2MLink(label: 'Episode Folder', url: 'https://f2m.test/s1-720')],
            ),
          ],
        ),
        F2MSeasonGroup(
          seasonName: 'Season 2',
          items: [
            F2MDownloadItem(
              title: 'S02 1080p',
              quality: '1080p',
              encoder: 'PSA',
              size: '480 MB',
              extraTags: [],
              links: [F2MLink(label: 'Episode Folder', url: 'https://f2m.test/s2-1080')],
            ),
          ],
        ),
      ];

      await tester.pumpWidget(
        const MaterialApp(
          home: IranSeriesF2MPage(
            serieId: 200,
            serieName: 'Severance',
            imdbId: 'tt11280740',
            f2mGroups: groups,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final sidebarRect = tester.getRect(
          find.byKey(const ValueKey('season_filter_dropdown_header')));
      expect(sidebarRect.left, lessThan(40));

      // First season auto-expands on desktop and lays out its 2 cards side-by-side.
      final card1Rect = tester.getRect(find.text('S01 1080p'));
      final card2Rect = tester.getRect(find.text('S01 720p'));
      expect(card1Rect.left, greaterThan(sidebarRect.right));
      expect(card2Rect.left, greaterThan(card1Rect.right));

      // Filter to Season 2 via sidebar.
      await tester.tap(find.text('Season 2').first);
      await tester.pumpAndSettle();
      expect(find.text('S02 1080p'), findsOneWidget);
    });
    testWidgets('shows MovieJavan seasons even when F2M is empty',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: IranSeriesF2MPage(
            serieId: 200,
            serieName: 'Severance',
            imdbId: 'tt11280740',
            releaseYear: '2022',
            f2mGroups: const [],
            f2mLoader: (_) async => const [],
            movieJavanLoader: (_, __, ___) async => const [
              MovieJavanSeason(
                name: 'Season 1',
                seasonNumber: 1,
                episodes: [
                  MovieJavanEpisode(
                    name: 'Episode 1',
                    order: 1,
                    url: 'https://mj.test/s1e1.mp4',
                    size: '512 MB',
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MovieJavan Downloads'), findsOneWidget);
      expect(find.text('Episode 1'), findsOneWidget);
      expect(find.text('512 MB'), findsOneWidget);
      expect(find.text('No F2M Downloads Available'), findsNothing);
    });
  });

  group('IranMovieWatchPage desktop 16:9 layout', () {
    testWidgets('uses split pane and multi-column cards across full 1920x1080 width',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: IranMovieWatchPage(
            movieId: 100,
            movieTitle: 'Interstellar',
            releaseDate: '2014-11-07',
            imdbId: 'tt0816692',
            f2mLoader: (_) async => const [],
            directLoader: (_, __, ___) async => [
              DownloadItem(
                fileName: 'Interstellar.2014.1080p.mkv',
                url: 'https://berlin.test/1',
                size: '2.0 GB',
                server: 'Berlin',
              ),
              DownloadItem(
                fileName: 'Interstellar.2014.720p.mkv',
                url: 'https://tokyo.test/2',
                size: '1.1 GB',
                server: 'Tokyo',
              ),
            ],
            movieJavanLoader: (_, __, ___) async => const [],
            watchOptionsLoader: () async => {
              'VidSrc': {'url': 'https://vidsrc.test/{movieId}', 'hasSubs': true},
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final card1Rect =
          tester.getRect(find.text('Interstellar.2014.1080p.mkv'));
      final card2Rect =
          tester.getRect(find.text('Interstellar.2014.720p.mkv'));
      final watchHeaderRect =
          tester.getRect(find.text('Streaming Watch Options'));

      // Direct download cards sit side-by-side in left pane; watch options sit in right sidebar.
      expect(card1Rect.left, lessThan(200));
      expect(card2Rect.left, greaterThan(card1Rect.right));
      expect(watchHeaderRect.left, greaterThan(1400));
    });
  });
}
