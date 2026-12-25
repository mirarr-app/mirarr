import 'dart:convert';
import 'package:Mirarr/functions/get_base_url.dart';
import 'package:Mirarr/seriesPage/models/serie.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:Mirarr/services/api_client.dart';

String? get _apiKey => dotenv.env['TMDB_API_KEY'];

class Genre {
  final int id;
  final String name;

  Genre({required this.id, required this.name});
}

List<Genre> _parseGenres(String responseBody) {
  final List<Genre> genres = [];
  final List<dynamic> results = json.decode(responseBody)['genres'];
  for (var result in results) {
    final genre = Genre(
      name: result['name'] ?? '',
      id: result['id'],
    );
    genres.add(genre);
  }
  return genres;
}

Future<List<Genre>> fetchGenres(String region, {ApiClient? client}) async {
  final baseUrl = getBaseUrl(region);
  final activeClient = client ?? apiClient;
  final response = await activeClient.get(
    Uri.parse('${baseUrl}genre/tv/list?api_key=$_apiKey'),
  );

  if (response.statusCode == 200) {
    return _parseGenres(response.body);
  } else {
    throw Exception('Failed to load genres');
  }
}

List<Serie> _parseSeries(String responseBody) {
  final List<Serie> series = [];
  final List<dynamic> results = json.decode(responseBody)['results'];
  for (var result in results) {
    final serie = Serie(
      name: result['name'] ?? '',
      posterPath: result['poster_path'] ?? '',
      overView: result['overview'] ?? '',
      id: result['id'],
      score: (result['vote_average'] as num?)?.toDouble(),
    );
    series.add(serie);
  }
  return series;
}

Future<List<Serie>> fetchSeriesByGenre(int genreId, String region,
    {ApiClient? client}) async {
  final baseUrl = getBaseUrl(region);
  final activeClient = client ?? apiClient;
  final response = await activeClient.get(
    Uri.parse('${baseUrl}discover/tv?api_key=$_apiKey&with_genres=$genreId'),
  );

  if (response.statusCode == 200) {
    return _parseSeries(response.body);
  } else {
    throw Exception('Failed to load movies by genre');
  }
}
