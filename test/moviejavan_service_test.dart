@TestOn('vm')
library;

import 'dart:convert';

import 'package:Mirarr/moviesPage/functions/moviejavan_service.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _jsonResponse(Object body, {int statusCode = 200}) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  setUp(() {
    clearMovieJavanCache();
  });

  group('buildMovieJavanUri', () {
    test('decodes base64 endpoint and key directly without proxy', () {
      final uri = buildMovieJavanUri('search', extra: 'q=Interstellar');
      final raw = uri.toString();

      expect(uri.scheme, 'https');
      expect(uri.host, 'winappserver.com');
      expect(uri.path, '/playstore/api/search');
      expect(raw, contains('api_secret_key=1661e8b60126d9f9'));
      expect(raw, contains('version=4.5.0'));
      expect(raw, contains('sp=1'));
      expect(raw, contains('country=IR'));
      expect(raw, contains('&&q=Interstellar'));
    });
  });

  group('extractMovieJavanMovieLinks', () {
    test('filters trailers, deduplicates URLs, extracts quality/hint, and formats size', () {
      final detail = <String, dynamic>{
        'download_links': [
          {
            'label': 'دانلود با کیفیت 1080p دوبله فارسی',
            'download_url': 'https://cdn.example.com/movie-1080.mp4?sig=1',
            'file_size': '1536',
          },
          {
            // Duplicate URL should be skipped.
            'label': '1080p MovieJavan',
            'download_url': 'https://cdn.example.com/movie-1080.mp4?sig=1',
            'file_size': '1536',
          },
          {
            'label': '720p زیرنویس چسبیده',
            'file_url': 'https://cdn.example.com/movie-720.mp4?sig=2',
            'file_size': '850.4 MB',
          },
          {
            'label': 'تیزر فیلم',
            'download_url': 'https://cdn.example.com/teaser.mp4',
            'file_size': '20',
          },
          {
            'label': '480p',
            'download_url': 'https://cdn.example.com/teaser/preview.mp4',
            'file_size': '15',
          },
          {
            'label': 'Invalid URL',
            'download_url': 'ftp://cdn.example.com/movie.mp4',
            'file_size': '500',
          },
        ],
      };

      final links = extractMovieJavanMovieLinks(detail);
      expect(links, hasLength(2));

      expect(links[0].quality, '1080p');
      expect(links[0].hint, 'Persian Dubbed');
      expect(links[0].size, '1.50 GB');
      expect(links[0].url, 'https://cdn.example.com/movie-1080.mp4?sig=1');
      expect(
        links[0].displayTitle('Interstellar'),
        'Interstellar (1080p - Persian Dubbed)',
      );

      expect(links[1].quality, '720p');
      expect(links[1].hint, 'Soft Subbed');
      expect(links[1].size, '850 MB');
      expect(links[1].url, 'https://cdn.example.com/movie-720.mp4?sig=2');
    });

    test('falls back to videos list when download_links is empty', () {
      final links = extractMovieJavanMovieLinks({
        'download_links': [],
        'videos': [
          {
            'label': '2160p',
            'file_url': 'https://cdn.example.com/4k.mkv',
            'file_size': '4096',
          },
        ],
      });

      expect(links, hasLength(1));
      expect(links.first.quality, '2160p');
      expect(links.first.size, '4.00 GB');
    });
  });

  group('extractMovieJavanSeasons & findMovieJavanEpisode', () {
    test('normalizes Persian season/episode names, sorts by order, and finds episode', () {
      final seasons = extractMovieJavanSeasons({
        'season': [
          {
            'seasons_name': 'فصل ۲',
            'episodes': [
              {
                'episodes_name': 'قسمت ۲',
                'order': '2',
                'file_url': 'https://cdn.example.com/s2e2.mp4',
                'file_size': '420',
              },
              {
                'episodes_name': 'قسمت ۱',
                'order': '1',
                'download_url': 'https://cdn.example.com/s2e1.mp4',
                'file_size': '1024',
              },
            ],
          },
          {
            'seasons_name': 'فصل اول',
            'episodes': [
              {
                'episodes_name': '1',
                'order': '1',
                'file_url': 'https://cdn.example.com/s1e1.mp4',
                'file_size': '350',
              },
            ],
          },
        ],
      });

      expect(seasons, hasLength(2));
      expect(seasons[0].seasonNumber, 2);
      expect(seasons[0].name, 'Season 2');
      expect(seasons[0].episodes.map((e) => e.order), [1, 2]);
      expect(seasons[0].episodes[0].name, 'Episode 1');
      expect(seasons[0].episodes[0].size, '1.00 GB');
      expect(seasons[0].episodes[1].name, 'Episode 2');
      expect(seasons[0].episodes[1].size, '420 MB');

      expect(seasons[1].seasonNumber, 1);
      expect(seasons[1].episodes.first.name, 'Episode 1');

      final found = findMovieJavanEpisode(seasons, 2, 2);
      expect(found?.url, 'https://cdn.example.com/s2e2.mp4');
      expect(findMovieJavanEpisode(seasons, 3, 1), isNull);
    });
  });

  group('findMovieJavanDetail & fetch helpers', () {
    test('ranks candidates and matches exact IMDb ID', () async {
      final requested = <Uri>[];
      final client = ApiClient.custom(
        MockClient((request) async {
          requested.add(request.url);
          if (request.url.path.endsWith('/search')) {
            return _jsonResponse({
              'movie': [
                {
                  'videos_id': 'wrong-year',
                  'title': 'Interstellar',
                  'release': '2001',
                },
                {
                  'videos_id': 'right-id',
                  'title': 'Interstellar',
                  'release': '2014-11-07',
                },
              ],
            });
          }
          final id = request.url.queryParameters['id'];
          if (id == 'right-id') {
            return _jsonResponse({
              'title': 'Interstellar',
              'release': '2014',
              'imdbid': 'tt0816692',
              'download_links': [
                {
                  'label': '1080p',
                  'download_url': 'https://cdn.example.com/interstellar.mp4',
                  'file_size': '2048',
                },
              ],
            });
          }
          return _jsonResponse({'imdbid': 'tt9999999'});
        }),
      );

      final links = await fetchMovieJavanMovieDownloads(
        title: 'Interstellar',
        year: '2014',
        imdbId: 'tt0816692',
        client: client,
      );

      expect(requested.length, 2);
      expect(requested[1].toString(), contains('id=right-id'));
      expect(links, hasLength(1));
      expect(links.first.url, 'https://cdn.example.com/interstellar.mp4');
      expect(links.first.size, '2.00 GB');
    });

    test('falls back to exact normalized title + year when IMDb ID missing', () async {
      final client = ApiClient.custom(
        MockClient((request) async {
          if (request.url.path.endsWith('/search')) {
            return _jsonResponse({
              'tvseries': [
                {
                  'videos_id': 's-1',
                  'title': 'Severance',
                  'release': '2022',
                },
              ],
            });
          }
          return _jsonResponse({
            'title': 'Severance',
            'release': '2022-02-18',
            'imdbid': '',
            'season': [
              {
                'seasons_name': 'Season 1',
                'episodes': [
                  {
                    'episodes_name': '1',
                    'order': 1,
                    'file_url': 'https://cdn.example.com/sev-s1e1.mp4',
                    'file_size': '512',
                  },
                ],
              },
            ],
          });
        }),
      );

      final seasons = await fetchMovieJavanSeriesDownloads(
        title: 'Severance',
        year: '2022',
        imdbId: 'tt11280740',
        client: client,
      );

      expect(seasons, hasLength(1));
      expect(seasons.first.episodes.first.url,
          'https://cdn.example.com/sev-s1e1.mp4');
    });

    test('fails gracefully returning empty list on network errors', () async {
      final client = ApiClient.custom(
        MockClient((_) async => http.Response('boom', 500)),
      );

      final links = await fetchMovieJavanMovieDownloads(
        title: 'Interstellar',
        year: '2014',
        imdbId: 'tt0816692',
        client: client,
      );
      expect(links, isEmpty);
    });
  });
}
