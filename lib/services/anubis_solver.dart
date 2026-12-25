import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;

import 'api_client.dart';

/// Result of solving an Anubis proof-of-work challenge.
typedef AnubisProofOfWorkSolution = ({String hash, int nonce});

/// Solves an Anubis SHA-256 proof-of-work challenge.
///
/// Anubis (v1.x) asks the client to find a decimal [nonce] such that
/// `sha256(utf8(randomData + nonce))` starts with [difficulty] hex zero digits.
/// The response expected by the server is the lowercase hex digest and the
/// nonce that produced it.
AnubisProofOfWorkSolution solveAnubisProofOfWorkSync(
  String randomData,
  int difficulty,
) {
  if (difficulty < 0) {
    throw ArgumentError.value(difficulty, 'difficulty', 'must not be negative');
  }

  final fullZeroBytes = difficulty ~/ 2;
  final hasOddNibble = difficulty.isOdd;

  for (var nonce = 0; ; nonce++) {
    final digest = sha256.convert(utf8.encode('$randomData$nonce')).bytes;
    var matches = true;

    for (var i = 0; i < fullZeroBytes; i++) {
      if (digest[i] != 0) {
        matches = false;
        break;
      }
    }
    if (matches && hasOddNibble) {
      if (fullZeroBytes >= digest.length || (digest[fullZeroBytes] >> 4) != 0) {
        matches = false;
      }
    }

    if (matches) {
      return (
        hash: digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        nonce: nonce,
      );
    }
  }
}

/// Runs the proof-of-work solver off the UI isolate on native platforms.
Future<AnubisProofOfWorkSolution> solveAnubisProofOfWork(
  String randomData,
  int difficulty,
) {
  return compute(_solveAnubisProofOfWorkEntry, (
    randomData: randomData,
    difficulty: difficulty,
  ));
}

AnubisProofOfWorkSolution _solveAnubisProofOfWorkEntry(
  ({String randomData, int difficulty}) input,
) {
  return solveAnubisProofOfWorkSync(input.randomData, input.difficulty);
}

/// Sends an HTTP request and transparently solves Anubis challenges.
///
/// Native platforms hit the F2M mirrors directly, where Anubis protects HTML
/// pages with a SHA-256 proof-of-work challenge. The challenge is solved
/// in-process (no WebView/browser), the resulting auth cookie is kept in an
/// in-memory per-[ApiClient], per-origin cookie jar, and the original request
/// is retried.
///
/// Only `fast`/`slow` SHA-256 challenges (the algorithms used by the F2M
/// mirrors) are solved. If a challenge uses another algorithm or cannot be
/// passed, the original challenge response is returned so the caller can fall
/// back to another mirror.
///
/// The request is sent as-is (without Anubis handling) when [handleAnubis] is
/// `false`; callers on Flutter Web should use their CORS proxy instead.
Future<http.Response> sendAnubisProtectedRequest(
  ApiClient client,
  String method,
  Uri url, {
  Map<String, String>? headers,
  Object? body,
  Encoding? encoding,
  Duration? timeout,
  bool followRedirects = true,
  bool handleAnubis = true,
  int maxChallengeAttempts = 2,
}) async {
  if (!handleAnubis) {
    return client.sendRequest(
      method,
      url,
      headers: headers,
      body: body,
      encoding: encoding,
      timeout: timeout,
      followRedirects: followRedirects,
    );
  }

  final jar = _jars[client] ??= _AnubisCookieJar();
  var attempt = 0;

  while (true) {
    final response = await client.sendRequest(
      method,
      url,
      headers: _headersWithCookies(headers, jar, url),
      body: body,
      encoding: encoding,
      timeout: timeout,
      followRedirects: followRedirects,
    );
    jar.absorb(url, response.headers);

    if (!_isAnubisChallenge(response.body) || attempt >= maxChallengeAttempts) {
      return response;
    }
    attempt++;

    final passed = await _tryPassAnubis(
      client: client,
      url: url,
      responseBody: response.body,
      requestHeaders: headers,
      jar: jar,
      timeout: timeout,
    );
    if (!passed) return response;
  }
}

