import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const String mirarrReleasesApiUrl =
    'https://api.github.com/repos/mirarr-app/mirarr/releases/latest';
const String mirarrReleasesPageUrl =
    'https://github.com/mirarr-app/mirarr/releases/latest';
const String mirarrUpdaterChannelName = 'com.mirarrapp.Mirarr/app_updater';
const String mirarrAndroidAssetName = 'app-release.apk';
const String mirarrWindowsAssetName = 'mirarr-windows.zip';
const String mirarrWindowsDefaultExeName = 'Mirarr.exe';

enum UpdatePlatform {
  android,
  windows,
  unsupported,
}

enum AndroidInstallResult {
  started,
  permissionRequired,
}

class UpdateException implements Exception {
  UpdateException(this.message, {this.retryable = true});

  final String message;
  final bool retryable;

  @override
  String toString() => message;
}

class UpdateCancelledException implements Exception {
  const UpdateCancelledException();

  @override
  String toString() => 'Update cancelled.';
}

class DownloadProgress {
  const DownloadProgress({
    required this.receivedBytes,
    this.totalBytes,
  });

  final int receivedBytes;
  final int? totalBytes;

  double? get fraction {
    final total = totalBytes;
    if (total == null || total <= 0) return null;
    final ratio = receivedBytes / total;
    if (ratio < 0) return 0;
    if (ratio > 1) return 1;
    return ratio;
  }
}

class UpdateCancelToken {
  bool _isCancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _isCancelled;

  void onCancel(void Function() listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final callbacks = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final callback in callbacks) {
      callback();
    }
  }
}

class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    this.size,
    this.contentType,
    this.sha256Digest,
  });

  final String name;
  final String downloadUrl;
  final int? size;
  final String? contentType;
  final String? sha256Digest;

  factory ReleaseAsset.fromJson(Map<String, dynamic> json) {
    String? sha256Digest;
    final rawDigest = json['digest'];
    if (rawDigest is String) {
      final trimmed = rawDigest.trim();
      const prefix = 'sha256:';
      if (trimmed.toLowerCase().startsWith(prefix)) {
        final hex = trimmed.substring(prefix.length).trim().toLowerCase();
        if (RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) {
          sha256Digest = hex;
        }
      }
    }

    final rawSize = json['size'];
    final size = rawSize is int
        ? (rawSize >= 0 ? rawSize : null)
        : (rawSize is num && rawSize >= 0 ? rawSize.toInt() : null);

    return ReleaseAsset(
      name: (json['name'] as String? ?? '').trim(),
      downloadUrl: (json['browser_download_url'] as String? ?? '').trim(),
      size: size,
      contentType: json['content_type'] as String?,
      sha256Digest: sha256Digest,
    );
  }
}

class ReleaseInfo {
  const ReleaseInfo({
    required this.tagName,
    required this.htmlUrl,
    required this.assets,
  });

  final String tagName;
  final String htmlUrl;
  final List<ReleaseAsset> assets;

  factory ReleaseInfo.fromJson(Map<String, dynamic> json) {
    final tagName = (json['tag_name'] as String? ?? '').trim();
    final rawHtmlUrl = (json['html_url'] as String? ?? '').trim();
    final rawAssets = json['assets'];
    final assets = <ReleaseAsset>[];
    if (rawAssets is List) {
      for (final item in rawAssets) {
        if (item is Map<String, dynamic>) {
          final asset = ReleaseAsset.fromJson(item);
          if (asset.name.isNotEmpty && asset.downloadUrl.isNotEmpty) {
            assets.add(asset);
          }
        } else if (item is Map) {
          final asset = ReleaseAsset.fromJson(Map<String, dynamic>.from(item));
          if (asset.name.isNotEmpty && asset.downloadUrl.isNotEmpty) {
            assets.add(asset);
          }
        }
      }
    }

    return ReleaseInfo(
      tagName: tagName,
      htmlUrl: rawHtmlUrl.isNotEmpty ? rawHtmlUrl : mirarrReleasesPageUrl,
      assets: assets,
    );
  }
}

/// Compares semantic versions like `3.3.7`, `v3.3.8`, `3.3.8+1`, `3.3.8-beta`.
bool isNewerVersion(String currentVersion, String latestVersion) {
  ({List<int> core, bool hasPrerelease})? parseVersion(String version) {
    final trimmed = version.trim();
    if (trimmed.isEmpty) return null;
    final withoutPrefix = trimmed.replaceFirst(RegExp(r'^[vV]'), '');
    final withoutBuild = withoutPrefix.split('+').first;
    final dashIndex = withoutBuild.indexOf('-');
    final coreString =
        dashIndex >= 0 ? withoutBuild.substring(0, dashIndex) : withoutBuild;
    final hasPrerelease =
        dashIndex >= 0 && withoutBuild.substring(dashIndex + 1).isNotEmpty;

    final rawParts = coreString.split('.');
    if (rawParts.isEmpty || rawParts.every((part) => part.isEmpty)) {
      return null;
    }

    final parts = <int>[];
    for (final rawPart in rawParts) {
      if (rawPart.isEmpty) return null;
      final parsed = int.tryParse(rawPart);
      if (parsed == null || parsed < 0) return null;
      parts.add(parsed);
    }
    while (parts.length < 3) {
      parts.add(0);
    }
    return (core: parts, hasPrerelease: hasPrerelease);
  }

  final current = parseVersion(currentVersion);
  final latest = parseVersion(latestVersion);
  if (current == null || latest == null) return false;

  final maxLen = current.core.length > latest.core.length
      ? current.core.length
      : latest.core.length;

  for (int i = 0; i < maxLen; i++) {
    final curPart = i < current.core.length ? current.core[i] : 0;
    final latPart = i < latest.core.length ? latest.core[i] : 0;
    if (latPart > curPart) return true;
    if (latPart < curPart) return false;
  }
  // Core numbers match: a stable release is newer than a prerelease.
  return current.hasPrerelease && !latest.hasPrerelease;
}

