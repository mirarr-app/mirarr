import 'package:Mirarr/functions/regionprovider_class.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('isIranTimeZone', () {
    test('returns true for UTC+03:30 offset', () {
      expect(
        isIranTimeZone((offset: const Duration(hours: 3, minutes: 30), name: 'IRST')),
        isTrue,
      );
      expect(
        isIranTimeZone((offset: const Duration(hours: 3, minutes: 30), name: '+0330')),
        isTrue,
      );
    });

    test('returns true for Iran time zone names', () {
      expect(
        isIranTimeZone((offset: const Duration(hours: 4, minutes: 30), name: 'IRDT')),
        isTrue,
      );
      expect(
        isIranTimeZone((offset: Duration.zero, name: 'Asia/Tehran')),
        isTrue,
      );
      expect(
        isIranTimeZone((offset: Duration.zero, name: 'Iran Standard Time')),
        isTrue,
      );
    });

    test('returns false for non-Iran time zones', () {
      expect(
        isIranTimeZone((offset: Duration.zero, name: 'UTC')),
        isFalse,
      );
      expect(
        isIranTimeZone((offset: const Duration(hours: 4, minutes: 30), name: 'AFT')),
        isFalse,
      );
      expect(
        isIranTimeZone((offset: const Duration(hours: 3), name: 'MSK')),
        isFalse,
      );
    });
  });

  group('RegionProvider', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('defaults to auto and resolves to iran in Tehran time zone', () async {
      final provider = RegionProvider(
        Region.auto,
        () => (offset: const Duration(hours: 3, minutes: 30), name: 'IRST'),
      );
      await provider.loadRegion();

      expect(provider.selectedRegion, Region.auto);
      expect(provider.currentRegion, Region.iran);
    });

    test('defaults to auto and resolves to worldwide outside Iran time zone', () async {
      final provider = RegionProvider(
        Region.auto,
        () => (offset: const Duration(hours: 1), name: 'CET'),
      );
      await provider.loadRegion();

      expect(provider.selectedRegion, Region.auto);
      expect(provider.currentRegion, Region.worldwide);
    });

    test('manual selection overrides time zone and persists', () async {
      var notifyCount = 0;
      final provider = RegionProvider(
        Region.auto,
        () => (offset: const Duration(hours: 3, minutes: 30), name: 'IRST'),
      )..addListener(() => notifyCount++);

      await provider.loadRegion();
      expect(provider.currentRegion, Region.iran);

      await provider.setRegion(Region.worldwide);
      expect(provider.selectedRegion, Region.worldwide);
      expect(provider.currentRegion, Region.worldwide);
      expect(notifyCount, 1);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('region'), Region.worldwide);

      // Switching back to auto re-evaluates from time zone.
      await provider.setRegion(Region.auto);
      expect(provider.selectedRegion, Region.auto);
      expect(provider.currentRegion, Region.iran);
      expect(prefs.getString('region'), Region.auto);
      expect(notifyCount, 2);
    });

    test('respects saved manual preference on loadRegion', () async {
      SharedPreferences.setMockInitialValues({'region': Region.worldwide});
      final provider = RegionProvider(
        Region.auto,
        () => (offset: const Duration(hours: 3, minutes: 30), name: 'IRST'),
      );

      await provider.loadRegion();

      expect(provider.selectedRegion, Region.worldwide);
      expect(provider.currentRegion, Region.worldwide);
    });
  });
}