/// Cookie jars are scoped to the [ApiClient] instance so the app's shared
/// client keeps Anubis auth across requests while tests with their own
/// `ApiClient.custom(...)` get an isolated jar.
final Expando<_AnubisCookieJar> _jars = Expando<_AnubisCookieJar>(
  'f2m-anubis-cookie-jar',
);

const Set<String> _supportedAnubisAlgorithms = {'fast', 'slow'};

final RegExp _anubisChallengeScriptRegExp = RegExp(
  r'''<script\b[^>]*\bid\s*=\s*["']anubis_challenge["'][^>]*>([\s\S]*?)</script>''',
  caseSensitive: false,
);

final RegExp _setCookiePairRegExp = RegExp(r'(?:^|,\s*)([^=;,\s]+)=([^;,]*)');

bool _isAnubisChallenge(String body) {
  return body.contains('anubis_challenge') &&
      _anubisChallengeScriptRegExp.hasMatch(body);
}

String _extractJsonStringScript(String html, String id) {
  final regex = RegExp(
    '<script\\b[^>]*\\bid\\s*=\\s*["\']${RegExp.escape(id)}["\'][^>]*>([\\s\\S]*?)</script>',
    caseSensitive: false,
  );
  final match = regex.firstMatch(html);
  if (match == null) return '';
  try {
    final decoded = jsonDecode(match.group(1)!.trim());
    return decoded is String ? decoded : '';
  } catch (_) {
    return '';
  }
}

class _AnubisChallenge {
  final String id;
  final String randomData;
  final String algorithm;
  final int difficulty;
  final String basePrefix;

  const _AnubisChallenge({
    required this.id,
    required this.randomData,
    required this.algorithm,
    required this.difficulty,
    required this.basePrefix,
  });
}

_AnubisChallenge? _parseAnubisChallenge(String html) {
  final scriptMatch = _anubisChallengeScriptRegExp.firstMatch(html);
  if (scriptMatch == null) return null;

  try {
    dynamic decoded = jsonDecode(scriptMatch.group(1)!.trim());
    // Be defensive in case a future Anubis version double-encodes the JSON.
    if (decoded is String) decoded = jsonDecode(decoded);
    if (decoded is! Map) return null;

    final rules = decoded['rules'];
    final challenge = decoded['challenge'];
    if (rules is! Map || challenge is! Map) return null;

    final id = challenge['id']?.toString();
    final randomData = challenge['randomData']?.toString();
    final algorithm = (rules['algorithm'] ?? challenge['method'] ?? '')
        .toString()
        .toLowerCase();
    final rawDifficulty = rules['difficulty'] ?? challenge['difficulty'];
    final difficulty = rawDifficulty is int
        ? rawDifficulty
        : int.tryParse(rawDifficulty?.toString() ?? '');
    if (id == null ||
        id.isEmpty ||
        randomData == null ||
        algorithm.isEmpty ||
        difficulty == null ||
        difficulty < 0) {
      return null;
    }

    return _AnubisChallenge(
      id: id,
      randomData: randomData,
      algorithm: algorithm,
      difficulty: difficulty,
      basePrefix: _extractJsonStringScript(html, 'anubis_base_prefix'),
    );
  } catch (_) {
    return null;
  }
}