/// Selects the appropriate release asset for the current platform.
ReleaseAsset? selectUpdateAsset(
  ReleaseInfo release, {
  required UpdatePlatform platform,
  List<String> supportedAbis = const [],
}) {
  switch (platform) {
    case UpdatePlatform.android:
      final apkAssets = release.assets
          .where((asset) => asset.name.toLowerCase().endsWith('.apk'))
          .toList();
      if (apkAssets.isEmpty) return null;

      for (final asset in apkAssets) {
        if (asset.name.toLowerCase() == mirarrAndroidAssetName) {
          return asset;
        }
      }

      for (final asset in apkAssets) {
        final lower = asset.name.toLowerCase();
        if (lower.contains('universal')) {
          return asset;
        }
      }

      for (final abi in supportedAbis) {
        final normalizedAbi = abi.toLowerCase();
        for (final asset in apkAssets) {
          if (asset.name.toLowerCase().contains(normalizedAbi)) {
            return asset;
          }
        }
      }

      for (final asset in apkAssets) {
        if (asset.name.toLowerCase().contains('release')) {
          return asset;
        }
      }

      return apkAssets.first;

    case UpdatePlatform.windows:
      final zipAssets = release.assets
          .where((asset) => asset.name.toLowerCase().endsWith('.zip'))
          .toList();
      if (zipAssets.isEmpty) return null;

      for (final asset in zipAssets) {
        if (asset.name.toLowerCase() == mirarrWindowsAssetName) {
          return asset;
        }
      }

      for (final asset in zipAssets) {
        final lower = asset.name.toLowerCase();
        final looksOtherPlatform = lower.contains('linux') ||
            lower.contains('macos') ||
            lower.contains('darwin') ||
            lower.contains('android') ||
            lower.contains('ios');
        if (!looksOtherPlatform &&
            (lower.contains('windows') || lower.contains('win'))) {
          return asset;
        }
      }

      return null;

    case UpdatePlatform.unsupported:
      return null;
  }
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

String sanitizeVersionForFileName(String version) {
  final sanitized = version.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  return sanitized.isEmpty ? 'latest' : sanitized;
}

/// Checks whether [file] starts with a ZIP local file header (`PK\x03\x04`).
/// Both Windows release ZIPs and Android APKs are ZIP archives.
Future<bool> hasZipArchiveMagic(File file) async {
  if (!await file.exists()) return false;
  final raf = await file.open();
  try {
    final header = await raf.read(4);
    if (header.length < 4) return false;
    return header[0] == 0x50 &&
        header[1] == 0x4B &&
        header[2] == 0x03 &&
        header[3] == 0x04;
  } finally {
    await raf.close();
  }
}

Future<String> computeFileSha256(File file) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString().toLowerCase();
}

/// Resolves the directory inside [extractDir] that contains the Windows app
/// payload. Handles both flat zips (as produced by CI `Compress-Archive -Path *`)
/// and zips wrapped in a single top-level directory.
Future<Directory> resolveWindowsPayloadRoot(
  Directory extractDir, {
  String exeName = mirarrWindowsDefaultExeName,
}) async {
  Future<bool> isValidPayloadDir(Directory dir) async {
    final candidateNames = <String>{
      exeName,
      mirarrWindowsDefaultExeName,
    };
    bool hasExe = false;
    for (final name in candidateNames) {
      if (await File(p.join(dir.path, name)).exists()) {
        hasExe = true;
        break;
      }
    }
    if (!hasExe) return false;
    return Directory(p.join(dir.path, 'data')).exists();
  }

  if (await isValidPayloadDir(extractDir)) {
    return extractDir;
  }

  final entries = await extractDir.list(followLinks: false).toList();
  final meaningfulDirs = <Directory>[];
  bool hasMeaningfulFiles = false;

  for (final entity in entries) {
    final name = p.basename(entity.path);
    if (name == '__MACOSX' || name == '.DS_Store') continue;
    if (entity is Directory) {
      meaningfulDirs.add(entity);
    } else if (entity is File) {
      hasMeaningfulFiles = true;
    }
  }

  if (!hasMeaningfulFiles && meaningfulDirs.length == 1) {
    final nested = meaningfulDirs.first;
    if (await isValidPayloadDir(nested)) {
      return nested;
    }
  }

  throw UpdateException(
    'Downloaded update archive does not contain a valid Mirarr Windows installation ($exeName and data folder).',
    retryable: true,
  );
}

