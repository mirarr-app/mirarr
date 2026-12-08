@TestOn('vm')
library;

import 'dart:ui' as ui;

import 'package:Mirarr/functions/cloudflare_provider.dart';
import 'package:Mirarr/functions/navigation_provider.dart';
import 'package:Mirarr/functions/regionprovider_class.dart';
import 'package:Mirarr/functions/themeprovider_class.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:Mirarr/services/sync_state_store.dart';
import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:Mirarr/widgets/bottom_bar.dart';
import 'package:Mirarr/widgets/custom_divider.dart';
import 'package:Mirarr/widgets/m3_expressive_rating_bar.dart';
import 'package:Mirarr/widgets/m3_expressive_spinner.dart';
import 'package:Mirarr/widgets/retro_pixel_widgets.dart';
import 'package:Mirarr/widgets/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Retro Pixel Theme & Provider', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('retroPixelTheme exposes RetroPixelThemeExtension and blocky shapes',
        () {
      final theme = AppThemes.retroPixelTheme;
      final ext = theme.extension<RetroPixelThemeExtension>();

      expect(ext, isNotNull);
      expect(ext!.isRetroPixel, isTrue);
      expect(ext.pixelRadius, equals(2.0));
      expect(theme.scaffoldBackgroundColor, equals(const Color(0xFF100E1A)));
      expect(theme.colorScheme.primary, equals(const Color(0xFFFFC83D)));
      expect(theme.colorScheme.secondary, equals(const Color(0xFF3CF2E6)));
      expect(theme.textTheme.bodyMedium?.fontFamily, equals('PixelifySans'));
      expect(theme.textTheme.titleLarge?.fontFamily, equals('PixelifySans'));
    });

    test('Pixelify Sans font asset loads cleanly', () async {
      final fontData =
          await rootBundle.load('assets/fonts/PixelifySans-VariableFont_wght.ttf');
      expect(fontData.lengthInBytes, greaterThan(10000));

      final loader = FontLoader('PixelifySans')
        ..addFont(Future.value(fontData));
      await loader.load();
    });

    test('ThemeProvider persists and restores retro_pixel theme', () async {
      final provider = ThemeProvider(AppThemes.orangeTheme);
      await provider.loadTheme();
      expect(provider.isRetroPixelTheme, isFalse);

      await provider.setTheme(AppThemes.retroPixelTheme);
      expect(provider.isRetroPixelTheme, isTrue);
      expect(provider.currentTheme, equals(AppThemes.retroPixelTheme));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme'), equals('retro_pixel'));

      final reloaded = ThemeProvider(AppThemes.orangeTheme);
      await reloaded.loadTheme();
      expect(reloaded.isRetroPixelTheme, isTrue);
      expect(reloaded.currentTheme, equals(AppThemes.retroPixelTheme));

      await reloaded.setTheme(AppThemes.blueTheme);
      expect(reloaded.isRetroPixelTheme, isFalse);
      expect(prefs.getString('theme'), equals('blue'));
    });

    test('all bundled pixel art sprites load and are 16x16 PNGs', () async {
      const assets = [
        RetroPixelAssets.movies,
        RetroPixelAssets.tv,
        RetroPixelAssets.search,
        RetroPixelAssets.bookshelf,
        RetroPixelAssets.account,
        RetroPixelAssets.arcade,
        RetroPixelAssets.star,
        RetroPixelAssets.heart,
        RetroPixelAssets.gear,
        RetroPixelAssets.hourglass,
        RetroPixelAssets.floppy,
        RetroPixelAssets.popcorn,
        RetroPixelAssets.book,
        RetroPixelAssets.vhs,
        RetroPixelAssets.palette,
        RetroPixelAssets.trophy,
      ];

      for (final path in assets) {
        final data = await rootBundle.load(path);
        expect(data.lengthInBytes, greaterThan(0), reason: 'Empty asset: $path');
        final codec =
            await ui.instantiateImageCodec(data.buffer.asUint8List());
        final frame = await codec.getNextFrame();
        expect(frame.image.width, equals(16), reason: 'Width != 16: $path');
        expect(frame.image.height, equals(16), reason: 'Height != 16: $path');
        frame.image.dispose();
        codec.dispose();
      }
    });
  });

  group('Retro Pixel UI Widgets', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets('SettingsPage displays and selects Retro Pixel theme',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final themeProvider = ThemeProvider(AppThemes.orangeTheme);
      await themeProvider.loadTheme();

      final cloudflareProvider = CloudflareProvider(
        stateStore: SyncStateStore(InMemorySyncStorage()),
        client: ApiClient.custom(
          MockClient((_) async => http.Response('{}', 200)),
        ),
      );
      await cloudflareProvider.loadConfig();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: themeProvider),
            ChangeNotifierProvider(create: (_) => RegionProvider()),
            ChangeNotifierProvider.value(value: cloudflareProvider),
          ],
          child: Consumer<ThemeProvider>(
            builder: (context, tp, _) => MaterialApp(
              theme: tp.currentTheme,
              home: const SettingsPage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final retroTile = find.text('Retro Pixel');
      await tester.ensureVisible(retroTile);
      expect(retroTile, findsOneWidget);
      expect(find.text('16-bit pixel sprites & CRT palette'), findsOneWidget);

      await tester.tap(retroTile);
      await tester.pumpAndSettle();

      expect(themeProvider.isRetroPixelTheme, isTrue);
      // Retro settings header shows pixel gear sprite when active.
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is RetroPixelSprite &&
              w.assetPath == RetroPixelAssets.gear,
        ),
        findsOneWidget,
      );
    });

    testWidgets('BottomBar uses nearest-neighbor pixel sprites in Retro theme',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => NavigationProvider()),
          ],
          child: MaterialApp(
            theme: AppThemes.retroPixelTheme,
            home: const Scaffold(
              bottomNavigationBar: BottomBar(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(RetroPixelSprite), findsNWidgets(5));
      for (final asset in const [
        RetroPixelAssets.movies,
        RetroPixelAssets.tv,
        RetroPixelAssets.search,
        RetroPixelAssets.bookshelf,
        RetroPixelAssets.account,
      ]) {
        expect(
          find.byWidgetPredicate(
            (w) => w is RetroPixelSprite && w.assetPath == asset,
          ),
          findsOneWidget,
        );
      }

      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      expect(images, hasLength(5));
      for (final img in images) {
        expect(img.filterQuality, equals(FilterQuality.none));
      }
    });

    testWidgets('BottomBar keeps Material icons for non-retro themes',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => NavigationProvider()),
          ],
          child: MaterialApp(
            theme: AppThemes.orangeTheme,
            home: const Scaffold(
              bottomNavigationBar: BottomBar(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(RetroPixelSprite), findsNothing);
      expect(find.byIcon(Icons.movie), findsOneWidget);
    });

    testWidgets(
        'Spinner, RatingBar, and CustomDivider adapt when Retro Pixel is active',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemes.retroPixelTheme,
          home: const Scaffold(
            body: Column(
              children: [
                CustomDivider(),
                M3ExpressiveSpinner(size: 32),
                ExpressiveRatingBar(
                  initialRating: 6.0,
                  itemCount: 5,
                  maxRating: 10.0,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byWidgetPredicate(
          (w) =>
              w is RetroPixelSprite &&
              w.assetPath == RetroPixelAssets.hourglass,
        ),
        findsOneWidget,
      );
      // 1 star in score badge + 5 stars in rating row = 6 star sprites
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is RetroPixelSprite && w.assetPath == RetroPixelAssets.star,
        ),
        findsNWidgets(6),
      );
      expect(find.byType(Divider), findsNothing);
    });
  });
}