Future<bool> _tryPassAnubis({
  required ApiClient client,
  required Uri url,
  required String responseBody,
  required Map<String, String>? requestHeaders,
  required _AnubisCookieJar jar,
  Duration? timeout,
}) async {
  final challenge = _parseAnubisChallenge(responseBody);
  if (challenge == null ||
      !_supportedAnubisAlgorithms.contains(challenge.algorithm)) {
    return false;
  }

  final stopwatch = Stopwatch()..start();
  final AnubisProofOfWorkSolution solution;
  try {
    solution = await solveAnubisProofOfWork(
      challenge.randomData,
      challenge.difficulty,
    ).timeout(const Duration(seconds: 20));
  } catch (_) {
    return false;
  }
  stopwatch.stop();

  final passUri = _buildPassChallengeUri(
    url: url,
    basePrefix: challenge.basePrefix,
    id: challenge.id,
    response: solution.hash,
    nonce: solution.nonce,
    redir: url.toString(),
    elapsedTimeMs: stopwatch.elapsedMilliseconds,
  );

  try {
    final passResponse = await client.sendRequest(
      'GET',
      passUri,
      headers: _headersWithCookies(requestHeaders, jar, url),
      timeout: timeout,
      followRedirects: false,
    );
    jar.absorb(passUri, passResponse.headers);
    return passResponse.statusCode >= 200 && passResponse.statusCode < 400;
  } catch (_) {
    return false;
  }
}

Uri _buildPassChallengeUri({
  required Uri url,
  required String basePrefix,
  required String id,
  required String response,
  required int nonce,
  required String redir,
  required int elapsedTimeMs,
}) {
  final rawPrefix = basePrefix.trim();
  const challengePath = '/.within.website/x/cmd/anubis/api/pass-challenge';

  final Uri base;
  final String endpointPath;
  if (rawPrefix.startsWith('http://') || rawPrefix.startsWith('https://')) {
    final parsed = Uri.parse(rawPrefix.replaceFirst(RegExp(r'/+$'), ''));
    base = Uri(
      scheme: parsed.scheme,
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
    );
    final prefixPath = parsed.path == '/' || parsed.path.isEmpty
        ? ''
        : parsed.path.replaceFirst(RegExp(r'/+$'), '');
    endpointPath = '$prefixPath$challengePath';
  } else {
    base = Uri(
      scheme: url.scheme,
      host: url.host,
      port: url.hasPort ? url.port : null,
    );
    final prefix = rawPrefix.isEmpty || rawPrefix == '/'
        ? ''
        : '/${rawPrefix.replaceFirst(RegExp(r'^/+'), '').replaceFirst(RegExp(r'/+$'), '')}';
    endpointPath = '$prefix$challengePath';
  }

  return base.replace(
    path: endpointPath,
    queryParameters: {
      'id': id,
      'response': response,
      'nonce': nonce.toString(),
      'redir': redir,
      'elapsedTime': elapsedTimeMs.toString(),
    },
  );
}

Map<String, String> _headersWithCookies(
  Map<String, String>? headers,
  _AnubisCookieJar jar,
  Uri url,
) {
  final result = <String, String>{...?headers};
  final cookieHeader = jar.cookieHeaderFor(url);
  if (cookieHeader == null) return result;

  final existingKey = result.keys
      .where((key) => key.toLowerCase() == 'cookie')
      .fold<String?>(null, (previous, key) => key);
  if (existingKey != null && result[existingKey]!.trim().isNotEmpty) {
    result[existingKey] = '${result[existingKey]}; $cookieHeader';
  } else {
    result['Cookie'] = cookieHeader;
  }
  return result;
}

class _AnubisCookieJar {
  final Map<String, Map<String, String>> _cookiesByOrigin = {};

  String _originKey(Uri uri) {
    final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
    return '${uri.scheme.toLowerCase()}://${uri.host.toLowerCase()}:$port';
  }

  void absorb(Uri uri, Map<String, String> headers) {
    final values = <String>[];
    headers.forEach((key, value) {
      if (key.toLowerCase() == 'set-cookie') values.add(value);
    });
    if (values.isEmpty) return;

    final origin = _originKey(uri);
    final cookies = _cookiesByOrigin.putIfAbsent(origin, () => {});
    for (final headerValue in values) {
      for (final match in _setCookiePairRegExp.allMatches(headerValue)) {
        final name = match.group(1);
        if (name == null || name.isEmpty) continue;
        cookies[name] = match.group(2) ?? '';
      }
    }
  }

  String? cookieHeaderFor(Uri uri) {
    final cookies = _cookiesByOrigin[_originKey(uri)];
    if (cookies == null || cookies.isEmpty) return null;
    return cookies.entries
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
  }
}