String _normalizeWindowsPathForComparison(String rawPath) {
  var normalized = rawPath.trim().replaceAll('/', '\\');
  while (normalized.length > 3 && normalized.endsWith('\\')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  if (RegExp(r'^[a-zA-Z]:$').hasMatch(normalized)) {
    normalized = '$normalized\\';
  }
  return normalized.toLowerCase();
}

/// Returns true if [targetDir] is a drive root or a well-known Windows system
/// or user shell directory where replacing all contents would be destructive.
bool isUnsafeWindowsInstallDir(
  String targetDir, {
  Map<String, String>? environment,
}) {
  final trimmed = targetDir.trim();
  if (trimmed.isEmpty) return true;

  final normalized = _normalizeWindowsPathForComparison(trimmed);
  if (normalized == '\\' ||
      normalized == '/' ||
      RegExp(r'^[a-z]:\\$').hasMatch(normalized) ||
      RegExp(r'^\\\\[^\\]+\\[^\\]+$').hasMatch(normalized)) {
    return true;
  }

  final env = environment ?? Platform.environment;
  final ciEnv = <String, String>{};
  for (final entry in env.entries) {
    ciEnv[entry.key.toLowerCase()] = entry.value;
  }

  final unsafePaths = <String>{};
  void addPath(String? path) {
    if (path != null && path.trim().isNotEmpty) {
      unsafePaths.add(_normalizeWindowsPathForComparison(path));
    }
  }

  addPath(ciEnv['systemroot']);
  addPath(ciEnv['windir']);
  addPath(ciEnv['programfiles']);
  addPath(ciEnv['programfiles(x86)']);
  addPath(ciEnv['programw6432']);
  addPath(ciEnv['programdata']);
  addPath(ciEnv['public']);
  addPath(ciEnv['systemdrive']);
  addPath(ciEnv['appdata']);
  addPath(ciEnv['localappdata']);
  addPath(ciEnv['temp']);
  addPath(ciEnv['tmp']);

  final userProfile = ciEnv['userprofile'];
  if (userProfile != null && userProfile.trim().isNotEmpty) {
    addPath(userProfile);
    for (final folder in const [
      'Desktop',
      'Downloads',
      'Documents',
      'Pictures',
      'Videos',
      'Music',
      'OneDrive',
    ]) {
      addPath('${userProfile.replaceAll('/', '\\').replaceFirst(RegExp(r'\\+$'), '')}\\$folder');
    }
  }

  return unsafePaths.contains(normalized);
}

Future<bool> isDirectoryWritable(Directory dir) async {
  if (!await dir.exists()) return false;
  final probeName =
      '.mirarr_write_test_${DateTime.now().microsecondsSinceEpoch}';
  final probeFile = File(p.join(dir.path, probeName));
  try {
    await probeFile.writeAsString('', flush: true);
    await probeFile.delete();
    return true;
  } on FileSystemException {
    try {
      if (await probeFile.exists()) {
        await probeFile.delete();
      }
    } catch (_) {}
    return false;
  }
}

/// ASCII-only PowerShell script that extracts `$env:MIRARR_ZIP_PATH` into
/// `$env:MIRARR_EXTRACT_DIR` using `ZipFile` with Zip Slip protection.
String buildWindowsExtractScript() {
  return r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$zipPath = $env:MIRARR_ZIP_PATH
$destDir = $env:MIRARR_EXTRACT_DIR

if ([string]::IsNullOrWhiteSpace($zipPath) -or -not (Test-Path -LiteralPath $zipPath -PathType Leaf)) {
    throw 'Update archive file not found.'
}
if ([string]::IsNullOrWhiteSpace($destDir)) {
    throw 'Extraction destination path is empty.'
}

if (Test-Path -LiteralPath $destDir) {
    Remove-Item -LiteralPath $destDir -Recurse -Force
}
New-Item -ItemType Directory -Path $destDir -Force | Out-Null

$fullDest = [System.IO.Path]::GetFullPath($destDir)
$sep = [System.IO.Path]::DirectorySeparatorChar
$fullDestTrimmed = $fullDest.TrimEnd($sep)
$fullDestWithSep = $fullDestTrimmed + $sep

$archive = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
try {
    foreach ($entry in $archive.Entries) {
        if ([string]::IsNullOrEmpty($entry.FullName)) {
            continue
        }
        $targetPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($fullDestWithSep, $entry.FullName))
        $isInside = $targetPath.StartsWith($fullDestWithSep, [System.StringComparison]::OrdinalIgnoreCase) -or
            ($targetPath.Equals($fullDestTrimmed, [System.StringComparison]::OrdinalIgnoreCase))
        if (-not $isInside) {
            throw ("Unsafe archive entry path: " + $entry.FullName)
        }

        if ([string]::IsNullOrEmpty($entry.Name) -or $entry.FullName.EndsWith('/') -or $entry.FullName.EndsWith('\')) {
            New-Item -ItemType Directory -Path $targetPath -Force | Out-Null
        } else {
            $parentDir = [System.IO.Path]::GetDirectoryName($targetPath)
            if (-not [string]::IsNullOrWhiteSpace($parentDir) -and -not (Test-Path -LiteralPath $parentDir)) {
                New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
            }
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $targetPath, $true)
        }
    }
} finally {
    $archive.Dispose()
}
''';
}

/// ASCII-only PowerShell script that waits for the running Mirarr process to
/// exit, replaces the contents of `targetDir` with `sourceDir` (with backup and
/// rollback on failure), cleans up temp files, and relaunches the app.
String buildWindowsApplyScript() {
  return r'''
param(
    [Parameter(Mandatory = $true)]
    [string]$ConfigPath
)

$ErrorActionPreference = 'Stop'

$logPath = Join-Path ([System.IO.Path]::GetTempPath()) 'mirarr_update.log'

function Write-Log {
    param([string]$Message)
    try {
        $stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        Add-Content -LiteralPath $logPath -Value "[$stamp] $Message" -Encoding UTF8
    } catch {}
}

function Show-ErrorDialog {
    param([string]$Message)
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show(
            $Message,
            'Mirarr Update Failed',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    } catch {}
}

function Invoke-WithRetry {
    param(
        [scriptblock]$Action,
        [int]$MaxAttempts = 10,
        [int]$DelayMs = 500
    )
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        try {
            & $Action
            return
        } catch {
            if ($attempt -eq $MaxAttempts) {
                throw
            }
            Start-Sleep -Milliseconds $DelayMs
        }
    }
}

