import 'dart:convert';

import 'package:Mirarr/functions/get_base_url.dart';
import 'package:Mirarr/functions/regionprovider_class.dart';
import 'package:Mirarr/functions/show_error_dialog.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:Mirarr/services/session_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

String? get _tmdbApiKey => dotenv.env['TMDB_API_KEY'];

const Map<String, String> _jsonHeaders = {
  'Content-Type': 'application/json;charset=utf-8',
};

String _resolveBaseUrl(BuildContext context) {
  final region =
      Provider.of<RegionProvider>(context, listen: false).currentRegion;
  return getBaseUrl(region);
}

/// Updates a TMDB account list (`watchlist` or `favorite`) for a movie or TV show.
Future<bool> updateTmdbAccountList({
  required String mediaType,
  required int mediaId,
  required String listType,
  required bool add,
  required BuildContext context,
  String? accountId,
  String? sessionId,
  ApiClient? client,
}) async {
  final stored = SessionStore.getSession();
  final resolvedAccountId =
      (accountId != null && accountId.isNotEmpty) ? accountId : stored?.accountId;
  final resolvedSessionId =
      (sessionId != null && sessionId.isNotEmpty) ? sessionId : stored?.sessionId;

  if (resolvedAccountId == null || resolvedSessionId == null) {
    if (context.mounted) {
      showErrorDialog('Session Required', 'Please log in to continue.', context);
    }
    return false;
  }

  final baseUrl = _resolveBaseUrl(context);
  final url =
      '${baseUrl}account/$resolvedAccountId/$listType?api_key=$_tmdbApiKey&session_id=$resolvedSessionId';
  final body = <String, dynamic>{
    'media_type': mediaType,
    'media_id': mediaId,
    listType: add,
  };

  final activeClient = client ?? apiClient;
  final expectedStatus = add ? 201 : 200;
  final noun = mediaType == 'movie' ? 'movie' : 'serie';
  final listLabel = listType == 'watchlist' ? 'watchlist' : 'favorites';
  final actionLabel = add ? 'add $noun to' : 'remove $noun from';

  try {
    final http.Response response = await activeClient.post(
      Uri.parse(url),
      headers: _jsonHeaders,
      body: jsonEncode(body),
    );
    if (response.statusCode == expectedStatus ||
        response.statusCode == 200 ||
        response.statusCode == 201) {
      if (kDebugMode) {
        debugPrint('TMDB $listType updated for $mediaType/$mediaId (add=$add)');
      }
      return true;
    }
    if (context.mounted) {
      showErrorDialog('Error', 'Failed to $actionLabel $listLabel', context);
    }
    return false;
  } catch (error) {
    if (context.mounted) {
      showErrorDialog('Error', error.toString(), context);
    }
    return false;
  }
}

/// Submits a TMDB rating for a movie or TV show.
Future<bool> submitTmdbRating({
  required String mediaType,
  required int mediaId,
  required double value,
  required BuildContext context,
  String? sessionId,
  ApiClient? client,
}) async {
  final resolvedSessionId = (sessionId != null && sessionId.isNotEmpty)
      ? sessionId
      : SessionStore.getSessionId();

  if (resolvedSessionId == null) {
    if (context.mounted) {
      showErrorDialog('Session Required', 'Please log in to continue.', context);
    }
    return false;
  }

  final baseUrl = _resolveBaseUrl(context);
  final url =
      '$baseUrl$mediaType/$mediaId/rating?api_key=$_tmdbApiKey&session_id=$resolvedSessionId';
  final activeClient = client ?? apiClient;

  try {
    final http.Response response = await activeClient.post(
      Uri.parse(url),
      headers: _jsonHeaders,
      body: jsonEncode({'value': value}),
    );
    if (response.statusCode == 201 || response.statusCode == 200) {
      if (kDebugMode) {
        debugPrint('Rating added for $mediaType/$mediaId');
      }
      return true;
    }
    if (context.mounted) {
      showErrorDialog('Error', 'Failed to add rating for $mediaId', context);
    }
    return false;
  } catch (error) {
    if (context.mounted) {
      showErrorDialog('Error', error.toString(), context);
    }
    return false;
  }
}

/// Removes a TMDB rating for a movie or TV show.
Future<bool> deleteTmdbRating({
  required String mediaType,
  required int mediaId,
  required BuildContext context,
  String? sessionId,
  ApiClient? client,
}) async {
  final resolvedSessionId = (sessionId != null && sessionId.isNotEmpty)
      ? sessionId
      : SessionStore.getSessionId();

  if (resolvedSessionId == null) {
    if (context.mounted) {
      showErrorDialog('Session Required', 'Please log in to continue.', context);
    }
    return false;
  }

  final baseUrl = _resolveBaseUrl(context);
  final url =
      '$baseUrl$mediaType/$mediaId/rating?api_key=$_tmdbApiKey&session_id=$resolvedSessionId';
  final activeClient = client ?? apiClient;

  try {
    final http.Response response = await activeClient.delete(
      Uri.parse(url),
      headers: _jsonHeaders,
    );
    if (response.statusCode == 200) {
      if (kDebugMode) {
        debugPrint('Rating removed for $mediaType/$mediaId');
      }
      return true;
    }
    if (context.mounted) {
      showErrorDialog('Error', 'Failed to remove rating for $mediaId', context);
    }
    return false;
  } catch (error) {
    if (context.mounted) {
      showErrorDialog('Error', error.toString(), context);
    }
    return false;
  }
}
