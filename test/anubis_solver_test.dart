@TestOn('vm')
library;

import 'dart:convert';

import 'package:Mirarr/moviesPage/functions/f2m_parser.dart';
import 'package:Mirarr/services/anubis_solver.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const String _sampleImdbId = 'tt0816692';
const String _samplePagePath = '/movie/interstellar';
const String _sampleDetailUrl = 'https://www.nilfgaard.top/movie/interstellar';

const String _sampleF2MHtml = '''
<div id="downloads">
  <div class="download-list">
    <p class="title"><span>Download 1080p</span></p>
    <ul>
      <li>
        <span>کیفیت:</span> <span>1080p</span>
        <span>حجم:</span> <span>1.8 GB</span>
        <a class="btn-default" href="https://dl.example.com/movie-1080p.mkv">Direct Link</a>
      </li>
    </ul>
  </div>
</div>
''';

String _challengeHtml({
  String randomData =
      '71466e67aba417fae6340a69ee4d518c3fe5885f46d18cc6682e453df4fb76326387668b2742d4bad57873b18e9038fe1adf309f3a83ed526fae400a918bd532',
  int difficulty = 2,
  String id = 'challenge-1',
  String algorithm = 'fast',
  String basePrefix = '',
}) {
  final payload = {
    'rules': {'algorithm': algorithm, 'difficulty': difficulty},
    'challenge': {
      'id': id,
      'method': algorithm,
      'randomData': randomData,
      'difficulty': difficulty,
    },
  };
  return '''
<!doctype html><html><head>
<script id="anubis_version" type="application/json">"v1.28.2"</script>
<script id="anubis_challenge" type="application/json">${jsonEncode(payload)}</script>
<script id="anubis_base_prefix" type="application/json">${jsonEncode(basePrefix)}</script>
</head><body>Checking your browser</body></html>
''';
}

http.Response _utf8Html(String body, {int statusCode = 200}) => http.Response(
  body,
  statusCode,
  headers: const {'content-type': 'text/html; charset=utf-8'},
);