function Normalize-DirPath {
    param([string]$PathValue)
    $trimmed = $PathValue.Trim()
    if ($trimmed -match '^[a-zA-Z]:$') {
        $trimmed = $trimmed + '\'
    }
    $full = [System.IO.Path]::GetFullPath($trimmed)
    $root = [System.IO.Path]::GetPathRoot($full)
    if ($full.Equals($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $full
    }
    return $full.TrimEnd('\', '/')
}

function Test-IsUnsafeTargetDir {
    param([string]$PathValue)
    if ([string]::IsNullOrWhiteSpace($PathValue)) { return $true }
    $norm = (Normalize-DirPath $PathValue).ToLowerInvariant()
    $root = ([System.IO.Path]::GetPathRoot($norm)).ToLowerInvariant()
    if ($norm -eq $root -or $norm -eq $root.TrimEnd('\', '/')) { return $true }

    $unsafe = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($candidate in @(
        $env:SystemRoot,
        $env:windir,
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        $env:ProgramW6432,
        $env:ProgramData,
        $env:PUBLIC,
        $env:SystemDrive,
        $env:USERPROFILE,
        $env:APPDATA,
        $env:LOCALAPPDATA,
        $env:TEMP,
        $env:TMP
    )) {
        if (-not [string]::IsNullOrWhiteSpace($candidate)) {
            try {
                [void]$unsafe.Add((Normalize-DirPath $candidate).ToLowerInvariant())
            } catch {}
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
        foreach ($sub in @('Desktop', 'Downloads', 'Documents', 'Pictures', 'Videos', 'Music', 'OneDrive')) {
            try {
                [void]$unsafe.Add((Normalize-DirPath (Join-Path $env:USERPROFILE $sub)).ToLowerInvariant())
            } catch {}
        }
    }
    return $unsafe.Contains($norm)
}

function Test-SameVolume {
    param(
        [string]$PathA,
        [string]$PathB
    )
    $rootA = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($PathA))
    $rootB = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($PathB))
    return $rootA.Equals($rootB, [System.StringComparison]::OrdinalIgnoreCase)
}

function Copy-ItemSafe {
    param(
        [string]$SourcePath,
        [string]$DestinationPath,
        [bool]$IsDirectory
    )
    if ($IsDirectory) {
        if (Test-Path -LiteralPath $DestinationPath) {
            Remove-Item -LiteralPath $DestinationPath -Recurse -Force
        }
        Copy-Item -LiteralPath $SourcePath -Destination $DestinationPath -Recurse -Force
    } else {
        if (Test-Path -LiteralPath $DestinationPath -PathType Container) {
            Remove-Item -LiteralPath $DestinationPath -Recurse -Force
        }
        Copy-Item -LiteralPath $SourcePath -Destination $DestinationPath -Force
    }
}

function Remove-ItemSafe {
    param(
        [string]$PathValue,
        [bool]$IsDirectory
    )
    if (-not (Test-Path -LiteralPath $PathValue)) {
        return
    }
    if ($IsDirectory) {
        Remove-Item -LiteralPath $PathValue -Recurse -Force
    } else {
        Remove-Item -LiteralPath $PathValue -Force
    }
}

function Move-ItemCrossVolumeSafe {
    param(
        [string]$SourcePath,
        [string]$DestinationPath,
        [bool]$IsDirectory,
        [switch]$PreserveSourceOnCrossVolume
    )
    if (Test-SameVolume -PathA $SourcePath -PathB $DestinationPath) {
        if ($IsDirectory -and (Test-Path -LiteralPath $DestinationPath)) {
            Remove-Item -LiteralPath $DestinationPath -Recurse -Force
        } elseif (-not $IsDirectory -and (Test-Path -LiteralPath $DestinationPath -PathType Container)) {
            Remove-Item -LiteralPath $DestinationPath -Recurse -Force
        }
        Move-Item -LiteralPath $SourcePath -Destination $DestinationPath -Force
        return
    }
    Copy-ItemSafe -SourcePath $SourcePath -DestinationPath $DestinationPath -IsDirectory $IsDirectory
    if (-not $PreserveSourceOnCrossVolume) {
        Remove-ItemSafe -PathValue $SourcePath -IsDirectory $IsDirectory
    }
}

$backupDir = $null
$stagingDir = $null
$targetDir = $null
$installStarted = $false
$backupCreated = $false
$needsRollback = $false
$backupPreserved = $false

try {
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        throw "Update configuration file not found: $ConfigPath"
    }

    $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not [string]::IsNullOrWhiteSpace($config.logPath)) {
        $logPath = [string]$config.logPath
    }

    $processId = [int]$config.processId
    $sourceDir = Normalize-DirPath ([string]$config.sourceDir)
    $targetDir = Normalize-DirPath ([string]$config.targetDir)
    $exeName = [string]$config.exeName
    $stagingDir = Normalize-DirPath ([string]$config.stagingDir)

    Write-Log "Starting update: pid=$processId source=$sourceDir target=$targetDir exe=$exeName"

    if (Test-IsUnsafeTargetDir $targetDir) {
        throw "Refusing to replace unsafe directory: $targetDir"
    }
    if (-not (Test-Path -LiteralPath $targetDir -PathType Container)) {
        throw "Target installation folder does not exist: $targetDir"
    }
    if (-not (Test-Path -LiteralPath $sourceDir -PathType Container)) {
        throw "Extracted update folder does not exist: $sourceDir"
    }
    $sourceExe = Join-Path $sourceDir $exeName
    if (-not (Test-Path -LiteralPath $sourceExe -PathType Leaf)) {
        throw "Extracted update folder is missing executable: $sourceExe"
    }
    if ($sourceDir.Equals($targetDir, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Source and target directories must differ."
    }
    $targetPrefix = $targetDir.TrimEnd('\', '/') + '\'
    if ($stagingDir.Equals($targetDir, [System.StringComparison]::OrdinalIgnoreCase) -or
        $stagingDir.StartsWith($targetPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Staging directory must not be inside the target installation folder."
    }

    # Wait for the running app process to exit.
    $deadline = (Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $deadline) {
        $proc = Get-Process -Id $processId -ErrorAction SilentlyContinue
        if ($null -eq $proc) {
            break
        }
        Start-Sleep -Milliseconds 250
    }
    if ($null -ne (Get-Process -Id $processId -ErrorAction SilentlyContinue)) {
        throw "Timed out waiting for Mirarr (PID $processId) to exit."
    }
    Start-Sleep -Milliseconds 500

    # Prefer a sibling backup directory on the same volume for fast atomic moves.
    $parentDir = Split-Path -Parent $targetDir
    $backupName = '.mirarr_backup_' + [guid]::NewGuid().ToString('N')
    $candidateBackup = if (-not [string]::IsNullOrWhiteSpace($parentDir)) {
        Join-Path $parentDir $backupName
    } else {
        Join-Path $stagingDir 'backup'
    }

    try {
        New-Item -ItemType Directory -Path $candidateBackup -Force | Out-Null
        $backupDir = Normalize-DirPath $candidateBackup
    } catch {
        $fallbackBackup = Join-Path $stagingDir 'backup'
        New-Item -ItemType Directory -Path $fallbackBackup -Force | Out-Null
        $backupDir = Normalize-DirPath $fallbackBackup
    }

    if ($backupDir.Equals($targetDir, [System.StringComparison]::OrdinalIgnoreCase) -or
        $backupDir.StartsWith($targetPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Backup directory must not be inside the target installation folder."
    }
    $backupCreated = $true

    # Step 1: Back up existing contents of targetDir into backupDir.
    Write-Log "Backing up existing files to $backupDir"
    $existingItems = @(Get-ChildItem -LiteralPath $targetDir -Force)
    if (Test-SameVolume -PathA $targetDir -PathB $backupDir) {
        $needsRollback = $true
        foreach ($item in $existingItems) {
            $itemPath = $item.FullName
            $itemName = $item.Name
            $isDir = [bool]$item.PSIsContainer
            $backupItemPath = Join-Path $backupDir $itemName
            Invoke-WithRetry -Action {
                Move-ItemCrossVolumeSafe -SourcePath $itemPath -DestinationPath $backupItemPath -IsDirectory $isDir
            }
        }
    } else {
        # Cross-volume backup uses two separate phases so retrying a failed
        # remove never wipes a completed backup copy.
        # Phase 1a: Copy every item while targetDir remains completely intact.
        foreach ($item in $existingItems) {
            $itemPath = $item.FullName
            $itemName = $item.Name
            $isDir = [bool]$item.PSIsContainer
            $backupItemPath = Join-Path $backupDir $itemName
            Invoke-WithRetry -Action {
                Copy-ItemSafe -SourcePath $itemPath -DestinationPath $backupItemPath -IsDirectory $isDir
            }
        }
        # Only mark rollback needed once the full backup snapshot is copied.
        $needsRollback = $true
        # Phase 1b: Remove source items without ever touching backupDir.
        foreach ($item in $existingItems) {
            $itemPath = $item.FullName
            $isDir = [bool]$item.PSIsContainer
            Invoke-WithRetry -Action {
                Remove-ItemSafe -PathValue $itemPath -IsDirectory $isDir
            }
        }
    }

    # Step 2: Copy new contents from sourceDir into targetDir.
    $installStarted = $true
    Write-Log "Installing new files into $targetDir"
    $newItems = @(Get-ChildItem -LiteralPath $sourceDir -Force)
    foreach ($item in $newItems) {
        $itemPath = $item.FullName
        $itemName = $item.Name
        $isDir = [bool]$item.PSIsContainer
        $destItemPath = Join-Path $targetDir $itemName
        Invoke-WithRetry -Action {
            Copy-ItemSafe -SourcePath $itemPath -DestinationPath $destItemPath -IsDirectory $isDir
        }
    }

    # Step 3: Verify new executable exists and is non-empty.
    $newExePath = Join-Path $targetDir $exeName
    if (-not (Test-Path -LiteralPath $newExePath -PathType Leaf)) {
        throw "Updated executable missing after copy: $newExePath"
    }
    if ((Get-Item -LiteralPath $newExePath).Length -le 0) {
        throw "Updated executable is empty after copy: $newExePath"
    }

    Write-Log "Update verified successfully."

    # Step 4: Clean up backup (best effort), relaunch app, and clean staging.
    try {
        if ($backupCreated -and -not [string]::IsNullOrWhiteSpace($backupDir) -and (Test-Path -LiteralPath $backupDir)) {
            Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction Stop
        }
    } catch {
        Write-Log "Warning: could not remove backup directory $backupDir : $($_.Exception.Message)"
    }

    try {
        Write-Log "Launching updated app: $newExePath"
        Start-Process -FilePath $newExePath -WorkingDirectory $targetDir
    } catch {
        $launchErr = $_.Exception.Message
        Write-Log "Warning: update installed, but relaunch failed: $launchErr"
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [System.Windows.Forms.MessageBox]::Show(
                "Mirarr was updated successfully, but could not restart automatically.`n`nPlease open Mirarr manually.`n`nDetails: $launchErr",
                'Mirarr Update Complete',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information
            ) | Out-Null
        } catch {}
    }

    try {
        if (-not [string]::IsNullOrWhiteSpace($stagingDir) -and (Test-Path -LiteralPath $stagingDir)) {
            Remove-Item -LiteralPath $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch {}

    exit 0
} catch {
    $errMsg = $_.Exception.Message
    Write-Log "ERROR: $errMsg"

    if ($backupCreated -and -not [string]::IsNullOrWhiteSpace($backupDir) -and (Test-Path -LiteralPath $backupDir) -and -not [string]::IsNullOrWhiteSpace($targetDir) -and (Test-Path -LiteralPath $targetDir)) {
        if (-not $needsRollback) {
            Write-Log "Backup copy did not finish before modifying target; leaving $targetDir untouched."
            try {
                Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction SilentlyContinue
            } catch {}
        } else {
            Write-Log "Attempting rollback from $backupDir to $targetDir"
            $rollbackFailed = $false
            try {
                if ($installStarted) {
                    $partialItems = @(Get-ChildItem -LiteralPath $targetDir -Force)
                    foreach ($partial in $partialItems) {
                        $partialPath = $partial.FullName
                        $partialName = $partial.Name
                        $partialIsDir = [bool]$partial.PSIsContainer
                        try {
                            Invoke-WithRetry -Action {
                                Remove-ItemSafe -PathValue $partialPath -IsDirectory $partialIsDir
                            }
                        } catch {
                            $rollbackFailed = $true
                            Write-Log "Warning: could not remove partial item $($partialName): $($_.Exception.Message)"
                        }
                    }
                }
                $backupItems = @(Get-ChildItem -LiteralPath $backupDir -Force)
                foreach ($bItem in $backupItems) {
                    $bItemPath = $bItem.FullName
                    $bItemName = $bItem.Name
                    $restoreDest = Join-Path $targetDir $bItemName
                    $isDir = [bool]$bItem.PSIsContainer
                    try {
                        Invoke-WithRetry -Action {
                            Move-ItemCrossVolumeSafe -SourcePath $bItemPath -DestinationPath $restoreDest -IsDirectory $isDir -PreserveSourceOnCrossVolume
                        }
                    } catch {
                        $rollbackFailed = $true
                        Write-Log "Rollback failed for $($bItemName): $($_.Exception.Message)"
                    }
                }
                if ($rollbackFailed) {
                    $backupPreserved = $true
                    Write-Log "Rollback incomplete. Backup preserved at: $backupDir"
                } else {
                    try {
                        Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction Stop
                        Write-Log "Rollback completed."
                    } catch {
                        $rollbackFailed = $true
                        $backupPreserved = $true
                        Write-Log "Rollback restored files, but could not remove backup directory $backupDir : $($_.Exception.Message)"
                    }
                }
            } catch {
                $rollbackFailed = $true
                $backupPreserved = $true
                Write-Log "Rollback encountered an error. Backup preserved at: $backupDir : $($_.Exception.Message)"
            }
        }
    } elseif ($backupCreated -and -not [string]::IsNullOrWhiteSpace($backupDir) -and (Test-Path -LiteralPath $backupDir)) {
        $backupPreserved = $true
        Write-Log "Rollback skipped because target directory is unavailable. Backup preserved at: $backupDir"
    }

    $dialogMsg = "Could not finish updating Mirarr.`n`n$errMsg"
    if ($backupPreserved -and -not [string]::IsNullOrWhiteSpace($backupDir)) {
        $dialogMsg += "`n`nRollback did not complete cleanly. Your previous installation backup was kept at:`n$backupDir"
    }
    $dialogMsg += "`n`nDetails were logged to:`n$logPath"
    Show-ErrorDialog $dialogMsg
    exit 1
}
''';
}

class AppUpdater {
  AppUpdater({
    http.Client? httpClient,
    MethodChannel? methodChannel,
    UpdatePlatform? platformOverride,
    Future<Directory> Function()? tempDirProvider,
    Future<void> Function(File zipFile, Directory extractDir)? zipExtractor,
    Future<void> Function({
      required Directory sourceDir,
      required Directory targetDir,
      required String exeName,
      required Directory stagingDir,
    })? windowsUpdaterLauncher,
    String? resolvedExecutableOverride,
    Map<String, String>? environmentOverride,
    void Function()? exitProcessOverride,
  })  : _httpClient = httpClient,
        _channel =
            methodChannel ?? const MethodChannel(mirarrUpdaterChannelName),
        _platformOverride = platformOverride,
        _tempDirProvider = tempDirProvider,
        _zipExtractor = zipExtractor,
        _windowsUpdaterLauncher = windowsUpdaterLauncher,
        _resolvedExecutableOverride = resolvedExecutableOverride,
        _environmentOverride = environmentOverride,
        _exitProcessOverride = exitProcessOverride;

  final http.Client? _httpClient;
  final MethodChannel _channel;
  final UpdatePlatform? _platformOverride;
  final Future<Directory> Function()? _tempDirProvider;
  final Future<void> Function(File zipFile, Directory extractDir)? _zipExtractor;
  final Future<void> Function({
    required Directory sourceDir,
    required Directory targetDir,
    required String exeName,
    required Directory stagingDir,
  })? _windowsUpdaterLauncher;
  final String? _resolvedExecutableOverride;
  final Map<String, String>? _environmentOverride;
  final void Function()? _exitProcessOverride;

  UpdatePlatform get platform {
    if (_platformOverride != null) return _platformOverride;
    if (Platform.isAndroid) return UpdatePlatform.android;
    if (Platform.isWindows) return UpdatePlatform.windows;
    return UpdatePlatform.unsupported;
  }

  Future<ReleaseInfo?> fetchLatestRelease({
    Uri? apiUri,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final ownsClient = _httpClient == null;
    final client = _httpClient ?? http.Client();
    try {
      final response = await client
          .get(
            apiUri ?? Uri.parse(mirarrReleasesApiUrl),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'Mirarr-Updater',
            },
          )
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final decoded = json.decode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      final info = ReleaseInfo.fromJson(decoded);
      if (info.tagName.isEmpty) return null;
      return info;
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  Future<File> downloadAsset(
    ReleaseAsset asset,
    File destination, {
    required void Function(DownloadProgress progress) onProgress,
    UpdateCancelToken? cancelToken,
    Duration idleTimeout = const Duration(seconds: 45),
    int maxRedirects = 10,
  }) async {
    final initialUri = Uri.tryParse(asset.downloadUrl);
    if (!_isAllowedDownloadUri(initialUri)) {
      throw UpdateException(
        'Invalid download URL. Please use Open in Browser instead.',
        retryable: false,
      );
    }
    final initialWasHttps = initialUri!.scheme.toLowerCase() == 'https';

    if (cancelToken?.isCancelled ?? false) {
      throw const UpdateCancelledException();
    }

    await destination.parent.create(recursive: true);
    if (await destination.exists()) {
      await destination.delete();
    }

    final ownsClient = _httpClient == null;
    final client = _httpClient ?? http.Client();
    IOSink? sink;
    StreamSubscription<List<int>>? subscription;
    var cancelledByToken = false;
    Completer<void>? activeSendCancelCompleter;

    void onSendCancel() {
      cancelledByToken = true;
      final sendCancel = activeSendCancelCompleter;
      if (sendCancel != null && !sendCancel.isCompleted) {
        sendCancel.completeError(const UpdateCancelledException());
      }
      if (ownsClient) {
        client.close();
      }
    }

    cancelToken?.onCancel(onSendCancel);

    void Function()? streamCancelListener;

    try {
      var currentUri = initialUri;
      http.StreamedResponse? response;

      for (var redirectCount = 0; ; redirectCount++) {
        if (cancelledByToken || (cancelToken?.isCancelled ?? false)) {
          throw const UpdateCancelledException();
        }

        final request = http.Request('GET', currentUri)
          ..followRedirects = false
          ..headers['Accept'] = 'application/octet-stream'
          ..headers['Accept-Encoding'] = 'identity'
          ..headers['User-Agent'] = 'Mirarr-Updater';

        final sendCancelCompleter = Completer<void>();
        activeSendCancelCompleter = sendCancelCompleter;
        var sendAbandoned = false;
        http.StreamedResponse? lateResponseToCancel;
        try {
          final sendFuture = client.send(request);
          unawaited(
            sendFuture.then<void>(
              (res) async {
                if (sendAbandoned) {
                  await _cancelResponseStream(res);
                } else {
                  lateResponseToCancel = res;
                }
              },
              onError: (Object _) {
                // While waiting, Future.any receives errors from sendFuture
                // directly. After cancel or timeout, swallow here to prevent
                // unhandled async exceptions.
              },
            ),
          );
          response = await Future.any<http.StreamedResponse>([
            sendFuture,
            sendCancelCompleter.future.then<http.StreamedResponse>(
              (_) => throw const UpdateCancelledException(),
            ),
          ]).timeout(idleTimeout);
          lateResponseToCancel = null;
        } catch (_) {
          sendAbandoned = true;
          final alreadyResolved = lateResponseToCancel;
          lateResponseToCancel = null;
          if (alreadyResolved != null) {
            await _cancelResponseStream(alreadyResolved);
          }
          rethrow;
        } finally {
          if (identical(activeSendCancelCompleter, sendCancelCompleter)) {
            activeSendCancelCompleter = null;
          }
        }

        if (cancelledByToken || (cancelToken?.isCancelled ?? false)) {
          await _cancelResponseStream(response);
          throw const UpdateCancelledException();
        }

        const redirectCodes = {301, 302, 303, 307, 308};
        if (!redirectCodes.contains(response.statusCode)) {
          break;
        }

        final location = response.headers['location'];
        try {
          await response.stream
              .drain<void>()
              .timeout(const Duration(seconds: 5));
        } catch (_) {}

        if (location == null || location.trim().isEmpty) {
          throw UpdateException(
            'Download redirect did not include a destination URL.',
            retryable: false,
          );
        }
        if (redirectCount >= maxRedirects) {
          throw UpdateException(
            'Too many redirects while downloading update.',
            retryable: false,
          );
        }

        final nextUri = currentUri.resolve(location.trim());
        if (initialWasHttps && nextUri.scheme.toLowerCase() != 'https') {
          throw UpdateException(
            'Download redirected to an insecure URL. Please use Open in Browser instead.',
            retryable: false,
          );
        }
        if (!_isAllowedDownloadUri(nextUri)) {
          throw UpdateException(
            'Invalid redirect URL. Please use Open in Browser instead.',
            retryable: false,
          );
        }
        currentUri = nextUri;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        try {
          await response.stream
              .drain<void>()
              .timeout(const Duration(seconds: 5));
        } catch (_) {}
        throw UpdateException(
          'Download failed (HTTP ${response.statusCode}).',
          retryable: response.statusCode >= 500 || response.statusCode == 429,
        );
      }

      final contentLength = response.contentLength;
      final expectedTotal = (contentLength != null && contentLength > 0)
          ? contentLength
          : (asset.size != null && asset.size! > 0 ? asset.size : null);

      sink = destination.openWrite();
      var receivedBytes = 0;
      onProgress(DownloadProgress(receivedBytes: 0, totalBytes: expectedTotal));

      final completer = Completer<void>();
      Timer? stallTimer;

      streamCancelListener = () {
        stallTimer?.cancel();
        if (!completer.isCompleted) {
          completer.completeError(const UpdateCancelledException());
        }
      };
      cancelToken?.onCancel(streamCancelListener);

      void resetStallTimer() {
        stallTimer?.cancel();
        stallTimer = Timer(idleTimeout, () {
          if (!completer.isCompleted) {
            completer.completeError(
              UpdateException(
                'Download timed out. Please check your connection and try again.',
                retryable: true,
              ),
            );
          }
        });
      }

      resetStallTimer();
      subscription = response.stream.listen(
        (chunk) {
          if (cancelledByToken || (cancelToken?.isCancelled ?? false)) {
            if (!completer.isCompleted) {
              completer.completeError(const UpdateCancelledException());
            }
            return;
          }
          resetStallTimer();
          receivedBytes += chunk.length;
          sink!.add(chunk);
          onProgress(
            DownloadProgress(
              receivedBytes: receivedBytes,
              totalBytes: expectedTotal,
            ),
          );
        },
        onError: (Object error, StackTrace stackTrace) {
          stallTimer?.cancel();
          if (!completer.isCompleted) {
            if (cancelledByToken || (cancelToken?.isCancelled ?? false)) {
              completer.completeError(const UpdateCancelledException());
            } else {
              completer.completeError(error, stackTrace);
            }
          }
        },
        onDone: () {
          stallTimer?.cancel();
          if (!completer.isCompleted) {
            completer.complete();
          }
        },
        cancelOnError: true,
      );

      await completer.future;
      await sink.flush();
      await sink.close();
      sink = null;

      if (receivedBytes == 0) {
        throw UpdateException(
          'Downloaded file is empty.',
          retryable: true,
        );
      }

      if (contentLength != null &&
          contentLength > 0 &&
          receivedBytes != contentLength) {
        throw UpdateException(
          'Download was incomplete ($receivedBytes of $contentLength bytes received).',
          retryable: true,
        );
      }

      if (asset.size != null && asset.size! > 0 && receivedBytes != asset.size!) {
        throw UpdateException(
          'Downloaded file size did not match the release asset.',
          retryable: true,
        );
      }

      return destination;
    } on UpdateCancelledException {
      await _safeCleanup(subscription, sink, destination);
      rethrow;
    } on UpdateException {
      await _safeCleanup(subscription, sink, destination);
      rethrow;
    } on TimeoutException {
      await _safeCleanup(subscription, sink, destination);
      throw UpdateException(
        'Download timed out. Please check your connection and try again.',
        retryable: true,
      );
    } catch (e) {
      await _safeCleanup(subscription, sink, destination);
      if (cancelledByToken || (cancelToken?.isCancelled ?? false)) {
        throw const UpdateCancelledException();
      }
      throw UpdateException(
        'Failed to download update: $e',
        retryable: true,
      );
    } finally {
      cancelToken?.removeListener(onSendCancel);
      if (streamCancelListener != null) {
        cancelToken?.removeListener(streamCancelListener);
      }
      await subscription?.cancel();
      if (ownsClient && !cancelledByToken) {
        client.close();
      }
    }
  }

  bool _isAllowedDownloadUri(Uri? uri) {
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') return true;
    return _isLoopbackTestUri(uri);
  }

  /// Allows plain HTTP strictly to localhost/loopback for automated tests.
  bool _isLoopbackTestUri(Uri? uri) {
    if (uri == null || uri.scheme.toLowerCase() != 'http') return false;
    final host = uri.host.toLowerCase();
    return host == 'localhost' || host == '127.0.0.1' || host == '::1';
  }

  Future<void> _cancelResponseStream(http.StreamedResponse response) async {
    try {
      final sub = response.stream.listen(
        (_) {},
        onError: (Object _) {},
        cancelOnError: true,
      );
      await sub.cancel();
    } catch (_) {}
  }

  Future<void> _safeCleanup(
    StreamSubscription<List<int>>? subscription,
    IOSink? sink,
    File destination,
  ) async {
    try {
      await subscription?.cancel();
    } catch (_) {}
    try {
      await sink?.close();
    } catch (_) {}
    try {
      if (await destination.exists()) {
        await destination.delete();
      }
    } catch (_) {}
  }

  Future<Directory> getAndroidUpdatesDirectory() async {
    final baseDir = _tempDirProvider != null
        ? await _tempDirProvider()
        : await getTemporaryDirectory();
    final updatesDir = Directory(p.join(baseDir.path, 'updates'));
    await updatesDir.create(recursive: true);
    return updatesDir;
  }

  Future<void> cleanupOldAndroidUpdates(
    Directory updatesDir, {
    String? keepPath,
  }) async {
    if (!await updatesDir.exists()) return;
    final keepNormalized = keepPath != null ? p.normalize(keepPath) : null;
    await for (final entity in updatesDir.list(followLinks: false)) {
      if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
        if (keepNormalized != null &&
            p.normalize(entity.path) == keepNormalized) {
          continue;
        }
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> verifyDownloadedArchive(
    File file,
    ReleaseAsset asset, {
    required String kindLabel,
  }) async {
    if (!await hasZipArchiveMagic(file)) {
      await _deleteIfExists(file);
      throw UpdateException(
        'Downloaded $kindLabel appears to be invalid or corrupted.',
        retryable: true,
      );
    }

    final expectedHash = asset.sha256Digest;
    if (expectedHash != null && expectedHash.isNotEmpty) {
      final actualHash = await computeFileSha256(file);
      if (actualHash != expectedHash) {
        await _deleteIfExists(file);
        throw UpdateException(
          'Downloaded $kindLabel failed integrity verification (SHA-256 mismatch).',
          retryable: true,
        );
      }
    }
  }

  Future<File> downloadAndVerifyAndroidApk(
    ReleaseInfo release,
    ReleaseAsset asset, {
    required void Function(DownloadProgress progress) onProgress,
    required void Function() onVerifying,
    UpdateCancelToken? cancelToken,
  }) async {
    final updatesDir = await getAndroidUpdatesDirectory();
    final fileName =
        'mirarr-update-${sanitizeVersionForFileName(release.tagName)}.apk';
    final targetFile = File(p.join(updatesDir.path, fileName));
    await cleanupOldAndroidUpdates(updatesDir, keepPath: targetFile.path);

    await downloadAsset(
      asset,
      targetFile,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );

    if (cancelToken?.isCancelled ?? false) {
      await _deleteIfExists(targetFile);
      throw const UpdateCancelledException();
    }

    onVerifying();
    await verifyDownloadedArchive(targetFile, asset, kindLabel: 'APK');
    return targetFile;
  }

  Future<bool> canRequestAndroidPackageInstalls() async {
    try {
      final result =
          await _channel.invokeMethod<bool>('canRequestPackageInstalls');
      return result ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> openAndroidInstallPermissionSettings() async {
    try {
      final result =
          await _channel.invokeMethod<bool>('openInstallPermissionSettings');
      return result ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<AndroidInstallResult> installAndroidApk(String apkPath) async {
    try {
      final result = await _channel.invokeMethod<String>(
        'installApk',
        <String, Object?>{'path': apkPath},
      );
      if (result == 'permission_required') {
        return AndroidInstallResult.permissionRequired;
      }
      if (result == 'started') {
        return AndroidInstallResult.started;
      }
      throw UpdateException(
        'Unexpected response from Android installer: $result',
        retryable: true,
      );
    } on PlatformException catch (e) {
      throw UpdateException(
        e.message ?? 'Could not launch the Android package installer.',
        retryable: true,
      );
    } on MissingPluginException {
      throw UpdateException(
        'Android installer integration is unavailable on this build. Please use Open in Browser.',
        retryable: false,
      );
    }
  }

  p.Context _pathContextFor(String filePath) {
    if (filePath.contains('\\') ||
        RegExp(r'^[a-zA-Z]:/').hasMatch(filePath.trim())) {
      return p.windows;
    }
    return p.context;
  }

  /// Resolves the absolute path to Windows PowerShell 5.1 when available,
  /// avoiding missing-PATH failures and PATH hijacking from the app directory.
  @visibleForTesting
  String resolveWindowsPowerShellExecutable({
    Map<String, String>? environment,
    bool Function(String path)? fileExists,
  }) {
    final env = environment ?? _environmentOverride ?? Platform.environment;
    String? systemRoot;
    for (final entry in env.entries) {
      final key = entry.key.toLowerCase();
      if (key == 'systemroot' || key == 'windir') {
        final value = entry.value.trim();
        if (value.isNotEmpty) {
          systemRoot = value;
          if (key == 'systemroot') break;
        }
      }
    }
    if (systemRoot != null) {
      final candidate = p.windows.join(
        systemRoot,
        'System32',
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe',
      );
      final existsCheck = fileExists ?? ((path) => File(path).existsSync());
      if (existsCheck(candidate)) {
        return candidate;
      }
    }
    return 'powershell.exe';
  }

  /// Validates the Windows installation folder before downloading a large zip.
  Future<void> validateWindowsInstallTarget() async {
    final exePath = _resolvedExecutableOverride ?? Platform.resolvedExecutable;
    final pathCtx = _pathContextFor(exePath);
    final installDirPath = pathCtx.dirname(exePath);
    final installDir = Directory(installDirPath);

    if (isUnsafeWindowsInstallDir(
      installDir.path,
      environment: _environmentOverride,
    )) {
      throw UpdateException(
        'Mirarr appears to be extracted directly into "${installDir.path}". '
        'For your safety, move Mirarr into its own folder before using in-app updates, '
        'or use Open in Browser to update manually.',
        retryable: false,
      );
    }

    if (!await isDirectoryWritable(installDir)) {
      throw UpdateException(
        'Mirarr does not have permission to replace files in "${installDir.path}". '
        'Move Mirarr to a writable folder, run as administrator, or use Open in Browser.',
        retryable: false,
      );
    }
  }

  Future<void> downloadPrepareAndLaunchWindowsUpdate(
    ReleaseInfo release,
    ReleaseAsset asset, {
    required void Function(DownloadProgress progress) onProgress,
    required void Function() onPreparing,
    required void Function() onApplying,
    UpdateCancelToken? cancelToken,
  }) async {
    await validateWindowsInstallTarget();

    final exePath = _resolvedExecutableOverride ?? Platform.resolvedExecutable;
    final pathCtx = _pathContextFor(exePath);
    final exeName = pathCtx.basename(exePath);
    final targetDir = Directory(pathCtx.dirname(exePath));

    final tempBase = _tempDirProvider != null
        ? await _tempDirProvider()
        : Directory.systemTemp;
    final stagingDir = await tempBase.createTemp('mirarr_update_');
    final zipFile = File(p.join(stagingDir.path, 'mirarr-windows.zip'));
    final extractDir = Directory(p.join(stagingDir.path, 'extracted'));

    var handedOff = false;
    try {
      await downloadAsset(
        asset,
        zipFile,
        onProgress: onProgress,
        cancelToken: cancelToken,
      );

      if (cancelToken?.isCancelled ?? false) {
        throw const UpdateCancelledException();
      }

      onPreparing();
      await verifyDownloadedArchive(zipFile, asset, kindLabel: 'update archive');

      if (_zipExtractor != null) {
        await _zipExtractor(zipFile, extractDir);
      } else {
        await extractWindowsZip(zipFile, extractDir);
      }

      final payloadRoot = await resolveWindowsPayloadRoot(
        extractDir,
        exeName: exeName,
      );

      // Copy the executable name check against actual payload file name.
      final payloadExeName =
          await File(p.join(payloadRoot.path, exeName)).exists()
              ? exeName
              : mirarrWindowsDefaultExeName;

      if (cancelToken?.isCancelled ?? false) {
        throw const UpdateCancelledException();
      }

      onApplying();

      if (_windowsUpdaterLauncher != null) {
        await _windowsUpdaterLauncher(
          sourceDir: payloadRoot,
          targetDir: targetDir,
          exeName: payloadExeName,
          stagingDir: stagingDir,
        );
      } else {
        await launchDetachedWindowsUpdater(
          sourceDir: payloadRoot,
          targetDir: targetDir,
          exeName: payloadExeName,
          stagingDir: stagingDir,
        );
      }

      handedOff = true;
      if (_exitProcessOverride != null) {
        _exitProcessOverride();
      } else {
        exit(0);
      }
    } finally {
      if (!handedOff) {
        try {
          if (await stagingDir.exists()) {
            await stagingDir.delete(recursive: true);
          }
        } catch (_) {}
      }
    }
  }

  @visibleForTesting
  Future<void> extractWindowsZip(File zipFile, Directory extractDir) async {
    final scriptFile = File(p.join(zipFile.parent.path, 'extract_update.ps1'));
    await scriptFile.writeAsString(buildWindowsExtractScript(), flush: true);
    final powerShellExe = resolveWindowsPowerShellExecutable();
    try {
      final result = await Process.run(
        powerShellExe,
        <String>[
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          scriptFile.path,
        ],
        workingDirectory: zipFile.parent.path,
        environment: <String, String>{
          'MIRARR_ZIP_PATH': zipFile.path,
          'MIRARR_EXTRACT_DIR': extractDir.path,
        },
      );

      if (result.exitCode != 0) {
        final stderrText = (result.stderr?.toString() ?? '').trim();
        throw UpdateException(
          stderrText.isNotEmpty
              ? 'Could not extract update archive: $stderrText'
              : 'Could not extract update archive (exit code ${result.exitCode}).',
          retryable: true,
        );
      }
    } finally {
      await _deleteIfExists(scriptFile);
    }
  }

  @visibleForTesting
  Future<void> launchDetachedWindowsUpdater({
    required Directory sourceDir,
    required Directory targetDir,
    required String exeName,
    required Directory stagingDir,
  }) async {
    final scriptFile = File(p.join(stagingDir.path, 'apply_update.ps1'));
    final configFile = File(p.join(stagingDir.path, 'update_config.json'));
    final logPath = p.join(stagingDir.parent.path, 'mirarr_update.log');

    await scriptFile.writeAsString(buildWindowsApplyScript(), flush: true);
    await configFile.writeAsString(
      json.encode(<String, Object?>{
        'processId': pid,
        'sourceDir': sourceDir.path,
        'targetDir': targetDir.path,
        'exeName': exeName,
        'stagingDir': stagingDir.path,
        'logPath': logPath,
      }),
      flush: true,
    );

    final powerShellExe = resolveWindowsPowerShellExecutable();
    await Process.start(
      powerShellExe,
      <String>[
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        scriptFile.path,
        '-ConfigPath',
        configFile.path,
      ],
      workingDirectory: stagingDir.parent.path,
      mode: ProcessStartMode.detached,
    );
  }

  Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
