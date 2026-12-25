import 'dart:io';

import 'package:Mirarr/services/app_updater.dart';
import 'package:Mirarr/widgets/check_updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

List<int> _fakeZipBytes([List<int> extra = const [1, 2, 3, 4, 5, 6]]) {
  return <int>[0x50, 0x4B, 0x03, 0x04, ...extra];
}

class _CountingStreamingClient extends http.BaseClient {
  _CountingStreamingClient({
    required this.bytes,
    required this.onSend,
  });

  final List<int> bytes;
  final void Function() onSend;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    onSend();
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      contentLength: bytes.length,
    );
  }
}

class _FakeStreamingClient extends http.BaseClient {
  _FakeStreamingClient({
    required this.bytes,
    this.statusCode = 200,
  });

  final List<int> bytes;
  final int statusCode;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      statusCode,
      contentLength: bytes.length,
    );
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxAttempts = 50,
}) async {
  for (int i = 0; i < maxAttempts && !condition(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

void main() {
  group('UpdateChecker dialog widgets', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('mirarr_widget_upd_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel(mirarrUpdaterChannelName),
        null,
      );
    });

    testWidgets('unsupported platform keeps original Later + Update dialog',
        (tester) async {
      String? openedUrl;
      const release = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: 'https://github.com/mirarr-app/mirarr/releases/tag/3.4.0',
        assets: [],
      );
      final updater = AppUpdater(platformOverride: UpdatePlatform.unsupported);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  UpdateChecker.showUpdateDialog(
                    context,
                    currentVersion: '3.3.7',
                    release: release,
                    asset: null,
                    updater: updater,
                    urlLauncher: (url) async => openedUrl = url,
                  );
                },
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();

      expect(find.text('Update Available'), findsOneWidget);
      expect(find.text('Later'), findsOneWidget);
      expect(find.text('Update'), findsOneWidget);
      expect(find.text('Download & Install'), findsNothing);
      expect(find.text('Open in Browser'), findsNothing);

      await tester.tap(find.text('Update'));
      await tester.pumpAndSettle();
      expect(openedUrl, release.htmlUrl);
    });

    testWidgets(
        'Android dialog downloads, prompts for permission, and auto-installs on resume',
        (tester) async {
      final payload = _fakeZipBytes(List<int>.filled(256, 42));
      var canInstall = false;
      var openedSettings = false;
      var installAttempts = 0;
      String? browserUrl;

      const channel = MethodChannel(mirarrUpdaterChannelName);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'canRequestPackageInstalls':
            return canInstall;
          case 'openInstallPermissionSettings':
            openedSettings = true;
            return true;
          case 'installApk':
            installAttempts++;
            return canInstall ? 'started' : 'permission_required';
          default:
            return null;
        }
      });

      final asset = ReleaseAsset(
        name: 'app-release.apk',
        downloadUrl: 'https://example.com/app-release.apk',
        size: payload.length,
      );
      final release = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: 'https://github.com/mirarr-app/mirarr/releases/tag/3.4.0',
        assets: [asset],
      );
      final updater = AppUpdater(
        httpClient: _FakeStreamingClient(bytes: payload),
        methodChannel: channel,
        platformOverride: UpdatePlatform.android,
        tempDirProvider: () async => tempDir,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  UpdateChecker.showUpdateDialog(
                    context,
                    currentVersion: '3.3.7',
                    release: release,
                    asset: asset,
                    updater: updater,
                    urlLauncher: (url) async => browserUrl = url,
                  );
                },
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();

      expect(find.text('Later'), findsOneWidget);
      expect(find.text('Open in Browser'), findsOneWidget);
      expect(find.text('Download & Install'), findsOneWidget);

      await tester.tap(find.text('Download & Install'));
      await tester.pump();
      await _pumpUntil(tester, () => installAttempts > 0);
      await tester.pumpAndSettle();

      expect(
        find.text('Permission Required'),
        findsOneWidget,
        reason:
            'Rendered texts: ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}',
      );
      expect(find.text('Open in Browser'), findsOneWidget);
      expect(find.text('Open Settings'), findsOneWidget);

      await tester.tap(find.text('Open Settings'));
      await tester.pumpAndSettle();
      expect(openedSettings, isTrue);

      // Manual fallback button appears after opening Settings for ROMs that
      // do not emit AppLifecycleState.resumed reliably.
      expect(find.text('Install Update'), findsOneWidget);
      await tester.tap(find.text('Install Update'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Install permission is still disabled'),
        findsOneWidget,
      );

      canInstall = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pumpUntil(tester, () => installAttempts >= 2);
      await tester.pumpAndSettle();

      expect(installAttempts, 2);
      expect(find.text('Ready to Install'), findsOneWidget);
      expect(find.text('Install Update'), findsOneWidget);
      expect(find.text('Open in Browser'), findsOneWidget);

      await tester.tap(find.text('Open in Browser'));
      await tester.pumpAndSettle();
      expect(browserUrl, release.htmlUrl);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Open in Browser failure shows inline notice without losing Ready to Install state',
        (tester) async {
      final payload = _fakeZipBytes(List<int>.filled(64, 7));
      const channel = MethodChannel(mirarrUpdaterChannelName);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'canRequestPackageInstalls') return true;
        if (call.method == 'installApk') return 'started';
        return null;
      });

      final asset = ReleaseAsset(
        name: 'app-release.apk',
        downloadUrl: 'https://example.com/app-release.apk',
        size: payload.length,
      );
      final release = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: 'https://github.com/mirarr-app/mirarr/releases/tag/3.4.0',
        assets: [asset],
      );
      final updater = AppUpdater(
        httpClient: _FakeStreamingClient(bytes: payload),
        methodChannel: channel,
        platformOverride: UpdatePlatform.android,
        tempDirProvider: () async => tempDir,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  UpdateChecker.showUpdateDialog(
                    context,
                    currentVersion: '3.3.7',
                    release: release,
                    asset: asset,
                    updater: updater,
                    urlLauncher: (_) async => throw 'No browser installed',
                  );
                },
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download & Install'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.text('Ready to Install').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open in Browser'));
      await tester.pumpAndSettle();

      expect(find.text('Ready to Install'), findsOneWidget);
      expect(find.text('Install Update'), findsOneWidget);
      expect(find.textContaining('Could not open the browser'), findsOneWidget);
      expect(find.text('Update Failed'), findsNothing);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Android Retry after installer error reuses verified APK without re-downloading',
        (tester) async {
      final payload = _fakeZipBytes(List<int>.filled(64, 9));
      var downloadCount = 0;
      var installCount = 0;
      const channel = MethodChannel(mirarrUpdaterChannelName);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'canRequestPackageInstalls') return true;
        if (call.method == 'installApk') {
          installCount++;
          if (installCount == 1) {
            throw PlatformException(
              code: 'INSTALL_ERROR',
              message: 'Temporary installer failure',
            );
          }
          return 'started';
        }
        return null;
      });

      final asset = ReleaseAsset(
        name: 'app-release.apk',
        downloadUrl: 'https://example.com/app-release.apk',
        size: payload.length,
      );
      final release = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: 'https://github.com/mirarr-app/mirarr/releases/tag/3.4.0',
        assets: [asset],
      );
      final updater = AppUpdater(
        httpClient: _CountingStreamingClient(
          bytes: payload,
          onSend: () => downloadCount++,
        ),
        methodChannel: channel,
        platformOverride: UpdatePlatform.android,
        tempDirProvider: () async => tempDir,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  UpdateChecker.showUpdateDialog(
                    context,
                    currentVersion: '3.3.7',
                    release: release,
                    asset: asset,
                    updater: updater,
                  );
                },
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download & Install'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.text('Update Failed').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(downloadCount, 1);
      expect(installCount, 1);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.text('Ready to Install').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(downloadCount, 1);
      expect(installCount, 2);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Android dialog shows Retry on network failure and keeps Open in Browser',
        (tester) async {
      const asset = ReleaseAsset(
        name: 'app-release.apk',
        downloadUrl: 'https://example.com/fail.apk',
      );
      const release = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: 'https://github.com/mirarr-app/mirarr/releases/tag/3.4.0',
        assets: [asset],
      );
      final updater = AppUpdater(
        httpClient: _FakeStreamingClient(bytes: const [], statusCode: 500),
        platformOverride: UpdatePlatform.android,
        tempDirProvider: () async => tempDir,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  UpdateChecker.showUpdateDialog(
                    context,
                    currentVersion: '3.3.7',
                    release: release,
                    asset: asset,
                    updater: updater,
                  );
                },
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download & Install'));
      await tester.pump();
      await _pumpUntil(tester, () => find.text('Update Failed').evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      expect(
        find.text('Update Failed'),
        findsOneWidget,
        reason:
            'Rendered texts: ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}',
      );
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Open in Browser'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Windows dialog downloads, prepares, applies, and keeps Open in Browser',
        (tester) async {
      final payload = _fakeZipBytes(List<int>.filled(256, 99));
      final installDir = Directory(p.join(tempDir.path, 'MirarrWin'));
      installDir.createSync();
      final fakeExe = File(p.join(installDir.path, 'Mirarr.exe'));
      fakeExe.writeAsStringSync('old');

      final stagingBase = Directory(p.join(tempDir.path, 'win_stage'));
      stagingBase.createSync();

      var launched = false;
      var exited = false;
      final asset = ReleaseAsset(
        name: 'mirarr-windows.zip',
        downloadUrl: 'https://example.com/mirarr-windows.zip',
        size: payload.length,
      );
      final release = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: 'https://github.com/mirarr-app/mirarr/releases/tag/3.4.0',
        assets: [asset],
      );
      final updater = AppUpdater(
        httpClient: _FakeStreamingClient(bytes: payload),
        platformOverride: UpdatePlatform.windows,
        tempDirProvider: () async => stagingBase,
        resolvedExecutableOverride: fakeExe.path,
        environmentOverride: const <String, String>{},
        zipExtractor: (zipFile, extractDir) async {
          await extractDir.create(recursive: true);
          await File(p.join(extractDir.path, 'Mirarr.exe'))
              .writeAsString('new');
          await Directory(p.join(extractDir.path, 'data')).create();
        },
        windowsUpdaterLauncher: ({
          required Directory sourceDir,
          required Directory targetDir,
          required String exeName,
          required Directory stagingDir,
        }) async {
          launched = true;
        },
        exitProcessOverride: () => exited = true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  UpdateChecker.showUpdateDialog(
                    context,
                    currentVersion: '3.3.7',
                    release: release,
                    asset: asset,
                    updater: updater,
                  );
                },
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Update Now'));
      await tester.pump();
      await _pumpUntil(tester, () => exited);
      await tester.pump();

      expect(
        launched,
        isTrue,
        reason:
            'Rendered texts: ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList()}',
      );
      expect(exited, isTrue);
      expect(find.text('Restarting to Update'), findsOneWidget);
      expect(find.text('Open in Browser'), findsOneWidget);

      // In production exit(0) ends the process; pop manually in the test so
      // UpdateChecker._isDialogShowing resets before the next test.
      Navigator.of(tester.element(find.text('Restarting to Update'))).pop();
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Windows dialog surfaces unsafe folder error and keeps Open in Browser',
        (tester) async {
      String? browserUrl;
      const asset = ReleaseAsset(
        name: 'mirarr-windows.zip',
        downloadUrl: 'https://example.com/mirarr-windows.zip',
        size: 123456,
      );
      const release = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: 'https://github.com/mirarr-app/mirarr/releases/tag/3.4.0',
        assets: [asset],
      );
      final updater = AppUpdater(
        platformOverride: UpdatePlatform.windows,
        resolvedExecutableOverride: r'C:\Users\Alice\Downloads\Mirarr.exe',
        environmentOverride: const <String, String>{
          'USERPROFILE': r'C:\Users\Alice',
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  UpdateChecker.showUpdateDialog(
                    context,
                    currentVersion: '3.3.7',
                    release: release,
                    asset: asset,
                    updater: updater,
                    urlLauncher: (url) async => browserUrl = url,
                  );
                },
                child: const Text('Trigger'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pumpAndSettle();

      expect(find.text('Later'), findsOneWidget);
      expect(find.text('Open in Browser'), findsOneWidget);
      expect(find.text('Update Now'), findsOneWidget);

      await tester.tap(find.text('Update Now'));
      await tester.pumpAndSettle();

      expect(find.text('Update Failed'), findsOneWidget);
      expect(find.text('Open in Browser'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);

      await tester.tap(find.text('Open in Browser'));
      await tester.pumpAndSettle();
      expect(browserUrl, release.htmlUrl);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });
  });
}