void main() {
  group('Anubis proof-of-work solver', () {
    test('matches known Anubis challenge vector', () {
      final solution = solveAnubisProofOfWorkSync(
        '71466e67aba417fae6340a69ee4d518c3fe5885f46d18cc6682e453df4fb76326387668b2742d4bad57873b18e9038fe1adf309f3a83ed526fae400a918bd532',
        2,
      );

      expect(solution.nonce, 142);
      expect(
        solution.hash,
        '00ffdb4e386ac5031df56dc19fb3c76c5a99aa339c623e819198bc18acb7be9e',
      );
    });

    test('supports odd difficulties by requiring a zero nibble', () {
      const randomData = 'odd-difficulty-seed';
      const difficulty = 3;
      final solution = solveAnubisProofOfWorkSync(randomData, difficulty);
      final digest = sha256
          .convert(utf8.encode('$randomData${solution.nonce}'))
          .toString();

      expect(digest, solution.hash);
      expect(solution.hash.startsWith('000'), isTrue);
    });

    test('runs through compute() for isolated native execution', () async {
      final solution = await solveAnubisProofOfWork('compute-seed', 2);
      expect(solution.hash.startsWith('00'), isTrue);
      expect(
        sha256.convert(utf8.encode('compute-seed${solution.nonce}')).toString(),
        solution.hash,
      );
    });
  });

  group('Anubis native request flow', () {
    test('solves challenge, stores auth cookie, and retries detail request', () async {
      final requests = <http.Request>[];
      var detailCalls = 0;
      String? challengeRandomData;
      String? challengeId;
      String? capturedNonce;
      String? capturedHash;

      final client = ApiClient.custom(
        MockClient((request) async {
          requests.add(request);
          final url = request.url.toString();

          if (url == '$defaultF2MOrigin/quick-search') {
            return http.Response(
              jsonEncode([
                {'imdb_id': _sampleImdbId, 'url': _samplePagePath},
              ]),
              200,
            );
          }

          if (url == _sampleDetailUrl) {
            detailCalls++;
            final cookie = request.headers['cookie'] ?? '';
            if (cookie.contains('f2m-anubis-auth-d82da6a5=token-123')) {
              return _utf8Html(_sampleF2MHtml);
            }
            final body = _challengeHtml(
              id: 'challenge-42',
              randomData:
                  '71466e67aba417fae6340a69ee4d518c3fe5885f46d18cc6682e453df4fb76326387668b2742d4bad57873b18e9038fe1adf309f3a83ed526fae400a918bd532',
            );
            challengeRandomData =
                '71466e67aba417fae6340a69ee4d518c3fe5885f46d18cc6682e453df4fb76326387668b2742d4bad57873b18e9038fe1adf309f3a83ed526fae400a918bd532';
            challengeId = 'challenge-42';
            return http.Response(
              body,
              403,
              headers: const {
                'content-type': 'text/html; charset=utf-8',
                'set-cookie':
                    'f2m-anubis-cookie-verification-d82da6a5=verify-42; Path=/; Secure; SameSite=Lax',
              },
            );
          }

          if (request.url.path ==
              '/.within.website/x/cmd/anubis/api/pass-challenge') {
            final query = request.url.queryParameters;
            capturedNonce = query['nonce'];
            capturedHash = query['response'];
            expect(query['id'], challengeId);
            expect(query['redir'], _sampleDetailUrl);
            expect(query['elapsedTime'], isNotNull);
            expect(
              request.headers['cookie'],
              contains('f2m-anubis-cookie-verification-d82da6a5=verify-42'),
            );
            expect(request.followRedirects, isFalse);
            return http.Response(
              '<a href="$_sampleDetailUrl">Found</a>.',
              302,
              headers: {
                'location': _sampleDetailUrl,
                'set-cookie':
                    'f2m-anubis-auth-d82da6a5=token-123; Path=/; Expires=Fri, 25 Dec 2026 08:09:39 GMT; Secure; SameSite=Lax',
              },
            );
          }

          return http.Response('Unexpected: $url', 404);
        }),
      );

      final groups = await fetchF2MDownloadLinks(
        _sampleImdbId,
        client: client,
        defaultOrigin: defaultF2MOrigin,
      );

      expect(groups, hasLength(1));
      expect(
        groups.first.items.first.links.first.url,
        'https://dl.example.com/movie-1080p.mkv',
      );
      expect(detailCalls, 2);
      expect(challengeRandomData, isNotNull);
      expect(capturedNonce, '142');
      expect(capturedHash, startsWith('00'));
      expect(
        requests.where((r) => r.url.path.contains('pass-challenge')).length,
        1,
      );
    });

    test(
      'sends solved auth cookie on subsequent requests to the same origin',
      () async {
        final detailCookies = <String>[];
        final client = ApiClient.custom(
          MockClient((request) async {
            final url = request.url.toString();
            if (url == '$defaultF2MOrigin/quick-search') {
              return http.Response(
                jsonEncode([
                  {'imdb_id': _sampleImdbId, 'url': _samplePagePath},
                ]),
                200,
              );
            }
            if (url == _sampleDetailUrl) {
              final cookie = request.headers['cookie'] ?? '';
              detailCookies.add(cookie);
              if (cookie.contains('f2m-anubis-auth-d82da6a5=saved-token')) {
                return _utf8Html(_sampleF2MHtml);
              }
              return http.Response(
                _challengeHtml(id: 'fresh-challenge'),
                403,
                headers: const {
                  'set-cookie':
                      'f2m-anubis-cookie-verification-d82da6a5=fresh; Path=/',
                },
              );
            }
            if (request.url.path ==
                '/.within.website/x/cmd/anubis/api/pass-challenge') {
              expect(request.url.queryParameters['nonce'], '142');
              return http.Response(
                'Found',
                302,
                headers: const {
                  'set-cookie':
                      'f2m-anubis-auth-d82da6a5=saved-token; Path=/; Secure',
                },
              );
            }
            return http.Response('Unexpected: $url', 404);
          }),
        );

        final first = await fetchF2MDownloadLinks(
          _sampleImdbId,
          client: client,
          defaultOrigin: defaultF2MOrigin,
        );
        final second = await fetchF2MDownloadLinks(
          _sampleImdbId,
          client: client,
          defaultOrigin: defaultF2MOrigin,
        );

        expect(first, hasLength(1));
        expect(second, hasLength(1));
        // First call: initial challenge then authenticated retry. Second call
        // reuses the auth cookie immediately.
        expect(detailCookies.length, 3);
        expect(
          detailCookies[1],
          contains('f2m-anubis-auth-d82da6a5=saved-token'),
        );
        expect(
          detailCookies[2],
          contains('f2m-anubis-auth-d82da6a5=saved-token'),
        );
      },
    );

    test('supports Anubis base prefix on pass-challenge endpoint', () async {
      Uri? passUrl;
      final client = ApiClient.custom(
        MockClient((request) async {
          final url = request.url.toString();
          if (url == '$defaultF2MOrigin/quick-search') {
            return http.Response(
              jsonEncode([
                {'imdb_id': _sampleImdbId, 'url': _samplePagePath},
              ]),
              200,
            );
          }
          if (url == _sampleDetailUrl) {
            if ((request.headers['cookie'] ?? '').contains(
              'f2m-anubis-auth-d82da6a5=prefixed',
            )) {
              return _utf8Html(_sampleF2MHtml);
            }
            return http.Response(
              _challengeHtml(id: 'prefixed-challenge', basePrefix: '/edge'),
              403,
            );
          }
          if (url.startsWith('$defaultF2MOrigin/edge/')) {
            passUrl = request.url;
            return http.Response(
              'Found',
              302,
              headers: const {
                'set-cookie':
                    'f2m-anubis-auth-d82da6a5=prefixed; Path=/; Secure',
              },
            );
          }
          return http.Response('Unexpected: $url', 404);
        }),
      );

      final groups = await fetchF2MDownloadLinks(
        _sampleImdbId,
        client: client,
        defaultOrigin: defaultF2MOrigin,
      );

      expect(groups, hasLength(1));
      expect(
        passUrl?.path,
        '/edge/.within.website/x/cmd/anubis/api/pass-challenge',
      );
    });

    test('does not loop forever when challenge cannot be solved', () async {
      final client = ApiClient.custom(
        MockClient((request) async {
          final url = request.url.toString();
          if (url == '$defaultF2MOrigin/quick-search') {
            return http.Response(
              jsonEncode([
                {'imdb_id': _sampleImdbId, 'url': _samplePagePath},
              ]),
              200,
            );
          }
          if (url == _sampleDetailUrl) {
            return http.Response(_challengeHtml(algorithm: 'argon2id'), 403);
          }
          return http.Response('Unexpected: $url', 404);
        }),
      );

      final groups = await fetchF2MDownloadLinks(
        _sampleImdbId,
        client: client,
        defaultOrigin: defaultF2MOrigin,
      );
      expect(groups, isEmpty);
    });

    test('does not send auth cookie to a different origin', () async {
      final cookiesByOrigin = <String, String>{};
      final client = ApiClient.custom(
        MockClient((request) async {
          cookiesByOrigin[request.url.host] = request.headers['cookie'] ?? '';
          final url = request.url.toString();
          if (url == '$defaultF2MOrigin/quick-search') {
            return http.Response(
              jsonEncode([
                {'imdb_id': _sampleImdbId, 'url': _samplePagePath},
              ]),
              200,
            );
          }
          if (url == _sampleDetailUrl) {
            return http.Response(_challengeHtml(id: 'cookie-scope'), 403);
          }
          if (request.url.path ==
              '/.within.website/x/cmd/anubis/api/pass-challenge') {
            return http.Response(
              'Found',
              302,
              headers: const {
                'set-cookie': 'f2m-anubis-auth-d82da6a5=scoped; Path=/',
              },
            );
          }
          if (url == defaultF2MSourcesUrl) {
            return http.Response('https://www.myf2ms.top\n', 200);
          }
          if (url == 'https://www.myf2ms.top/quick-search') {
            expect(request.headers['cookie'], isNull);
            return http.Response(
              jsonEncode([
                {'imdb_id': _sampleImdbId, 'url': _samplePagePath},
              ]),
              200,
            );
          }
          if (url == 'https://www.myf2ms.top/movie/interstellar') {
            expect(request.headers['cookie'], isNull);
            return _utf8Html(_sampleF2MHtml);
          }
          return http.Response('Unexpected: $url', 404);
        }),
      );

      final groups = await fetchF2MDownloadLinks(
        _sampleImdbId,
        client: client,
        defaultOrigin: defaultF2MOrigin,
      );

      expect(groups, hasLength(1));
      expect(cookiesByOrigin['www.nilfgaard.top'], isNotNull);
      expect(cookiesByOrigin['www.myf2ms.top'], '');
    });
  });
}
