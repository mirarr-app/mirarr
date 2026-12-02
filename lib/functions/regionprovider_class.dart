import 'package:Mirarr/moviesPage/functions/check_availability.dart';
import 'package:Mirarr/seriesPage/function/seasons_api_cache.dart';
import 'package:flutter/material.dart';

import 'package:shared_preferences/shared_preferences.dart';

typedef TimeZoneInfo = ({Duration offset, String name});

TimeZoneInfo _defaultTimeZoneInfo() {
  final now = DateTime.now();
  return (offset: now.timeZoneOffset, name: now.timeZoneName);
}

/// Returns whether [tz] (or the current device time zone) represents Tehran, Iran.
bool isIranTimeZone([TimeZoneInfo? tz]) {
  final info = tz ?? _defaultTimeZoneInfo();
  // Asia/Tehran is the only time zone at UTC+03:30 (year-round since DST ended in 2022).
  if (info.offset == const Duration(hours: 3, minutes: 30)) {
    return true;
  }
  final normalized = info.name.trim().toLowerCase();
  return normalized == 'irst' ||
      normalized == 'irdt' ||
      normalized == 'asia/tehran' ||
      normalized == 'iran standard time' ||
      normalized == 'iran daylight time';
}

class RegionProvider extends ChangeNotifier {
  static const String _regionPrefKey = 'region';

  final TimeZoneInfo Function() _timeZoneProvider;
  late String _selectedRegion;
  late String _currentRegion;
  SharedPreferences? _prefs;

  RegionProvider([
    String initialSelection = Region.auto,
    TimeZoneInfo Function()? timeZoneProvider,
  ]) : _timeZoneProvider = timeZoneProvider ?? _defaultTimeZoneInfo {
    _selectedRegion = _normalizeSelection(initialSelection);
    _currentRegion = _resolveRegion(_selectedRegion);
    loadRegion();
  }

  /// Effective region ('iran' or 'worldwide') used by API callers and UI.
  String get currentRegion => _currentRegion;

  /// Saved user preference ('auto', 'iran', or 'worldwide').
  String get selectedRegion => _selectedRegion;

  String _normalizeSelection(String? region) {
    switch (region) {
      case Region.iran:
        return Region.iran;
      case Region.worldwide:
        return Region.worldwide;
      case Region.auto:
      default:
        return Region.auto;
    }
  }

  String _resolveRegion(String selection) {
    switch (selection) {
      case Region.iran:
        return Region.iran;
      case Region.worldwide:
        return Region.worldwide;
      case Region.auto:
      default:
        return isIranTimeZone(_timeZoneProvider())
            ? Region.iran
            : Region.worldwide;
    }
  }

  Future<void> setRegion(String region) async {
    final nextSelection = _normalizeSelection(region);
    final nextRegion = _resolveRegion(nextSelection);
    final selectionChanged = _selectedRegion != nextSelection;
    final regionChanged = _currentRegion != nextRegion;
    if (!selectionChanged && !regionChanged) return;

    _selectedRegion = nextSelection;
    _currentRegion = nextRegion;
    if (regionChanged) {
      clearAvailabilityCache();
      clearSeasonsApiCache();
    }
    notifyListeners();
    await _saveRegion();
  }

  Future<void> loadRegion() async {
    _prefs = await SharedPreferences.getInstance();
    final saved = _prefs?.getString(_regionPrefKey);
    final nextSelection = _normalizeSelection(saved);
    final nextRegion = _resolveRegion(nextSelection);

    final selectionChanged = _selectedRegion != nextSelection;
    final regionChanged = _currentRegion != nextRegion;
    _selectedRegion = nextSelection;
    _currentRegion = nextRegion;

    if (regionChanged) {
      clearAvailabilityCache();
      clearSeasonsApiCache();
    }
    if (selectionChanged || regionChanged) {
      notifyListeners();
    }
  }

  Future<void> _saveRegion() async {
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setString(_regionPrefKey, _selectedRegion);
  }
}

class Region {
  static const String auto = 'auto';
  static const String iran = 'iran';
  static const String worldwide = 'worldwide';
}
