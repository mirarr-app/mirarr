import 'dart:io';

import 'package:Mirarr/services/app_updater.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher_string.dart';

class UpdateChecker {
  static bool _isDialogShowing = false;

  static Future<void> checkForUpdate(
    BuildContext context, {
    AppUpdater? updater,
    Future<void> Function(String url)? urlLauncher,
  }) async {
    if (kIsWeb || _isDialogShowing) return;

    final effectiveUpdater = updater ?? AppUpdater();

    ReleaseInfo? release;
    String currentVersion;
    try {
      currentVersion = await _getCurrentVersion();
      release = await effectiveUpdater.fetchLatestRelease();
    } catch (e) {
      debugPrint('Failed to check for updates: $e');
      return;
    }

    if (!context.mounted || release == null) return;

    if (isNewerVersion(currentVersion, release.tagName)) {
      final asset = selectUpdateAsset(
        release,
        platform: effectiveUpdater.platform,
      );
      await showUpdateDialog(
        context,
        currentVersion: currentVersion,
        release: release,
        asset: asset,
        updater: effectiveUpdater,
        urlLauncher: urlLauncher,
      );
    }
  }

  static Future<String> _getCurrentVersion() async {
    final packageInfo = await PackageInfo.fromPlatform();
    return packageInfo.version;
  }

  @visibleForTesting
  static Future<void> showUpdateDialog(
    BuildContext context, {
    required String currentVersion,
    required ReleaseInfo release,
    required ReleaseAsset? asset,
    required AppUpdater updater,
    Future<void> Function(String url)? urlLauncher,
  }) async {
    if (_isDialogShowing) return;
    _isDialogShowing = true;
    try {
      final supportsInAppUpdate = asset != null &&
          (updater.platform == UpdatePlatform.android ||
              updater.platform == UpdatePlatform.windows);

      if (!supportsInAppUpdate) {
        await showDialog<void>(
          context: context,
          builder: (BuildContext dialogContext) => _BrowserOnlyUpdateDialog(
            newVersion: release.tagName,
            releaseUrl: release.htmlUrl,
            onOpenBrowser: () => _openBrowser(release.htmlUrl, urlLauncher),
          ),
        );
        return;
      }

      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext dialogContext) => _InAppUpdateDialog(
          currentVersion: currentVersion,
          release: release,
          asset: asset,
          updater: updater,
          onOpenBrowser: () => _openBrowser(release.htmlUrl, urlLauncher),
        ),
      );
    } finally {
      _isDialogShowing = false;
    }
  }

  static Future<void> _openBrowser(
    String url,
    Future<void> Function(String url)? customLauncher,
  ) async {
    if (customLauncher != null) {
      await customLauncher(url);
      return;
    }
    await _launchURL(url);
  }

  static Future<void> _launchURL(String url) async {
    if (await canLaunchUrlString(url)) {
      await launchUrlString(url, mode: LaunchMode.externalApplication);
    } else {
      throw 'Could not launch $url';
    }
  }
}

class _BrowserOnlyUpdateDialog extends StatelessWidget {
  const _BrowserOnlyUpdateDialog({
    required this.newVersion,
    required this.releaseUrl,
    required this.onOpenBrowser,
  });

  final String newVersion;
  final String releaseUrl;
  final Future<void> Function() onOpenBrowser;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.3),
        ),
      ),
      icon: Icon(
        Icons.system_update_rounded,
        color: colorScheme.primary,
        size: 32,
      ),
      title: Text(
        'Update Available',
        style: textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.bold,
          color: colorScheme.onSurface,
        ),
      ),
      content: Text(
        'A new version ($newVersion) is available. Would you like to update now?',
        style: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
          height: 1.5,
        ),
      ),
      actions: <Widget>[
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          style: OutlinedButton.styleFrom(
            foregroundColor: colorScheme.onSurface,
            side: BorderSide(color: colorScheme.outlineVariant),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
          ),
          child: const Text('Later'),
        ),
        FilledButton(
          onPressed: () {
            onOpenBrowser().catchError((Object e) {
              debugPrint('Failed to launch update URL ($releaseUrl): $e');
            });
            Navigator.of(context).pop();
          },
          style: FilledButton.styleFrom(
            backgroundColor: colorScheme.primary,
            foregroundColor: colorScheme.onPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
          ),
          child: const Text('Update'),
        ),
      ],
    );
  }
}

enum _UpdateDialogPhase {
  available,
  downloading,
  verifying,
  preparingWindows,
  applyingWindows,
  androidPermissionRequired,
  androidReadyToInstall,
  error,
}

class _InAppUpdateDialog extends StatefulWidget {
  const _InAppUpdateDialog({
    required this.currentVersion,
    required this.release,
    required this.asset,
    required this.updater,
    required this.onOpenBrowser,
  });

