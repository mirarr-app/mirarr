import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Mirarr/services/app_updater.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

List<int> _fakeZipBytes([List<int> extra = const [1, 2, 3, 4, 5, 6]]) {
  return <int>[0x50, 0x4B, 0x03, 0x04, ...extra];
}

void main() {
  group('isNewerVersion', () {
    test('detects newer major, minor, and patch versions', () {
      expect(isNewerVersion('3.3.7', '4.0.0'), isTrue);
      expect(isNewerVersion('3.3.7', '3.4.0'), isTrue);
      expect(isNewerVersion('3.3.7', '3.3.8'), isTrue);
      expect(isNewerVersion('3.3.9', '3.3.10'), isTrue);
    });

    test('handles v prefix, prerelease tags, build metadata, and short tags',
        () {
      expect(isNewerVersion('3.3.7', 'v3.3.8'), isTrue);
      expect(isNewerVersion('v3.3.7', 'V3.3.8'), isTrue);
      expect(isNewerVersion('3.3.7+10', '3.3.7'), isFalse);
      expect(isNewerVersion('3.3.7', '3.3.7+10'), isFalse);
      expect(isNewerVersion('3.3.7', '3.3.8-beta.1'), isTrue);
      expect(isNewerVersion('3.3', '3.3.1'), isTrue);
      expect(isNewerVersion('3.3.0', '3.3'), isFalse);
      expect(isNewerVersion('3.3.7.1', '3.3.7.2'), isTrue);
    });

    test('returns false for equal or older versions', () {
      expect(isNewerVersion('3.3.7', '3.3.7'), isFalse);
      expect(isNewerVersion('3.3.8', '3.3.7'), isFalse);
      expect(isNewerVersion('4.0.0', '3.9.9'), isFalse);
    });

    test('treats stable as newer than prerelease and rejects malformed tags',
        () {
      expect(isNewerVersion('3.3.8-beta.1', '3.3.8'), isTrue);
      expect(isNewerVersion('3.3.8-beta.1', '3.3.8+build.5'), isTrue);
      expect(isNewerVersion('3.3.8', '3.3.8-beta.1'), isFalse);
      expect(isNewerVersion('3.3.7', 'nightly'), isFalse);
      expect(isNewerVersion('nightly', '3.3.7'), isFalse);
      expect(isNewerVersion('3.3.7', '3..8'), isFalse);
      expect(isNewerVersion('3.3.7', ''), isFalse);
    });
  });

  group('ReleaseInfo and selectUpdateAsset', () {
    final fullRelease = ReleaseInfo.fromJson(<String, dynamic>{
      'tag_name': '3.3.8',
      'html_url': 'https://github.com/mirarr-app/mirarr/releases/tag/3.3.8',
      'assets': <Map<String, dynamic>>[
        {
          'name': 'mirarr.zip',
          'browser_download_url':
              'https://github.com/mirarr-app/mirarr/releases/download/3.3.8/mirarr.zip',
          'size': 20000000,
        },
        {
          'name': 'mirarr-windows.zip',
          'browser_download_url':
              'https://github.com/mirarr-app/mirarr/releases/download/3.3.8/mirarr-windows.zip',
          'size': 25000000,
          'digest':
              'sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        },
        {
          'name': 'app-release.apk',
          'browser_download_url':
              'https://github.com/mirarr-app/mirarr/releases/download/3.3.8/app-release.apk',
          'size': 30000000,
          'digest': 'invalid-digest',
        },
        {
          'name': 'mirarr.ipa',
          'browser_download_url':
              'https://github.com/mirarr-app/mirarr/releases/download/3.3.8/mirarr.ipa',
          'size': 15000000,
        },
      ],
    });

    test('parses tag, htmlUrl, valid sha256 digest, and ignores invalid digest',
        () {
      expect(fullRelease.tagName, '3.3.8');
      expect(
        fullRelease.htmlUrl,
        'https://github.com/mirarr-app/mirarr/releases/tag/3.3.8',
      );
      final win =
          fullRelease.assets.firstWhere((a) => a.name == 'mirarr-windows.zip');
      expect(
        win.sha256Digest,
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      );
      final apk =
          fullRelease.assets.firstWhere((a) => a.name == 'app-release.apk');
      expect(apk.sha256Digest, isNull);
    });

    test('falls back to default releases page URL when html_url missing', () {
      final info = ReleaseInfo.fromJson(<String, dynamic>{
        'tag_name': '3.4.0',
        'assets': <dynamic>[],
      });
      expect(info.htmlUrl, mirarrReleasesPageUrl);
      expect(info.assets, isEmpty);
    });

    test('selects exact CI asset names for Android and Windows', () {
      expect(
        selectUpdateAsset(fullRelease, platform: UpdatePlatform.android)?.name,
        'app-release.apk',
      );
      expect(
        selectUpdateAsset(fullRelease, platform: UpdatePlatform.windows)?.name,
        'mirarr-windows.zip',
      );
      expect(
        selectUpdateAsset(fullRelease, platform: UpdatePlatform.unsupported),
        isNull,
      );
    });

    test('Android fallback prefers universal, then ABI, then release apk', () {
      const splitRelease = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: mirarrReleasesPageUrl,
        assets: [
          ReleaseAsset(
            name: 'mirarr-armeabi-v7a.apk',
            downloadUrl: 'https://example.com/v7a.apk',
          ),
          ReleaseAsset(
            name: 'mirarr-arm64-v8a.apk',
            downloadUrl: 'https://example.com/v8a.apk',
          ),
        ],
      );
      expect(
        selectUpdateAsset(
          splitRelease,
          platform: UpdatePlatform.android,
          supportedAbis: const ['arm64-v8a'],
        )?.name,
        'mirarr-arm64-v8a.apk',
      );

      const universalRelease = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: mirarrReleasesPageUrl,
        assets: [
          ReleaseAsset(
            name: 'mirarr-arm64-v8a.apk',
            downloadUrl: 'https://example.com/v8a.apk',
          ),
          ReleaseAsset(
            name: 'mirarr-universal.apk',
            downloadUrl: 'https://example.com/universal.apk',
          ),
        ],
      );
      expect(
        selectUpdateAsset(
          universalRelease,
          platform: UpdatePlatform.android,
          supportedAbis: const ['arm64-v8a'],
        )?.name,
        'mirarr-universal.apk',
      );
    });

    test('Windows fallback matches win zip and rejects linux/macos zips', () {
      const linuxOnly = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: mirarrReleasesPageUrl,
        assets: [
          ReleaseAsset(
            name: 'mirarr.zip',
            downloadUrl: 'https://example.com/mirarr.zip',
          ),
          ReleaseAsset(
            name: 'mirarr-linux.zip',
            downloadUrl: 'https://example.com/mirarr-linux.zip',
          ),
          ReleaseAsset(
            name: 'mirarr-macos.zip',
            downloadUrl: 'https://example.com/mirarr-macos.zip',
          ),
        ],
      );
      expect(
        selectUpdateAsset(linuxOnly, platform: UpdatePlatform.windows),
        isNull,
      );

      const winAlt = ReleaseInfo(
        tagName: '3.4.0',
        htmlUrl: mirarrReleasesPageUrl,
        assets: [
          ReleaseAsset(
            name: 'Mirarr-3.4.0-win64.zip',
            downloadUrl: 'https://example.com/win64.zip',
          ),
        ],
      );
      expect(
        selectUpdateAsset(winAlt, platform: UpdatePlatform.windows)?.name,
        'Mirarr-3.4.0-win64.zip',
      );
    });
  });

  group('formatBytes and sanitizeVersionForFileName', () {
    test('formats byte sizes cleanly', () {
      expect(formatBytes(512), '512 B');
      expect(formatBytes(2048), '2.0 KB');
      expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
      expect(formatBytes(2 * 1024 * 1024 * 1024), '2.00 GB');
    });

    test('sanitizes unsafe filename characters', () {
      expect(sanitizeVersionForFileName('v3.3.8'), 'v3.3.8');
      expect(sanitizeVersionForFileName('../3.3/8:bad'), '.._3.3_8_bad');
      expect(sanitizeVersionForFileName(''), 'latest');
    });
  });

  group('Windows payload resolution and safety checks', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('mirarr_test_win_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('accepts flat zip layout matching CI Compress-Archive -Path *',
        () async {
      await File(p.join(tempDir.path, 'Mirarr.exe')).writeAsString('exe');
      await File(p.join(tempDir.path, 'flutter_windows.dll'))
          .writeAsString('dll');
      await Directory(p.join(tempDir.path, 'data')).create();

      final root = await resolveWindowsPayloadRoot(tempDir);
      expect(root.path, tempDir.path);
    });

    test('unwraps a single top-level wrapper folder and ignores __MACOSX',
        () async {
      final wrapped = Directory(p.join(tempDir.path, 'Mirarr-3.3.8'));
      await wrapped.create();
      await File(p.join(wrapped.path, 'Mirarr.exe')).writeAsString('exe');
      await Directory(p.join(wrapped.path, 'data')).create();
      await Directory(p.join(tempDir.path, '__MACOSX')).create();

      final root = await resolveWindowsPayloadRoot(tempDir);
      expect(root.path, wrapped.path);
    });

    test('rejects archive missing exe or data folder', () async {
      await File(p.join(tempDir.path, 'Mirarr.exe')).writeAsString('exe');
      await expectLater(
        resolveWindowsPayloadRoot(tempDir),
        throwsA(isA<UpdateException>()),
      );

      await Directory(p.join(tempDir.path, 'data')).create();
      await File(p.join(tempDir.path, 'Mirarr.exe')).delete();
      await expectLater(
        resolveWindowsPayloadRoot(tempDir),
        throwsA(isA<UpdateException>()),
      );
    });

    test('rejects ambiguous multiple directories', () async {
      final dirA = Directory(p.join(tempDir.path, 'a'));
      final dirB = Directory(p.join(tempDir.path, 'b'));
      await dirA.create();
      await dirB.create();
      await File(p.join(dirA.path, 'Mirarr.exe')).writeAsString('exe');
      await Directory(p.join(dirA.path, 'data')).create();
      await File(p.join(dirB.path, 'other.txt')).writeAsString('x');

      await expectLater(
        resolveWindowsPayloadRoot(tempDir),
        throwsA(isA<UpdateException>()),
      );
    });

    test('isUnsafeWindowsInstallDir guards drive and shell roots only', () {
      const env = <String, String>{
        'SystemRoot': r'C:\Windows',
        'ProgramFiles': r'C:\Program Files',
        'ProgramFiles(x86)': r'C:\Program Files (x86)',
        'SystemDrive': 'C:',
        'USERPROFILE': r'C:\Users\Alice',
        'APPDATA': r'C:\Users\Alice\AppData\Roaming',
        'LOCALAPPDATA': r'C:\Users\Alice\AppData\Local',
        'TEMP': r'C:\Users\Alice\AppData\Local\Temp',
        'TMP': r'C:\Users\Alice\AppData\Local\Temp',
      };

      expect(isUnsafeWindowsInstallDir(r'C:\', environment: env), isTrue);
      expect(isUnsafeWindowsInstallDir('D:/', environment: env), isTrue);
      expect(
        isUnsafeWindowsInstallDir(r'C:\Users\Alice', environment: env),
        isTrue,
      );
      expect(
        isUnsafeWindowsInstallDir(r'C:\Users\Alice\Downloads', environment: env),
        isTrue,
      );
      expect(
        isUnsafeWindowsInstallDir(r'c:\users\alice\desktop\', environment: env),
        isTrue,
      );
      expect(
        isUnsafeWindowsInstallDir(r'C:\Windows', environment: env),
        isTrue,
      );
      expect(
        isUnsafeWindowsInstallDir(r'C:\Program Files', environment: env),
        isTrue,
      );
      expect(
        isUnsafeWindowsInstallDir(r'C:\Users\Alice\AppData\Roaming', environment: env),
        isTrue,
      );
      expect(
        isUnsafeWindowsInstallDir(r'C:\Users\Alice\AppData\Local', environment: env),
        isTrue,
      );
      expect(
        isUnsafeWindowsInstallDir(r'C:\Users\Alice\AppData\Local\Temp', environment: env),
        isTrue,
      );

      // Dedicated subfolders are safe.
      expect(
        isUnsafeWindowsInstallDir(
          r'C:\Users\Alice\Downloads\Mirarr',
          environment: env,
        ),
        isFalse,
      );
      expect(
        isUnsafeWindowsInstallDir(
          r'C:\Users\Alice\AppData\Local\Programs\Mirarr',
          environment: env,
        ),
        isFalse,
      );
      expect(
        isUnsafeWindowsInstallDir(r'D:\Apps\Mirarr', environment: env),
        isFalse,
      );
      expect(
        isUnsafeWindowsInstallDir(
          r'C:\Program Files\Mirarr',
          environment: env,
        ),
        isFalse,
      );
    });

    test('isDirectoryWritable detects writable and missing directories',
        () async {
      expect(await isDirectoryWritable(tempDir), isTrue);
      expect(
        await isDirectoryWritable(Directory(p.join(tempDir.path, 'missing'))),
        isFalse,
      );
    });

    test('generated PowerShell scripts are ASCII and contain key safety guards',
        () {
      final extract = buildWindowsExtractScript();
      final apply = buildWindowsApplyScript();

      for (final script in [extract, apply]) {
        expect(
          script.codeUnits.every((c) => c <= 127),
          isTrue,
          reason: 'PowerShell scripts must remain ASCII-only for PS 5.1',
        );
        expect(script, contains('-LiteralPath'));
      }

      expect(extract, contains('Unsafe archive entry path'));
      expect(extract, contains('ZipFileExtensions'));
      expect(extract, contains(r"$entry.FullName.EndsWith('\')"));
      expect(apply, contains('Test-IsUnsafeTargetDir'));
      expect(apply, contains("^[a-zA-Z]:\$"));
      expect(apply, contains(r'$env:LOCALAPPDATA'));
      expect(apply, contains(r'$env:APPDATA'));
      expect(apply, contains(r'$env:TEMP'));
      expect(apply, contains(r'$stagingDir.Equals($targetDir'));
      expect(apply, contains(r'$backupDir.Equals($targetDir'));
      expect(apply, contains('Move-ItemCrossVolumeSafe'));
      expect(apply, contains('Test-SameVolume'));
      expect(apply, contains('Copy-ItemSafe'));
      expect(apply, contains('Remove-ItemSafe'));
      expect(apply, contains('-PreserveSourceOnCrossVolume'));
      expect(apply, contains('Mirarr Update Complete'));
      expect(apply, contains('Attempting rollback'));
      expect(apply, contains(r'Start-Process -FilePath $newExePath'));
    });

    test(
        'apply script splits cross-volume backup into copy then remove phases',
        () {
      final apply = buildWindowsApplyScript();

      // Copy-ItemSafe removes an existing destination directory before copying
      // so retries cannot nest the source folder inside a partial destination.
      final copySafeStart = apply.indexOf('function Copy-ItemSafe');
      final removeSafeStart = apply.indexOf('function Remove-ItemSafe');
      expect(copySafeStart, greaterThanOrEqualTo(0));
      expect(removeSafeStart, greaterThan(copySafeStart));
      final copySafeBody = apply.substring(copySafeStart, removeSafeStart);
      final rmBeforeCopyIdx = copySafeBody.indexOf(
        r'Remove-Item -LiteralPath $DestinationPath -Recurse -Force',
      );
      final copyDirIdx = copySafeBody.indexOf(
        r'Copy-Item -LiteralPath $SourcePath -Destination $DestinationPath -Recurse -Force',
      );
      expect(rmBeforeCopyIdx, greaterThanOrEqualTo(0));
      expect(copyDirIdx, greaterThan(rmBeforeCopyIdx));
      // File-over-directory replacement also removes container destinations.
      expect(
        copySafeBody,
        contains(r'if (Test-Path -LiteralPath $DestinationPath -PathType Container)'),
      );
      final moveSafeStart = apply.indexOf('function Move-ItemCrossVolumeSafe');
      final moveSafeEnd = apply.indexOf(r'$backupDir = $null', moveSafeStart);
      expect(moveSafeStart, greaterThanOrEqualTo(0));
      expect(moveSafeEnd, greaterThan(moveSafeStart));
      final moveSafeBody = apply.substring(moveSafeStart, moveSafeEnd);
      expect(
        moveSafeBody,
        contains(
          r'elseif (-not $IsDirectory -and (Test-Path -LiteralPath $DestinationPath -PathType Container))',
        ),
      );

      // Step 1 separates same-volume move from two-phase cross-volume backup.
      final step1Start = apply.indexOf('# Step 1:');
      final step2Start = apply.indexOf('# Step 2:');
      expect(step1Start, greaterThanOrEqualTo(0));
      expect(step2Start, greaterThan(step1Start));
      final step1Body = apply.substring(step1Start, step2Start);

      final sameVolBranch = step1Body.indexOf(
        r'if (Test-SameVolume -PathA $targetDir -PathB $backupDir)',
      );
      final crossVolElse = step1Body.indexOf('} else {');
      expect(sameVolBranch, greaterThanOrEqualTo(0));
      expect(crossVolElse, greaterThan(sameVolBranch));

      final crossVolBody = step1Body.substring(crossVolElse);
      expect(crossVolBody, isNot(contains('Move-ItemCrossVolumeSafe')));

      final copyPhaseIdx = crossVolBody.indexOf('Copy-ItemSafe');
      final markRollbackIdx = crossVolBody.indexOf(r'$needsRollback = $true');
      final removePhaseIdx = crossVolBody.indexOf('Remove-ItemSafe');
      expect(copyPhaseIdx, greaterThanOrEqualTo(0));
      expect(markRollbackIdx, greaterThan(copyPhaseIdx));
      expect(removePhaseIdx, greaterThan(markRollbackIdx));
      // The remove phase loop must never reference $backupDir or $backupItemPath.
      final removePhaseBody = crossVolBody.substring(removePhaseIdx);
      expect(removePhaseBody, isNot(contains(r'$backupDir')));
      expect(removePhaseBody, isNot(contains(r'$backupItemPath')));
    });

    test(
        'apply script retries rollback and preserves backup dir on restore failure',
        () {
      final apply = buildWindowsApplyScript();

      final rollbackStart = apply.indexOf('Attempting rollback');
      expect(rollbackStart, greaterThanOrEqualTo(0));
      final rollbackBody = apply.substring(rollbackStart);

      // Guard against rolling back partial copy before target was modified.
      expect(apply, contains(r'if (-not $needsRollback)'));

      // Each item restore uses Invoke-WithRetry and preserves cross-volume backups.
      final retryIdx = rollbackBody.indexOf('Invoke-WithRetry -Action');
      final preserveIdx = rollbackBody.indexOf(
        r'Move-ItemCrossVolumeSafe -SourcePath $bItemPath -DestinationPath $restoreDest -IsDirectory $isDir -PreserveSourceOnCrossVolume',
      );
      expect(retryIdx, greaterThanOrEqualTo(0));
      expect(preserveIdx, greaterThan(retryIdx));

      // Partial-item cleanup before restore also retries and marks rollback failed.
      final partialStart = rollbackBody.indexOf(r'if ($installStarted)');
      final backupItemsStart = rollbackBody.indexOf(r'$backupItems = @(');
      expect(partialStart, greaterThanOrEqualTo(0));
      expect(backupItemsStart, greaterThan(partialStart));
      final partialBody = rollbackBody.substring(partialStart, backupItemsStart);
      expect(partialBody, contains('Invoke-WithRetry -Action'));
      expect(partialBody, contains(r'Remove-ItemSafe -PathValue $partialPath -IsDirectory $partialIsDir'));
      expect(partialBody, contains(r'$rollbackFailed = $true'));

      // Restore loop itself is wrapped in Invoke-WithRetry.
      final restoreBody = rollbackBody.substring(backupItemsStart);
      final restoreRetryIdx = restoreBody.indexOf('Invoke-WithRetry -Action');
      final restorePreserveIdx = restoreBody.indexOf(
        r'Move-ItemCrossVolumeSafe -SourcePath $bItemPath -DestinationPath $restoreDest -IsDirectory $isDir -PreserveSourceOnCrossVolume',
      );
      expect(restoreRetryIdx, greaterThanOrEqualTo(0));
      expect(restorePreserveIdx, greaterThan(restoreRetryIdx));

      // If targetDir disappeared while backupDir still exists, preserve & report backupDir.
      expect(
        rollbackBody,
        contains(
          r'elseif ($backupCreated -and -not [string]::IsNullOrWhiteSpace($backupDir) -and (Test-Path -LiteralPath $backupDir))',
        ),
      );
      expect(
        rollbackBody,
        contains(
          r'Rollback skipped because target directory is unavailable. Backup preserved at: $backupDir',
        ),
      );

      // Errors set $rollbackFailed and keep $backupDir instead of unconditionally deleting it.
      expect(rollbackBody, contains(r'$rollbackFailed = $true'));
      expect(rollbackBody, contains(r'if ($rollbackFailed)'));
      expect(rollbackBody, contains(r'$backupPreserved = $true'));
      expect(
        rollbackBody,
        contains(r'Rollback incomplete. Backup preserved at: $backupDir'),
      );

      final conditionalStart = rollbackBody.indexOf(r'if ($rollbackFailed)');
      final removeBackupIdx = rollbackBody.indexOf(
        r'Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction Stop',
      );
      final elseIdx = rollbackBody.indexOf('} else {', conditionalStart);
      expect(conditionalStart, greaterThanOrEqualTo(0));
      expect(elseIdx, greaterThan(conditionalStart));
      expect(removeBackupIdx, greaterThan(elseIdx));

      // Backup directory path is included in the error dialog when preserved.
      expect(
        rollbackBody,
        contains(r'if ($backupPreserved -and -not [string]::IsNullOrWhiteSpace($backupDir))'),
      );
      expect(
        rollbackBody,
        contains(r'Your previous installation backup was kept at:`n$backupDir'),
      );
      expect(rollbackBody, contains(r'Show-ErrorDialog $dialogMsg'));
    });

    test('resolveWindowsPowerShellExecutable prefers SystemRoot path', () {
      final updater = AppUpdater(platformOverride: UpdatePlatform.windows);
      const expected =
          r'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe';
      expect(
        updater.resolveWindowsPowerShellExecutable(
          environment: const {'SystemRoot': r'C:\Windows'},
          fileExists: (path) => path == expected,
        ),
        expected,
      );
      expect(
        updater.resolveWindowsPowerShellExecutable(
          environment: const {'SystemRoot': r'C:\Windows'},
          fileExists: (_) => false,
        ),
        'powershell.exe',
      );
    });

    test('validateWindowsInstallTarget handles forward-slash Windows paths',
        () async {
      final updater = AppUpdater(
        platformOverride: UpdatePlatform.windows,
        resolvedExecutableOverride: 'C:/Users/Alice/Downloads/Mirarr.exe',
        environmentOverride: const <String, String>{
          'USERPROFILE': r'C:\Users\Alice',
        },
      );
      await expectLater(
        updater.validateWindowsInstallTarget(),
        throwsA(
          isA<UpdateException>().having((e) => e.retryable, 'retryable', false),
        ),
      );
    });
  });

  group('Streaming download and verification', () {
    late HttpServer server;
    late Directory tempDir;
    HttpOverrides? previousOverrides;

    setUp(() async {
      previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      tempDir = await Directory.systemTemp.createTemp('mirarr_test_dl_');
    });

    tearDown(() async {
      HttpOverrides.global = previousOverrides;
      await server.close(force: true);
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('streams bytes, follows redirect, reports progress, verifies sha256',
        () async {
      final payload = _fakeZipBytes(List<int>.generate(4096, (i) => i % 256));
      final expectedHash = sha256.convert(payload).toString().toLowerCase();

      server.listen((req) async {
        if (req.uri.path == '/redirect') {
          await req.response.redirect(
            Uri.parse('http://127.0.0.1:${server.port}/file'),
            status: HttpStatus.found,
          );
          return;
        }
        req.response.headers.contentLength = payload.length;
        req.response.add(payload.sublist(0, 1024));
        await req.response.flush();
        req.response.add(payload.sublist(1024));
        await req.response.close();
      });

      final updater = AppUpdater(
        platformOverride: UpdatePlatform.android,
        tempDirProvider: () async => tempDir,
      );
      final asset = ReleaseAsset(
        name: 'app-release.apk',
        downloadUrl: 'http://127.0.0.1:${server.port}/redirect',
        size: payload.length,
        sha256Digest: expectedHash,
      );
      final release = ReleaseInfo(
        tagName: '3.3.8',
        htmlUrl: mirarrReleasesPageUrl,
        assets: [asset],
      );

      final progressEvents = <DownloadProgress>[];
      var verifyingCalled = false;
      final file = await updater.downloadAndVerifyAndroidApk(
        release,
        asset,
        onProgress: progressEvents.add,
        onVerifying: () => verifyingCalled = true,
      );

      expect(await file.exists(), isTrue);
      expect(await file.readAsBytes(), payload);
      expect(verifyingCalled, isTrue);
      expect(progressEvents.isNotEmpty, isTrue);
      expect(progressEvents.last.receivedBytes, payload.length);
      expect(progressEvents.last.fraction, 1.0);
    });

    test('deletes corrupt file on SHA-256 mismatch', () async {
      final payload = _fakeZipBytes();
      server.listen((req) async {
        req.response.headers.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final updater = AppUpdater(
        platformOverride: UpdatePlatform.android,
        tempDirProvider: () async => tempDir,
      );
      final asset = ReleaseAsset(
        name: 'app-release.apk',
        downloadUrl: 'http://127.0.0.1:${server.port}/bad-hash',
        size: payload.length,
        sha256Digest:
            'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
      );
      final release = ReleaseInfo(
        tagName: '3.3.8',
        htmlUrl: mirarrReleasesPageUrl,
        assets: [asset],
      );

      await expectLater(
        updater.downloadAndVerifyAndroidApk(
          release,
          asset,
          onProgress: (_) {},
          onVerifying: () {},
        ),
        throwsA(isA<UpdateException>()),
      );

      final updatesDir = Directory(p.join(tempDir.path, 'updates'));
      expect(await updatesDir.list().toList(), isEmpty);
    });

    test('rejects HTML page disguised as APK (missing zip magic)', () async {
      final htmlBytes = utf8.encode('<html>not an apk</html>');
      server.listen((req) async {
        req.response.headers.contentLength = htmlBytes.length;
        req.response.add(htmlBytes);
        await req.response.close();
      });

      final updater = AppUpdater(
        platformOverride: UpdatePlatform.android,
        tempDirProvider: () async => tempDir,
      );
      final asset = ReleaseAsset(
        name: 'app-release.apk',
        downloadUrl: 'http://127.0.0.1:${server.port}/fake.apk',
        size: htmlBytes.length,
      );
      final release = ReleaseInfo(
        tagName: '3.3.8',
        htmlUrl: mirarrReleasesPageUrl,
        assets: [asset],
      );

      await expectLater(
        updater.downloadAndVerifyAndroidApk(
          release,
          asset,
          onProgress: (_) {},
          onVerifying: () {},
        ),
        throwsA(isA<UpdateException>()),
      );
    });

    test('fails cleanly on HTTP error status and size mismatch', () async {
      server.listen((req) async {
        if (req.uri.path == '/404') {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
        final data = _fakeZipBytes();
        req.response.headers.contentLength = data.length;
        req.response.add(data);
        await req.response.close();
      });

      final updater = AppUpdater(platformOverride: UpdatePlatform.windows);
      final dest = File(p.join(tempDir.path, 'out.zip'));

      await expectLater(
        updater.downloadAsset(
          ReleaseAsset(
            name: 'mirarr-windows.zip',
            downloadUrl: 'http://127.0.0.1:${server.port}/404',
          ),
          dest,
          onProgress: (_) {},
        ),
        throwsA(
          isA<UpdateException>().having((e) => e.retryable, 'retryable', false),
        ),
      );

      await expectLater(
        updater.downloadAsset(
          ReleaseAsset(
            name: 'mirarr-windows.zip',
            downloadUrl: 'http://127.0.0.1:${server.port}/ok',
            size: 999999,
          ),
          dest,
          onProgress: (_) {},
        ),
        throwsA(isA<UpdateException>()),
      );
      expect(await dest.exists(), isFalse);
    });

    test('rejects non-HTTPS non-loopback download URLs', () async {
      final updater = AppUpdater(platformOverride: UpdatePlatform.windows);
      final dest = File(p.join(tempDir.path, 'out.zip'));

      await expectLater(
        updater.downloadAsset(
          const ReleaseAsset(
            name: 'mirarr-windows.zip',
            downloadUrl: 'http://evil.example.com/mirarr-windows.zip',
          ),
          dest,
          onProgress: (_) {},
        ),
        throwsA(
          isA<UpdateException>().having((e) => e.retryable, 'retryable', false),
        ),
      );
    });

    test('cancelling mid-download throws UpdateCancelledException and cleans up',
        () async {
      final client = http.Client();
      final token = UpdateCancelToken();
      server.listen((req) async {
        req.response.bufferOutput = false;
        req.response.headers.chunkedTransferEncoding = true;
        req.response.add(_fakeZipBytes(List<int>.filled(512, 7)));
        await req.response.flush();
        await Future<void>.delayed(const Duration(seconds: 5));
        try {
          await req.response.close();
        } catch (_) {}
      });

      final updater = AppUpdater(
        httpClient: client,
        platformOverride: UpdatePlatform.windows,
      );
      final dest = File(p.join(tempDir.path, 'cancel.zip'));

      await expectLater(
        updater.downloadAsset(
          ReleaseAsset(
            name: 'mirarr-windows.zip',
            downloadUrl: 'http://127.0.0.1:${server.port}/slow',
            size: 100000,
          ),
          dest,
          cancelToken: token,
          onProgress: (progress) {
            if (progress.receivedBytes > 0) {
              token.cancel();
            }
          },
        ),
        throwsA(isA<UpdateCancelledException>()),
      );

      expect(await dest.exists(), isFalse);
      client.close();
    });

    test('cancelling while waiting for headers aborts promptly on injected client',
        () async {
      final token = UpdateCancelToken();
      final client = _HangingSendClient(
        onSend: () {
          Future<void>.delayed(
            const Duration(milliseconds: 20),
            token.cancel,
          );
        },
      );
      final updater = AppUpdater(
        httpClient: client,
        platformOverride: UpdatePlatform.windows,
      );
      final dest = File(p.join(tempDir.path, 'hang.zip'));

      await expectLater(
        updater
            .downloadAsset(
              const ReleaseAsset(
                name: 'mirarr-windows.zip',
                downloadUrl: 'https://example.com/hang.zip',
              ),
              dest,
              cancelToken: token,
              idleTimeout: const Duration(seconds: 10),
              onProgress: (_) {},
            )
            .timeout(const Duration(seconds: 2)),
        throwsA(isA<UpdateCancelledException>()),
      );
      expect(await dest.exists(), isFalse);
    });

    test(
        'swallows late sendFuture error after header-wait cancel without unhandled exception',
        () async {
      final token = UpdateCancelToken();
      final dest = File(p.join(tempDir.path, 'cancel_late_err.zip'));

      final unhandledErrors = <Object>[];
      final bodyDone = Completer<void>();
      Object? bodyFailure;
      StackTrace? bodyStack;

      runZonedGuarded(() async {
        try {
          final sendCompleter = Completer<http.StreamedResponse>();
          final sendStarted = Completer<void>();
          final client = _ControlledSendClient(
            onSend: () {
              if (!sendStarted.isCompleted) {
                sendStarted.complete();
              }
              return sendCompleter.future;
            },
          );
          final updater = AppUpdater(
            httpClient: client,
            platformOverride: UpdatePlatform.windows,
          );

          final downloadFuture = updater.downloadAsset(
            const ReleaseAsset(
              name: 'mirarr-windows.zip',
              downloadUrl: 'https://example.com/late-err.zip',
            ),
            dest,
            cancelToken: token,
            idleTimeout: const Duration(seconds: 10),
            onProgress: (_) {},
          );

          await sendStarted.future.timeout(const Duration(seconds: 2));
          token.cancel();

          await expectLater(
            downloadFuture,
            throwsA(isA<UpdateCancelledException>()),
          );

          sendCompleter.completeError(
            http.ClientException('Connection closed after cancel'),
          );
          await Future<void>.delayed(const Duration(milliseconds: 30));
        } catch (e, st) {
          bodyFailure = e;
          bodyStack = st;
        } finally {
          if (!bodyDone.isCompleted) bodyDone.complete();
        }
      }, (error, _) {
        unhandledErrors.add(error);
      });

      await bodyDone.future.timeout(const Duration(seconds: 5));
      if (bodyFailure != null) {
        Error.throwWithStackTrace(bodyFailure!, bodyStack!);
      }
      expect(unhandledErrors, isEmpty);
      expect(await dest.exists(), isFalse);
    });

    test(
        'cancels late StreamedResponse stream when sendFuture resolves after header-wait cancel',
        () async {
      final token = UpdateCancelToken();
      final dest = File(p.join(tempDir.path, 'cancel_late_res.zip'));

      final unhandledErrors = <Object>[];
      final bodyDone = Completer<void>();
      Object? bodyFailure;
      StackTrace? bodyStack;
      var wasStreamCancelled = false;

      runZonedGuarded(() async {
        try {
          final sendCompleter = Completer<http.StreamedResponse>();
          final sendStarted = Completer<void>();
          final streamCancelled = Completer<void>();
          final controller = StreamController<List<int>>(
            onCancel: () {
              wasStreamCancelled = true;
              if (!streamCancelled.isCompleted) {
                streamCancelled.complete();
              }
            },
          );
          final client = _ControlledSendClient(
            onSend: () {
              if (!sendStarted.isCompleted) {
                sendStarted.complete();
              }
              return sendCompleter.future;
            },
          );
          final updater = AppUpdater(
            httpClient: client,
            platformOverride: UpdatePlatform.windows,
          );

          final downloadFuture = updater.downloadAsset(
            const ReleaseAsset(
              name: 'mirarr-windows.zip',
              downloadUrl: 'https://example.com/late-res.zip',
            ),
            dest,
            cancelToken: token,
            idleTimeout: const Duration(seconds: 10),
            onProgress: (_) {},
          );

          await sendStarted.future.timeout(const Duration(seconds: 2));
          token.cancel();

          await expectLater(
            downloadFuture,
            throwsA(isA<UpdateCancelledException>()),
          );

          sendCompleter.complete(
            http.StreamedResponse(controller.stream, 200),
          );

          await streamCancelled.future.timeout(const Duration(seconds: 2));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await controller.close();
        } catch (e, st) {
          bodyFailure = e;
          bodyStack = st;
        } finally {
          if (!bodyDone.isCompleted) bodyDone.complete();
        }
      }, (error, _) {
        unhandledErrors.add(error);
      });

      await bodyDone.future.timeout(const Duration(seconds: 5));
      if (bodyFailure != null) {
        Error.throwWithStackTrace(bodyFailure!, bodyStack!);
      }
      expect(wasStreamCancelled, isTrue);
      expect(unhandledErrors, isEmpty);
      expect(await dest.exists(), isFalse);
    });

    test(
        'swallows late sendFuture error and cancels late stream after header-wait timeout',
        () async {
      final dest = File(p.join(tempDir.path, 'timeout_late.zip'));
      final unhandledErrors = <Object>[];
      final bodyDone = Completer<void>();
      Object? bodyFailure;
      StackTrace? bodyStack;
      var wasStreamCancelled = false;

      runZonedGuarded(() async {
        try {
          final errCompleter = Completer<http.StreamedResponse>();
          final resCompleter = Completer<http.StreamedResponse>();
          final streamCancelled = Completer<void>();
          final controller = StreamController<List<int>>(
            onCancel: () {
              wasStreamCancelled = true;
              if (!streamCancelled.isCompleted) {
                streamCancelled.complete();
              }
            },
          );

          final errUpdater = AppUpdater(
            httpClient: _ControlledSendClient(onSend: () => errCompleter.future),
            platformOverride: UpdatePlatform.windows,
          );
          await expectLater(
            errUpdater.downloadAsset(
              const ReleaseAsset(
                name: 'mirarr-windows.zip',
                downloadUrl: 'https://example.com/timeout-err.zip',
              ),
              dest,
              idleTimeout: const Duration(milliseconds: 40),
              onProgress: (_) {},
            ),
            throwsA(
              isA<UpdateException>()
                  .having((e) => e.message, 'message', contains('timed out')),
            ),
          );
          errCompleter.completeError(
            http.ClientException('Late timeout error'),
          );

          final resUpdater = AppUpdater(
            httpClient: _ControlledSendClient(onSend: () => resCompleter.future),
            platformOverride: UpdatePlatform.windows,
          );
          await expectLater(
            resUpdater.downloadAsset(
              const ReleaseAsset(
                name: 'mirarr-windows.zip',
                downloadUrl: 'https://example.com/timeout-res.zip',
              ),
              dest,
              idleTimeout: const Duration(milliseconds: 40),
              onProgress: (_) {},
            ),
            throwsA(
              isA<UpdateException>()
                  .having((e) => e.message, 'message', contains('timed out')),
            ),
          );
          resCompleter.complete(http.StreamedResponse(controller.stream, 200));

          await streamCancelled.future.timeout(const Duration(seconds: 2));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await controller.close();
        } catch (e, st) {
          bodyFailure = e;
          bodyStack = st;
        } finally {
          if (!bodyDone.isCompleted) bodyDone.complete();
        }
      }, (error, _) {
        unhandledErrors.add(error);
      });

      await bodyDone.future.timeout(const Duration(seconds: 5));
      if (bodyFailure != null) {
        Error.throwWithStackTrace(bodyFailure!, bodyStack!);
      }
      expect(wasStreamCancelled, isTrue);
      expect(unhandledErrors, isEmpty);
      expect(await dest.exists(), isFalse);
    });

    test(
        'cancels StreamedResponse exactly once on same-turn cancel and sendFuture resolve race',
        () async {
      final token = UpdateCancelToken();
      final dest = File(p.join(tempDir.path, 'cancel_same_turn.zip'));
      final unhandledErrors = <Object>[];
      final bodyDone = Completer<void>();
      Object? bodyFailure;
      StackTrace? bodyStack;
      var cancelCount = 0;

      runZonedGuarded(() async {
        try {
          final sendCompleter = Completer<http.StreamedResponse>.sync();
          final sendStarted = Completer<void>();
          final streamCancelled = Completer<void>();
          final controller = StreamController<List<int>>(
            onCancel: () {
              cancelCount++;
              if (!streamCancelled.isCompleted) {
                streamCancelled.complete();
              }
            },
          );
          final updater = AppUpdater(
            httpClient: _ControlledSendClient(
              onSend: () {
                if (!sendStarted.isCompleted) sendStarted.complete();
                return sendCompleter.future;
              },
            ),
            platformOverride: UpdatePlatform.windows,
          );

          final downloadFuture = updater.downloadAsset(
            const ReleaseAsset(
              name: 'mirarr-windows.zip',
              downloadUrl: 'https://example.com/same-turn.zip',
            ),
            dest,
            cancelToken: token,
            idleTimeout: const Duration(seconds: 10),
            onProgress: (_) {},
          );

          await sendStarted.future.timeout(const Duration(seconds: 2));
          // Trigger cancel and resolve sendFuture synchronously in the same turn.
          token.cancel();
          sendCompleter.complete(
            http.StreamedResponse(controller.stream, 200),
          );

          await expectLater(
            downloadFuture,
            throwsA(isA<UpdateCancelledException>()),
          );
          await streamCancelled.future.timeout(const Duration(seconds: 2));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await controller.close();
        } catch (e, st) {
          bodyFailure = e;
          bodyStack = st;
        } finally {
          if (!bodyDone.isCompleted) bodyDone.complete();
        }
      }, (error, _) {
        unhandledErrors.add(error);
      });

      await bodyDone.future.timeout(const Duration(seconds: 5));
      if (bodyFailure != null) {
        Error.throwWithStackTrace(bodyFailure!, bodyStack!);
      }
      expect(cancelCount, 1);
      expect(unhandledErrors, isEmpty);
      expect(await dest.exists(), isFalse);
    });

    test(
        'swallows late error and cancels late stream on redirect hop header-wait cancel',
        () async {
      final dest = File(p.join(tempDir.path, 'redirect_cancel.zip'));
      final unhandledErrors = <Object>[];
      final bodyDone = Completer<void>();
      Object? bodyFailure;
      StackTrace? bodyStack;
      var cancelCount = 0;

      runZonedGuarded(() async {
        try {
          Future<void> runRedirectCancelCase({
            required void Function(Completer<http.StreamedResponse> hop2) settleHop2,
          }) async {
            final token = UpdateCancelToken();
            final hop2Completer = Completer<http.StreamedResponse>();
            final hop2Started = Completer<void>();
            var hop = 0;
            final client = _ControlledSendClient(
              onSend: () {
                hop++;
                if (hop == 1) {
                  return Future<http.StreamedResponse>.value(
                    http.StreamedResponse(
                      const Stream<List<int>>.empty(),
                      302,
                      headers: {'location': 'https://example.com/hop2.zip'},
                    ),
                  );
                }
                if (!hop2Started.isCompleted) hop2Started.complete();
                return hop2Completer.future;
              },
            );
            final updater = AppUpdater(
              httpClient: client,
              platformOverride: UpdatePlatform.windows,
            );
            final downloadFuture = updater.downloadAsset(
              const ReleaseAsset(
                name: 'mirarr-windows.zip',
                downloadUrl: 'https://example.com/hop1.zip',
              ),
              dest,
              cancelToken: token,
              idleTimeout: const Duration(seconds: 10),
              onProgress: (_) {},
            );
            await hop2Started.future.timeout(const Duration(seconds: 2));
            token.cancel();
            await expectLater(
              downloadFuture,
              throwsA(isA<UpdateCancelledException>()),
            );
            settleHop2(hop2Completer);
          }

          await runRedirectCancelCase(
            settleHop2: (hop2) => hop2.completeError(
              http.ClientException('Redirect hop error after cancel'),
            ),
          );

          final streamCancelled = Completer<void>();
          final controller = StreamController<List<int>>(
            onCancel: () {
              cancelCount++;
              if (!streamCancelled.isCompleted) {
                streamCancelled.complete();
              }
            },
          );
          await runRedirectCancelCase(
            settleHop2: (hop2) => hop2.complete(
              http.StreamedResponse(controller.stream, 200),
            ),
          );
          await streamCancelled.future.timeout(const Duration(seconds: 2));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await controller.close();
        } catch (e, st) {
          bodyFailure = e;
          bodyStack = st;
        } finally {
          if (!bodyDone.isCompleted) bodyDone.complete();
        }
      }, (error, _) {
        unhandledErrors.add(error);
      });

      await bodyDone.future.timeout(const Duration(seconds: 5));
      if (bodyFailure != null) {
        Error.throwWithStackTrace(bodyFailure!, bodyStack!);
      }
      expect(cancelCount, 1);
      expect(unhandledErrors, isEmpty);
      expect(await dest.exists(), isFalse);
    });

    test('rejects HTTPS to HTTP redirect downgrade and redirect loops',
        () async {
      final downgradeClient = _RedirectingClient((request) {
        if (request.url.scheme == 'https') {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {'location': 'http://evil.example.com/file.zip'},
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(_fakeZipBytes()),
          200,
        );
      });
      final downgradeUpdater = AppUpdater(
        httpClient: downgradeClient,
        platformOverride: UpdatePlatform.windows,
      );
      final dest = File(p.join(tempDir.path, 'downgrade.zip'));

      await expectLater(
        downgradeUpdater.downloadAsset(
          const ReleaseAsset(
            name: 'mirarr-windows.zip',
            downloadUrl: 'https://example.com/start.zip',
          ),
          dest,
          onProgress: (_) {},
        ),
        throwsA(
          isA<UpdateException>()
              .having((e) => e.retryable, 'retryable', false)
              .having((e) => e.message, 'message', contains('insecure')),
        ),
      );

      final loopClient = _RedirectingClient((request) {
        return http.StreamedResponse(
          const Stream<List<int>>.empty(),
          302,
          headers: {'location': '/loop'},
        );
      });
      final loopUpdater = AppUpdater(
        httpClient: loopClient,
        platformOverride: UpdatePlatform.windows,
      );

      await expectLater(
        loopUpdater.downloadAsset(
          const ReleaseAsset(
            name: 'mirarr-windows.zip',
            downloadUrl: 'https://example.com/loop',
          ),
          dest,
          onProgress: (_) {},
        ),
        throwsA(
          isA<UpdateException>()
              .having((e) => e.retryable, 'retryable', false)
              .having((e) => e.message, 'message', contains('Too many redirects')),
        ),
      );
    });

    test('follows relative redirects and cleans up cancel listeners', () async {
      final payload = _fakeZipBytes();
      final client = _RedirectingClient((request) {
        if (request.url.path == '/start') {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {'location': '/final/file.zip'},
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(payload),
          200,
          contentLength: payload.length,
        );
      });
      final token = UpdateCancelToken();
      final updater = AppUpdater(
        httpClient: client,
        platformOverride: UpdatePlatform.windows,
      );
      final dest = File(p.join(tempDir.path, 'rel.zip'));

      final downloaded = await updater.downloadAsset(
        ReleaseAsset(
          name: 'mirarr-windows.zip',
          downloadUrl: 'https://example.com/start',
          size: payload.length,
        ),
        dest,
        cancelToken: token,
        onProgress: (_) {},
      );
      expect(await downloaded.readAsBytes(), payload);

      // Cancelling after completion should be a no-op and leave the client open.
      token.cancel();
      expect(client.closed, isFalse);
    });

    test('cleanupOldAndroidUpdates deletes stale APKs and keeps current',
        () async {
      final updatesDir = Directory(p.join(tempDir.path, 'updates'));
      await updatesDir.create();
      final oldApk = File(p.join(updatesDir.path, 'mirarr-update-3.3.6.apk'));
      final keepApk = File(p.join(updatesDir.path, 'mirarr-update-3.3.8.apk'));
      final otherFile = File(p.join(updatesDir.path, 'notes.txt'));
      await oldApk.writeAsString('old');
      await keepApk.writeAsString('new');
      await otherFile.writeAsString('keep');

      final updater = AppUpdater(platformOverride: UpdatePlatform.android);
      await updater.cleanupOldAndroidUpdates(updatesDir, keepPath: keepApk.path);

      expect(await oldApk.exists(), isFalse);
      expect(await keepApk.exists(), isTrue);
      expect(await otherFile.exists(), isTrue);
    });

    test('Windows end-to-end orchestration prepares payload and launches updater',
        () async {
      final payload = _fakeZipBytes();
      server.listen((req) async {
        req.response.headers.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      final installDir = Directory(p.join(tempDir.path, 'MirarrApp'));
      await installDir.create();
      final fakeExe = File(p.join(installDir.path, 'Mirarr.exe'));
      await fakeExe.writeAsString('old-exe');

      final stagingBase = Directory(p.join(tempDir.path, 'staging'));
      await stagingBase.create();

      Directory? launchedSource;
      Directory? launchedTarget;
      String? launchedExeName;
      var exited = false;
      final events = <String>[];

      final updater = AppUpdater(
        platformOverride: UpdatePlatform.windows,
        tempDirProvider: () async => stagingBase,
        resolvedExecutableOverride: fakeExe.path,
        environmentOverride: const <String, String>{},
        zipExtractor: (zipFile, extractDir) async {
          await extractDir.create(recursive: true);
          await File(p.join(extractDir.path, 'Mirarr.exe'))
              .writeAsString('new-exe');
          await Directory(p.join(extractDir.path, 'data')).create();
        },
        windowsUpdaterLauncher: ({
          required Directory sourceDir,
          required Directory targetDir,
          required String exeName,
          required Directory stagingDir,
        }) async {
          launchedSource = sourceDir;
          launchedTarget = targetDir;
          launchedExeName = exeName;
        },
        exitProcessOverride: () => exited = true,
      );

      final asset = ReleaseAsset(
        name: 'mirarr-windows.zip',
        downloadUrl: 'http://127.0.0.1:${server.port}/mirarr-windows.zip',
        size: payload.length,
      );
      final release = ReleaseInfo(
        tagName: '3.3.8',
        htmlUrl: mirarrReleasesPageUrl,
        assets: [asset],
      );

      await updater.downloadPrepareAndLaunchWindowsUpdate(
        release,
        asset,
        onProgress: (_) {},
        onPreparing: () => events.add('preparing'),
        onApplying: () => events.add('applying'),
      );

      expect(events, ['preparing', 'applying']);
      expect(launchedSource, isNotNull);
      expect(launchedTarget?.path, installDir.path);
      expect(launchedExeName, 'Mirarr.exe');
      expect(exited, isTrue);
    });
  });

  group('Android MethodChannel integration', () {
    const channel = MethodChannel(mirarrUpdaterChannelName);

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('handles permissionRequired, started, and settings calls', () async {
      final calls = <MethodCall>[];
      var installResult = 'permission_required';
      var canInstall = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'canRequestPackageInstalls':
            return canInstall;
          case 'openInstallPermissionSettings':
            return true;
          case 'installApk':
            return installResult;
          default:
            return null;
        }
      });

      final updater = AppUpdater(
        methodChannel: channel,
        platformOverride: UpdatePlatform.android,
      );

      expect(await updater.canRequestAndroidPackageInstalls(), isFalse);
      expect(
        await updater.installAndroidApk('/cache/updates/app.apk'),
        AndroidInstallResult.permissionRequired,
      );
      expect(await updater.openAndroidInstallPermissionSettings(), isTrue);

      canInstall = true;
      installResult = 'started';
      expect(await updater.canRequestAndroidPackageInstalls(), isTrue);
      expect(
        await updater.installAndroidApk('/cache/updates/app.apk'),
        AndroidInstallResult.started,
      );

      expect(
        calls.map((c) => c.method).toList(),
        [
          'canRequestPackageInstalls',
          'installApk',
          'openInstallPermissionSettings',
          'canRequestPackageInstalls',
          'installApk',
        ],
      );
    });
  });
}

class _HangingSendClient extends http.BaseClient {
  _HangingSendClient({required this.onSend});

  final void Function() onSend;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    onSend();
    return Future<http.StreamedResponse>.delayed(
      const Duration(seconds: 30),
      () => http.StreamedResponse(const Stream<List<int>>.empty(), 200),
    );
  }
}

class _ControlledSendClient extends http.BaseClient {
  _ControlledSendClient({required this.onSend});

  final Future<http.StreamedResponse> Function() onSend;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return onSend();
  }
}

class _RedirectingClient extends http.BaseClient {
  _RedirectingClient(this._handler);

  final http.StreamedResponse Function(http.BaseRequest request) _handler;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return _handler(request);
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}