  final String currentVersion;
  final ReleaseInfo release;
  final ReleaseAsset asset;
  final AppUpdater updater;
  final Future<void> Function() onOpenBrowser;

  @override
  State<_InAppUpdateDialog> createState() => _InAppUpdateDialogState();
}

class _InAppUpdateDialogState extends State<_InAppUpdateDialog>
    with WidgetsBindingObserver {
  _UpdateDialogPhase _phase = _UpdateDialogPhase.available;
  DownloadProgress _progress = const DownloadProgress(receivedBytes: 0);
  UpdateCancelToken? _cancelToken;
  File? _downloadedApk;
  String? _errorMessage;
  String? _inlineNotice;
  bool _errorRetryable = true;
  bool _retryInstallOnly = false;
  bool _openedPermissionSettings = false;
  bool _installerLaunchInFlight = false;

  bool get _isBusy =>
      _phase == _UpdateDialogPhase.downloading ||
      _phase == _UpdateDialogPhase.verifying ||
      _phase == _UpdateDialogPhase.preparingWindows ||
      _phase == _UpdateDialogPhase.applyingWindows;

  bool get _isAndroid => widget.updater.platform == UpdatePlatform.android;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelToken?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _isAndroid &&
        _phase == _UpdateDialogPhase.androidPermissionRequired &&
        _openedPermissionSettings &&
        _downloadedApk != null &&
        !_installerLaunchInFlight) {
      _checkPermissionAndInstall();
    }
  }

  Future<void> _openBrowserSafely() async {
    try {
      await widget.onOpenBrowser();
      if (!mounted || _inlineNotice == null) return;
      setState(() => _inlineNotice = null);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _inlineNotice = 'Could not open the browser: $e';
      });
    }
  }

  Future<void> _retryUpdate() async {
    if (_isAndroid && _retryInstallOnly && _downloadedApk != null) {
      final apk = _downloadedApk!;
      if (await apk.exists()) {
        if (!mounted) return;
        setState(() {
          _errorMessage = null;
          _inlineNotice = null;
        });
        await _launchAndroidInstaller(apk);
        return;
      }
    }
    await _startUpdate();
  }

  Future<void> _startUpdate() async {
    final token = UpdateCancelToken();
    _cancelToken = token;
    setState(() {
      _downloadedApk = null;
      _errorMessage = null;
      _inlineNotice = null;
      _errorRetryable = true;
      _retryInstallOnly = false;
      _openedPermissionSettings = false;
      _progress = DownloadProgress(
        receivedBytes: 0,
        totalBytes: widget.asset.size,
      );
      _phase = _UpdateDialogPhase.downloading;
    });

    try {
      if (_isAndroid) {
        final apkFile = await widget.updater.downloadAndVerifyAndroidApk(
          widget.release,
          widget.asset,
          cancelToken: token,
          onProgress: (progress) {
            if (!mounted || token.isCancelled) return;
            setState(() => _progress = progress);
          },
          onVerifying: () {
            if (!mounted || token.isCancelled) return;
            setState(() => _phase = _UpdateDialogPhase.verifying);
          },
        );
        if (!mounted || token.isCancelled) return;
        _downloadedApk = apkFile;
        await _launchAndroidInstaller(apkFile);
      } else {
        await widget.updater.downloadPrepareAndLaunchWindowsUpdate(
          widget.release,
          widget.asset,
          cancelToken: token,
          onProgress: (progress) {
            if (!mounted || token.isCancelled) return;
            setState(() => _progress = progress);
          },
          onPreparing: () {
            if (!mounted || token.isCancelled) return;
            setState(() => _phase = _UpdateDialogPhase.preparingWindows);
          },
          onApplying: () {
            if (!mounted || token.isCancelled) return;
            setState(() => _phase = _UpdateDialogPhase.applyingWindows);
          },
        );
      }
    } on UpdateCancelledException {
      if (!mounted) return;
      setState(() {
        _phase = _UpdateDialogPhase.available;
        _progress = const DownloadProgress(receivedBytes: 0);
      });
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _errorRetryable = e.retryable;
        _phase = _UpdateDialogPhase.error;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'An unexpected error occurred: $e';
        _errorRetryable = true;
        _phase = _UpdateDialogPhase.error;
      });
    } finally {
      if (identical(_cancelToken, token)) {
        _cancelToken = null;
      }
    }
  }

  Future<void> _launchAndroidInstaller(File apkFile) async {
    if (_installerLaunchInFlight) return;
    _installerLaunchInFlight = true;
    try {
      final result = await widget.updater.installAndroidApk(apkFile.path);
      if (!mounted) return;
      if (result == AndroidInstallResult.permissionRequired) {
        setState(() {
          _inlineNotice = null;
          _retryInstallOnly = false;
          _phase = _UpdateDialogPhase.androidPermissionRequired;
        });
      } else {
        setState(() {
          _inlineNotice = null;
          _retryInstallOnly = false;
          _phase = _UpdateDialogPhase.androidReadyToInstall;
        });
      }
    } on UpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _errorRetryable = e.retryable;
        _retryInstallOnly = true;
        _phase = _UpdateDialogPhase.error;
      });
    } finally {
      _installerLaunchInFlight = false;
    }
  }

  Future<void> _checkPermissionAndInstall({bool showDeniedNotice = false}) async {
    final apkFile = _downloadedApk;
    if (apkFile == null) return;
    final allowed = await widget.updater.canRequestAndroidPackageInstalls();
    if (!mounted) return;
    if (allowed) {
      _openedPermissionSettings = false;
      _inlineNotice = null;
      await _launchAndroidInstaller(apkFile);
    } else if (showDeniedNotice) {
      setState(() {
        _inlineNotice =
            'Install permission is still disabled. Enable "Install unknown apps" for Mirarr in Settings, then try again.';
      });
    }
  }

  Future<void> _openPermissionSettings() async {
    _openedPermissionSettings = true;
    if (_inlineNotice != null) {
      setState(() => _inlineNotice = null);
    }
    final opened = await widget.updater.openAndroidInstallPermissionSettings();
    if (!mounted) return;
    if (!opened) {
      setState(() {
        _errorMessage =
            'Could not open install permission settings. Enable "Install unknown apps" for Mirarr in system settings, or use Open in Browser.';
        _errorRetryable = true;
        _retryInstallOnly = true;
        _phase = _UpdateDialogPhase.error;
      });
    } else {
      // Trigger rebuild so the manual "Install Update" fallback button is shown
      // for ROMs that do not emit AppLifecycleState.resumed reliably.
      setState(() {});
    }
  }

  void _cancelDownload() {
    _cancelToken?.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return PopScope(
      canPop: !_isBusy,
      child: AlertDialog(
        scrollable: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.3),
          ),
        ),
        icon: Icon(_iconForPhase(), color: _iconColorForPhase(colorScheme), size: 32),
        title: Text(
          _titleForPhase(),
          style: textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
          ),
        ),
        content: _buildContent(colorScheme, textTheme),
        actions: _buildActions(colorScheme),
      ),
    );
  }

  IconData _iconForPhase() {
    switch (_phase) {
      case _UpdateDialogPhase.available:
        return Icons.system_update_rounded;
      case _UpdateDialogPhase.downloading:
        return Icons.downloading_rounded;
      case _UpdateDialogPhase.verifying:
      case _UpdateDialogPhase.preparingWindows:
        return Icons.inventory_2_outlined;
      case _UpdateDialogPhase.applyingWindows:
        return Icons.restart_alt_rounded;
      case _UpdateDialogPhase.androidPermissionRequired:
        return Icons.admin_panel_settings_outlined;
      case _UpdateDialogPhase.androidReadyToInstall:
        return Icons.install_mobile_rounded;
      case _UpdateDialogPhase.error:
        return Icons.error_outline_rounded;
    }
  }

  Color _iconColorForPhase(ColorScheme colorScheme) {
    if (_phase == _UpdateDialogPhase.error) {
      return colorScheme.error;
    }
    return colorScheme.primary;
  }

  String _titleForPhase() {
    switch (_phase) {
      case _UpdateDialogPhase.available:
        return 'Update Available';
      case _UpdateDialogPhase.downloading:
        return 'Downloading Update';
      case _UpdateDialogPhase.verifying:
        return 'Verifying Update';
      case _UpdateDialogPhase.preparingWindows:
        return 'Preparing Update';
      case _UpdateDialogPhase.applyingWindows:
        return 'Restarting to Update';
      case _UpdateDialogPhase.androidPermissionRequired:
        return 'Permission Required';
      case _UpdateDialogPhase.androidReadyToInstall:
        return 'Ready to Install';
      case _UpdateDialogPhase.error:
        return 'Update Failed';
    }
  }

  Widget _buildContent(ColorScheme colorScheme, TextTheme textTheme) {
    final bodyStyle = textTheme.bodyMedium?.copyWith(
      color: colorScheme.onSurfaceVariant,
      height: 1.5,
    );

    Widget primaryContent = _buildPhaseContent(colorScheme, textTheme, bodyStyle);
    final notice = _inlineNotice;
    if (notice == null || notice.isEmpty) {
      return primaryContent;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        primaryContent,
        const SizedBox(height: 12),
        Text(
          notice,
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.error,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  Widget _buildPhaseContent(
    ColorScheme colorScheme,
    TextTheme textTheme,
    TextStyle? bodyStyle,
  ) {
    switch (_phase) {
      case _UpdateDialogPhase.available:
        final sizeText = widget.asset.size != null && widget.asset.size! > 0
            ? '\nDownload size: ${formatBytes(widget.asset.size!)}'
            : '';
        final platformNote = _isAndroid
            ? 'Download the update here and Mirarr will prompt you to install it.'
            : 'Download the update here and Mirarr will replace the app folder and restart automatically.';
        return Text(
          'A new version (${widget.release.tagName}) is available. '
          'You are currently on ${widget.currentVersion}.$sizeText\n\n$platformNote',
          style: bodyStyle,
        );

      case _UpdateDialogPhase.downloading:
        final fraction = _progress.fraction;
        final percentText =
            fraction != null ? '${(fraction * 100).round()}%' : null;
        final bytesText = _progress.totalBytes != null &&
                _progress.totalBytes! > 0
            ? '${formatBytes(_progress.receivedBytes)} / ${formatBytes(_progress.totalBytes!)}'
            : '${formatBytes(_progress.receivedBytes)} downloaded';
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Downloading version ${widget.release.tagName}...',
              style: bodyStyle,
            ),
            const SizedBox(height: 16),
            LinearProgressIndicator(value: fraction),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    bytesText,
                    style: textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (percentText != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    percentText,
                    style: textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ],
        );

      case _UpdateDialogPhase.verifying:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Verifying downloaded APK...', style: bodyStyle),
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
        );

      case _UpdateDialogPhase.preparingWindows:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Extracting and verifying update files...', style: bodyStyle),
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
        );

      case _UpdateDialogPhase.applyingWindows:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Mirarr will close briefly, replace the app folder with version ${widget.release.tagName}, and restart automatically.',
              style: bodyStyle,
            ),
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
        );

      case _UpdateDialogPhase.androidPermissionRequired:
        return Text(
          'Allow Mirarr to install unknown apps to finish updating to ${widget.release.tagName}. '
          'After enabling the permission in Settings, return to Mirarr to install.',
          style: bodyStyle,
        );

      case _UpdateDialogPhase.androidReadyToInstall:
        return Text(
          'Version ${widget.release.tagName} has been downloaded. '
          'Follow the Android prompt to finish installing, or tap Install Update to open the prompt again.',
          style: bodyStyle,
        );

      case _UpdateDialogPhase.error:
        return Text(
          _errorMessage ?? 'Could not update Mirarr.',
          style: bodyStyle,
        );
    }
  }

  List<Widget> _buildActions(ColorScheme colorScheme) {
    ButtonStyle outlinedStyle() => OutlinedButton.styleFrom(
          foregroundColor: colorScheme.onSurface,
          side: BorderSide(color: colorScheme.outlineVariant),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
        );

    ButtonStyle filledStyle() => FilledButton.styleFrom(
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
        );

    Widget openInBrowserButton() => OutlinedButton(
          onPressed: _openBrowserSafely,
          style: outlinedStyle(),
          child: const Text('Open in Browser'),
        );

    switch (_phase) {
      case _UpdateDialogPhase.available:
        return <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Later'),
          ),
          openInBrowserButton(),
          FilledButton(
            onPressed: _startUpdate,
            style: filledStyle(),
            child: Text(_isAndroid ? 'Download & Install' : 'Update Now'),
          ),
        ];

      case _UpdateDialogPhase.downloading:
        return <Widget>[
          OutlinedButton(
            onPressed: _cancelDownload,
            style: outlinedStyle(),
            child: const Text('Cancel'),
          ),
          openInBrowserButton(),
        ];

      case _UpdateDialogPhase.verifying:
      case _UpdateDialogPhase.preparingWindows:
      case _UpdateDialogPhase.applyingWindows:
        return <Widget>[
          openInBrowserButton(),
        ];

      case _UpdateDialogPhase.androidPermissionRequired:
        return <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Later'),
          ),
          openInBrowserButton(),
          if (_openedPermissionSettings && _downloadedApk != null)
            OutlinedButton(
              onPressed: () =>
                  _checkPermissionAndInstall(showDeniedNotice: true),
              style: outlinedStyle(),
              child: const Text('Install Update'),
            ),
          FilledButton(
            onPressed: _openPermissionSettings,
            style: filledStyle(),
            child: const Text('Open Settings'),
          ),
        ];

      case _UpdateDialogPhase.androidReadyToInstall:
        return <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          openInBrowserButton(),
          FilledButton(
            onPressed: _downloadedApk != null
                ? () => _launchAndroidInstaller(_downloadedApk!)
                : null,
            style: filledStyle(),
            child: const Text('Install Update'),
          ),
        ];

      case _UpdateDialogPhase.error:
        return <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          openInBrowserButton(),
          if (_errorRetryable)
            FilledButton(
              onPressed: _retryUpdate,
              style: filledStyle(),
              child: const Text('Retry'),
            ),
        ];
    }
  }
}
