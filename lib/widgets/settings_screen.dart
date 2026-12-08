import 'package:Mirarr/functions/regionprovider_class.dart';
import 'package:Mirarr/functions/themeprovider_class.dart';
import 'package:Mirarr/functions/cloudflare_provider.dart';
import 'package:Mirarr/services/cloudflare_sync_service.dart';
import 'package:Mirarr/functions/platform_helper.dart';
import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:Mirarr/widgets/custom_divider.dart';
import 'package:Mirarr/widgets/m3_expressive_spinner.dart';
import 'package:Mirarr/widgets/retro_pixel_widgets.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:Mirarr/database/watch_history_database.dart';
import 'package:Mirarr/models/watch_history_model.dart';
import 'package:Mirarr/functions/get_base_url.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:Mirarr/functions/file_saver.dart' as fs;

class SettingsPage extends StatefulWidget {
  const SettingsPage({Key? key}) : super(key: key);

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final TextEditingController _workerUrlController = TextEditingController();
  final TextEditingController _workerPasswordController = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  bool _obscurePassword = true;
  bool _isSavingConfig = false;
  SyncStatusResult? _syncStatus;

  @override
  void initState() {
    super.initState();
    // Initialize controllers with current values
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final cloudflareProvider =
          Provider.of<CloudflareProvider>(context, listen: false);
      _workerUrlController.text = cloudflareProvider.workerUrl ?? '';
      _workerPasswordController.text = cloudflareProvider.password ?? '';
      Provider.of<ThemeProvider>(context, listen: false)
          .ensureRetroPixelFontLoaded();
      _loadSyncStatus();
    });
  }

  @override
  void dispose() {
    _workerUrlController.dispose();
    _workerPasswordController.dispose();
    super.dispose();
  }

  Future<void> _loadSyncStatus() async {
    final cloudflareProvider =
        Provider.of<CloudflareProvider>(context, listen: false);
    if (cloudflareProvider.isConfigured) {
      final status = await cloudflareProvider.getSyncStatus();
      if (mounted) {
        setState(() {
          _syncStatus = status;
        });
      }
    }
  }

  void _saveCloudflareConfig() async {
    if (_isSavingConfig) return;
    if (_formKey.currentState!.validate()) {
      final cloudflareProvider =
          Provider.of<CloudflareProvider>(context, listen: false);
      final urlText = _workerUrlController.text.trim();
      final passwordText = _workerPasswordController.text;

      setState(() {
        _isSavingConfig = true;
      });

      try {
        await cloudflareProvider.setConfig(
          urlText.isEmpty ? null : urlText,
          passwordText.isEmpty ? null : passwordText,
        );

        if (!cloudflareProvider.isConfigured) {
          if (!mounted) return;
          setState(() {
            _syncStatus = null;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Cloudflare Sync configuration cleared'),
              backgroundColor: Theme.of(context).primaryColor,
            ),
          );
          return;
        }

        final status = await cloudflareProvider.getSyncStatus();
        if (!mounted) return;
        setState(() {
          _syncStatus = status;
        });

        final String message;
        final Color bgColor;
        if (status != null && status.authFailed) {
          message =
              'Saved locally, but the worker rejected the password (401 Unauthorized).';
          bgColor = Colors.red;
        } else if (status != null && !status.isReachable) {
          message =
              'Configuration saved, but could not reach the Cloudflare Worker.';
          bgColor = Colors.orange;
        } else if (status != null && status.errorMessage != null) {
          message = 'Configuration saved, worker error: ${status.errorMessage}';
          bgColor = Colors.red;
        } else {
          message = 'Cloudflare Worker connected successfully!';
          bgColor = Colors.green;
        }

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: bgColor,
          ),
        );
      } finally {
        if (mounted) {
          setState(() {
            _isSavingConfig = false;
          });
        }
      }
    }
  }

  void _clearCloudflareConfig() async {
    final cloudflareProvider =
        Provider.of<CloudflareProvider>(context, listen: false);
    await cloudflareProvider.clearConfig();
    _workerUrlController.clear();
    _workerPasswordController.clear();

    if (!mounted) return;
    setState(() {
      _syncStatus = null;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Cloudflare Sync configuration cleared'),
        backgroundColor: Theme.of(context).primaryColor,
      ),
    );
  }

  void _syncWatchHistory() async {
    final cloudflareProvider =
        Provider.of<CloudflareProvider>(context, listen: false);
    if (!cloudflareProvider.isConfigured) return;

    final result = await cloudflareProvider.syncNow();
    if (!mounted) return;

    final String message;
    if (result.success) {
      if (result.uploadedCount == 0 &&
          result.downloadedCount == 0 &&
          result.deletedLocallyCount == 0) {
        message = 'Watch history is already up to date!';
      } else {
        message =
            'Synced! Uploaded ${result.uploadedCount}, downloaded ${result.downloadedCount}, removed ${result.deletedLocallyCount}.';
      }
    } else if (result.authFailed) {
      message = 'Authentication failed. Check your Worker password.';
    } else {
      message = result.errorMessage ??
          'Failed to sync watch history. Check your connection and Cloudflare setup.';
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: result.success ? Colors.green : Colors.red,
      ),
    );

    if (result.success) {
      await _loadSyncStatus();
    }
  }

  void _forceUploadWatchHistory() async {
    final cloudflareProvider =
        Provider.of<CloudflareProvider>(context, listen: false);
    if (!cloudflareProvider.isConfigured) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Force Upload to Cloudflare'),
        content: const Text(
          'This will update the remote Cloudflare D1 database to match this device. Items deleted locally will be marked deleted for other devices.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Force Upload'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final result = await cloudflareProvider.forceUpload();
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.success
              ? 'Watch history uploaded successfully (${result.uploadedCount} changes)!'
              : (result.errorMessage ??
                  'Failed to upload watch history to Cloudflare.'),
        ),
        backgroundColor: result.success ? Colors.green : Colors.red,
      ),
    );

    if (result.success) {
      await _loadSyncStatus();
    }
  }

  void _forceDownloadWatchHistory() async {
    final cloudflareProvider =
        Provider.of<CloudflareProvider>(context, listen: false);
    if (!cloudflareProvider.isConfigured) return;

    final result = await cloudflareProvider.forceDownload();
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.success
              ? 'Downloaded and merged ${result.downloadedCount} item(s)!'
              : (result.errorMessage ??
                  'Failed to download watch history from Cloudflare.'),
        ),
        backgroundColor: result.success ? Colors.green : Colors.red,
      ),
    );

    if (result.success) {
      await _loadSyncStatus();
    }
  }

  String _formatLastSync(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      extendBody: true,
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        backgroundColor: colorScheme.surface,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: RetroAdaptiveIcon(
            icon: Icons.arrow_back_rounded,
            pixelAsset: RetroPixelAssets.arrowLeft,
            color: colorScheme.onSurface,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (RetroPixelThemeExtension.isActive(context)) ...[
              const RetroPixelSprite(
                assetPath: RetroPixelAssets.gear,
                size: 24,
              ),
              const SizedBox(width: 8),
            ],
            Text(
              'Settings',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Cloudflare Sync Configuration Section
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Cloudflare Sync',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const CustomDivider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Consumer<CloudflareProvider>(
                builder: (context, cloudflareProvider, child) {
                  return Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Configure your Cloudflare Worker and D1 database to sync your watch history across devices. Your worker URL and password are saved locally.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _workerUrlController,
                          decoration: InputDecoration(
                            labelText: 'Cloudflare Worker URL',
                            hintText: 'https://mirarr-sync.your-subdomain.workers.dev',
                            filled: true,
                            fillColor: colorScheme.surfaceContainerHigh,
                            labelStyle: TextStyle(color: colorScheme.primary),
                            hintStyle: TextStyle(color: colorScheme.onSurfaceVariant),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.3)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide(color: colorScheme.primary, width: 2),
                            ),
                          ),
                          style: TextStyle(color: colorScheme.onSurface),
                          keyboardType: TextInputType.url,
                          validator: (value) {
                            final trimmed = value?.trim() ?? '';
                            final hasPassword =
                                _workerPasswordController.text.isNotEmpty;
                            if (trimmed.isEmpty &&
                                (hasPassword ||
                                    !cloudflareProvider.isConfigured)) {
                              return 'Please enter your Cloudflare Worker URL';
                            }
                            if (trimmed.isNotEmpty &&
                                !CloudflareSyncService.isValidWorkerUrl(trimmed)) {
                              return 'Please enter a valid http(s) Worker URL';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _workerPasswordController,
                          decoration: InputDecoration(
                            labelText: 'Worker Password',
                            hintText: 'Enter the SYNC_PASSWORD set on your Worker',
                            filled: true,
                            fillColor: colorScheme.surfaceContainerHigh,
                            labelStyle: TextStyle(color: colorScheme.primary),
                            hintStyle: TextStyle(color: colorScheme.onSurfaceVariant),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_rounded
                                    : Icons.visibility_off_rounded,
                                color: colorScheme.onSurfaceVariant,
                              ),
                              onPressed: () {
                                setState(() {
                                  _obscurePassword = !_obscurePassword;
                                });
                              },
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.3)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide: BorderSide(color: colorScheme.primary, width: 2),
                            ),
                          ),
                          style: TextStyle(color: colorScheme.onSurface),
                          obscureText: _obscurePassword,
                          validator: (value) {
                            final hasUrl =
                                _workerUrlController.text.trim().isNotEmpty;
                            if (hasUrl && (value == null || value.isEmpty)) {
                              return 'Please enter the Worker password';
                            }
                            if (value != null &&
                                CloudflareSyncService.hasInvalidControlChars(
                                    value)) {
                              return 'Worker password cannot contain line breaks';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton(
                              onPressed: (cloudflareProvider.isSyncing ||
                                      _isSavingConfig)
                                  ? null
                                  : _saveCloudflareConfig,
                              style: FilledButton.styleFrom(
                                backgroundColor: colorScheme.primary,
                                foregroundColor: colorScheme.onPrimary,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(24),
                                ),
                              ),
                              child: _isSavingConfig
                                  ? const Text('Connecting...')
                                  : const Text('Save Configuration'),
                            ),
                            OutlinedButton(
                              onPressed: (cloudflareProvider.isSyncing ||
                                      _isSavingConfig)
                                  ? null
                                  : _clearCloudflareConfig,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: colorScheme.onSurface,
                                side: BorderSide(color: colorScheme.outlineVariant),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(24),
                                ),
                              ),
                              child: const Text('Clear'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (cloudflareProvider.isConfigured)
                          Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Row(
                              children: [
                                Icon(
                                  cloudflareProvider.lastAuthFailed
                                      ? Icons.error_rounded
                                      : Icons.check_circle_rounded,
                                  color: cloudflareProvider.lastAuthFailed
                                      ? Colors.redAccent
                                      : Colors.greenAccent,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    cloudflareProvider.lastAuthFailed
                                        ? 'Worker password was rejected (401 Unauthorized)'
                                        : 'Cloudflare Worker configured',
                                    style: TextStyle(
                                      color: cloudflareProvider.lastAuthFailed
                                          ? Colors.redAccent
                                          : Colors.greenAccent,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                        // Sync Section
                        if (cloudflareProvider.isConfigured) ...[
                          const SizedBox(height: 16),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              'Auto-sync between devices',
                              style: TextStyle(
                                color: colorScheme.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              'Automatically sync on startup and whenever watch history changes.',
                              style: TextStyle(
                                color: colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                            value: cloudflareProvider.autoSyncEnabled,
                            onChanged: cloudflareProvider.setAutoSync,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Sync Watch History',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colorScheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (_syncStatus != null) ...[
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.2)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Sync Status',
                                    style: TextStyle(
                                      color: colorScheme.primary,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Local items: ${_syncStatus!.localCount}',
                                    style: TextStyle(color: colorScheme.onSurface),
                                  ),
                                  Text(
                                    _syncStatus!.authFailed
                                        ? 'Remote items: authentication failed'
                                        : _syncStatus!.isReachable
                                            ? 'Remote items: ${_syncStatus!.remoteCount}'
                                            : 'Remote items: worker unreachable',
                                    style: TextStyle(color: colorScheme.onSurface),
                                  ),
                                  if (cloudflareProvider.lastSyncAt != null)
                                    Text(
                                      'Last synced: ${_formatLastSync(cloudflareProvider.lastSyncAt!)}',
                                      style: TextStyle(
                                        color: colorScheme.onSurfaceVariant,
                                        fontSize: 12,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],

                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: cloudflareProvider.isSyncing
                                    ? null
                                    : _syncWatchHistory,
                                icon: cloudflareProvider.isSyncing
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: M3ExpressiveSpinner(size: 16),
                                      )
                                    : const RetroAdaptiveIcon(
                                        icon: Icons.sync_rounded,
                                        pixelAsset: RetroPixelAssets.sync,
                                        size: 18,
                                      ),
                                label: Text(
                                  cloudflareProvider.isSyncing
                                      ? 'Syncing...'
                                      : 'Sync Now',
                                ),
                                style: FilledButton.styleFrom(
                                  backgroundColor: colorScheme.primary,
                                  foregroundColor: colorScheme.onPrimary,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                        RetroPixelThemeExtension.radiusOr(
                                            context, 24)),
                                  ),
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: cloudflareProvider.isSyncing
                                    ? null
                                    : _forceUploadWatchHistory,
                                icon: const RetroAdaptiveIcon(
                                  icon: Icons.cloud_upload_rounded,
                                  pixelAsset: RetroPixelAssets.floppy,
                                  size: 18,
                                ),
                                label: const Text('Force Upload'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: colorScheme.onSurface,
                                  side: BorderSide(color: colorScheme.outlineVariant),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                        RetroPixelThemeExtension.radiusOr(
                                            context, 24)),
                                  ),
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: cloudflareProvider.isSyncing
                                    ? null
                                    : _forceDownloadWatchHistory,
                                icon: const RetroAdaptiveIcon(
                                  icon: Icons.cloud_download_rounded,
                                  pixelAsset: RetroPixelAssets.download,
                                  size: 18,
                                ),
                                label: const Text('Force Download'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: colorScheme.onSurface,
                                  side: BorderSide(color: colorScheme.outlineVariant),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                        RetroPixelThemeExtension.radiusOr(
                                            context, 24)),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                        RetroPixelThemeExtension.radiusOr(context, 20))),
                tileColor: colorScheme.surfaceContainerHigh,
                title: Text('Cloudflare Setup Guide', style: TextStyle(color: colorScheme.primary, fontWeight: FontWeight.bold)),
                onTap: () {
                  launchUrl(Uri.parse('https://github.com/parsamrrelax/mirarr/blob/main/CLOUDFLARE_SETUP.md'));
                },
                trailing: RetroAdaptiveIcon(
                  icon: Icons.arrow_forward_ios_rounded,
                  pixelAsset: RetroPixelAssets.arrowRight,
                  color: colorScheme.primary,
                  size: 18,
                ),
              ),
            ),

            // Import Data Section
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Import Data',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const CustomDivider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Container(
                decoration: RetroPixelThemeExtension.adaptiveDecoration(
                  context,
                  fallbackRadius: 24,
                  color: colorScheme.surfaceContainerHigh,
                  fallbackBorderColor: colorScheme.outlineVariant.withValues(alpha: 0.2),
                ),
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        RetroAdaptiveIcon(
                          icon: Icons.import_contacts_rounded,
                          pixelAsset: RetroPixelAssets.book,
                          color: colorScheme.primary,
                          size: 28,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Import from Letterboxd',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '1. Go to letterboxd.com/settings/data/\n2. Export your data and unzip the downloaded file.\n3. Tap below and select the "watched.csv" file.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _openLetterboxdSettings,
                          icon: const RetroAdaptiveIcon(
                            icon: Icons.open_in_new_rounded,
                            pixelAsset: RetroPixelAssets.globe,
                            size: 18,
                          ),
                          label: const Text('Open Letterboxd'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colorScheme.onSurface,
                            side: BorderSide(color: colorScheme.outlineVariant),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                  RetroPixelThemeExtension.radiusOr(
                                      context, 24)),
                            ),
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: _importLetterboxdCsv,
                          icon: const RetroAdaptiveIcon(
                            icon: Icons.file_upload_rounded,
                            pixelAsset: RetroPixelAssets.folder,
                            size: 18,
                          ),
                          label: const Text('Select watched.csv'),
                          style: FilledButton.styleFrom(
                            backgroundColor: colorScheme.primary,
                            foregroundColor: colorScheme.onPrimary,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                  RetroPixelThemeExtension.radiusOr(
                                      context, 24)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Container(
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.2)),
                ),
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.tv_rounded, color: colorScheme.primary, size: 28),
                        const SizedBox(width: 12),
                        Text(
                          'Import from TV Time',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '1. Use the "TV Time Out by Refract" extension to export either of your movies or series JSON files.\n2. Tap below to select and import the JSON file.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _importTvTimeJson,
                      icon: const Icon(Icons.file_upload_rounded),
                      label: const Text('Select JSON File'),
                      style: FilledButton.styleFrom(
                        backgroundColor: colorScheme.primary,
                        foregroundColor: colorScheme.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Container(
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.2)),
                ),
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.restore_rounded, color: colorScheme.primary, size: 28),
                        const SizedBox(width: 12),
                        Text(
                          'Restore Backup',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Import your exported watched history JSON files (will be merged into existing history) or replace the entire database with a .db backup file.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _importMoviesJson,
                          icon: const Icon(Icons.movie_outlined, size: 18),
                          label: const Text('Movies (JSON)'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colorScheme.onSurface,
                            side: BorderSide(color: colorScheme.outlineVariant),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _importShowsJson,
                          icon: const Icon(Icons.tv_outlined, size: 18),
                          label: const Text('TV Shows (JSON)'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colorScheme.onSurface,
                            side: BorderSide(color: colorScheme.outlineVariant),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                        ),
                        if (!kIsWeb)
                          FilledButton.icon(
                            onPressed: _importDbFile,
                            icon: const Icon(Icons.settings_backup_restore_rounded, size: 18),
                            label: const Text('Database (.db)'),
                            style: FilledButton.styleFrom(
                              backgroundColor: colorScheme.primary,
                              foregroundColor: colorScheme.onPrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Export Data Section
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Export Data',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const CustomDivider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Container(
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.2)),
                ),
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.download_rounded, color: colorScheme.primary, size: 28),
                        const SizedBox(width: 12),
                        Text(
                          'Export Shelf Database',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Export your local shelf database as JSON files (separate for movies and TV shows) or as the SQLite .db file itself.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _exportMoviesJson,
                          icon: const Icon(Icons.movie_outlined, size: 18),
                          label: const Text('Movies (JSON)'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colorScheme.onSurface,
                            side: BorderSide(color: colorScheme.outlineVariant),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _exportShowsJson,
                          icon: const Icon(Icons.tv_outlined, size: 18),
                          label: const Text('TV Shows (JSON)'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colorScheme.onSurface,
                            side: BorderSide(color: colorScheme.outlineVariant),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                        ),
                        if (!kIsWeb)
                          FilledButton.icon(
                            onPressed: _exportDbFile,
                            icon: const Icon(Icons.save_rounded, size: 18),
                            label: const Text('Database (.db)'),
                            style: FilledButton.styleFrom(
                              backgroundColor: colorScheme.primary,
                              foregroundColor: colorScheme.onPrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Region Selection Section
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Select Region',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const CustomDivider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Consumer<RegionProvider>(
                builder: (context, regionProvider, child) {
                  final effectiveLabel =
                      regionProvider.currentRegion == Region.iran
                          ? 'Iran'
                          : 'Worldwide';
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButtonFormField<String>(
                        key: ValueKey(regionProvider.selectedRegion),
                        dropdownColor: colorScheme.surfaceContainerHigh,
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: colorScheme.surfaceContainerHigh,
                          labelText: 'Select Region',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                          labelStyle: TextStyle(color: colorScheme.primary),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide(
                                color:
                                    colorScheme.outlineVariant.withValues(alpha: 0.3)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide:
                                BorderSide(color: colorScheme.primary, width: 2),
                          ),
                        ),
                        initialValue: regionProvider.selectedRegion,
                        style:
                            TextStyle(color: colorScheme.onSurface, fontSize: 16),
                        items: [
                          DropdownMenuItem<String>(
                            value: Region.auto,
                            child: Text('From time zone',
                                style: TextStyle(color: colorScheme.onSurface)),
                          ),
                          DropdownMenuItem<String>(
                            value: Region.iran,
                            child: Text('Iran',
                                style: TextStyle(color: colorScheme.onSurface)),
                          ),
                          DropdownMenuItem<String>(
                            value: Region.worldwide,
                            child: Text('Worldwide',
                                style: TextStyle(color: colorScheme.onSurface)),
                          ),
                        ],
                        onChanged: (String? newValue) {
                          if (newValue != null) {
                            Provider.of<RegionProvider>(context, listen: false)
                                .setRegion(newValue);
                          }
                        },
                      ),
                      if (regionProvider.selectedRegion == Region.auto)
                        Padding(
                          padding: const EdgeInsets.only(left: 12, top: 8),
                          child: Text(
                            'Active region: $effectiveLabel (detected from device time zone)',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),

            // Theme Selection Section
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Row(
                children: [
                  if (RetroPixelThemeExtension.isActive(context)) ...[
                    const RetroPixelSprite(
                      assetPath: RetroPixelAssets.palette,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    'Select Theme',
                    style: TextStyle(
                        color: Theme.of(context).primaryColor, fontSize: 20),
                  ),
                ],
              ),
            ),
            const CustomDivider(),

            // Theme List
            ListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                ListTile(
                  title: const Text('Orange Theme',
                      style: TextStyle(color: Colors.white, fontSize: 16)),
                  trailing: const Icon(Icons.circle, color: Colors.orange),
                  onTap: () {
                    Provider.of<ThemeProvider>(context, listen: false)
                        .setTheme(AppThemes.orangeTheme);
                  },
                ),
                ListTile(
                  title: const Text(
                    'Blue Theme',
                    style: TextStyle(color: Colors.white, fontSize: 16),
                  ),
                  trailing: const Icon(Icons.circle, color: Colors.blue),
                  onTap: () {
                    Provider.of<ThemeProvider>(context, listen: false)
                        .setTheme(AppThemes.blueTheme);
                  },
                ),
                ListTile(
                  title: const Text(
                    'Red Theme',
                    style: TextStyle(color: Colors.white, fontSize: 16),
                  ),
                  trailing: const Icon(Icons.circle, color: Colors.red),
                  onTap: () {
                    Provider.of<ThemeProvider>(context, listen: false)
                        .setTheme(AppThemes.redTheme);
                  },
                ),
                ListTile(
                  title: const Text('Yellow Theme',
                      style: TextStyle(color: Colors.white, fontSize: 16)),
                  trailing: const Icon(Icons.circle, color: Colors.yellow),
                  onTap: () {
                    Provider.of<ThemeProvider>(context, listen: false)
                        .setTheme(AppThemes.yellowTheme);
                  },
                ),
                ListTile(
                  title: const Text('Grey Theme',
                      style: TextStyle(color: Colors.white, fontSize: 16)),
                  trailing: const Icon(Icons.circle, color: Colors.grey),
                  onTap: () {
                    Provider.of<ThemeProvider>(context, listen: false)
                        .setTheme(AppThemes.greyTheme);
                  },
                ),
                ListTile(
                  title: const Text('Brown Theme',
                      style: TextStyle(color: Colors.white, fontSize: 16)),
                  trailing: const Icon(Icons.circle, color: Colors.brown),
                  onTap: () {
                    Provider.of<ThemeProvider>(context, listen: false)
                        .setTheme(AppThemes.brownTheme);
                  },
                ),
                ListTile(
                  title: const Text('Green Theme',
                      style: TextStyle(color: Colors.white, fontSize: 16)),
                  trailing: const Icon(Icons.circle, color: Colors.green),
                  onTap: () {
                    Provider.of<ThemeProvider>(context, listen: false)
                        .setTheme(AppThemes.greenTheme);
                  },
                ),
                ListTile(
                  title: const Text('Mono Theme',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                      )),
                  trailing: const Text(
                    'Mono',
                    style:
                        TextStyle(color: Colors.grey, fontFamily: 'RobotoMono'),
                  ),
                  onTap: () {
                    Provider.of<ThemeProvider>(context, listen: false)
                        .setTheme(AppThemes.monoFontTheme);
                  },
                ),
                ListTile(
                  title: const Text('Nothing',
                      style: TextStyle(color: Colors.white, fontSize: 16)),
                  trailing: const Icon(Icons.circle, color: Colors.grey),
                  onTap: () {
                    Provider.of<ThemeProvider>(context, listen: false)
                        .setTheme(AppThemes.nothingFontTheme);
                  },
                ),
                Consumer<ThemeProvider>(
                  builder: (context, themeProvider, _) {
                    final isSelected = themeProvider.isRetroPixelTheme;
                    return Container(
                      margin: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 4),
                      decoration: isSelected
                          ? RetroPixelThemeExtension.panelDecoration(
                              context,
                              selected: true,
                            )
                          : BoxDecoration(
                              color: colorScheme.surfaceContainerLow
                                  .withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(
                                RetroPixelThemeExtension.radiusOr(context, 10),
                              ),
                              border: Border.all(
                                color: colorScheme.outlineVariant
                                    .withValues(alpha: 0.35),
                              ),
                            ),
                      child: Material(
                        type: MaterialType.transparency,
                        borderRadius: BorderRadius.circular(
                          RetroPixelThemeExtension.radiusOr(context, 10),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          leading: const RetroPixelSprite(
                            assetPath: RetroPixelAssets.arcade,
                            size: 28,
                          ),
                          title: const Text(
                            'Retro Pixel',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontFamily: 'PixelifySans',
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            '16-bit pixel sprites & CRT palette',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.65),
                              fontSize: 12,
                            ),
                          ),
                          trailing: isSelected
                              ? const RetroPixelSprite(
                                  assetPath: RetroPixelAssets.star,
                                  size: 20,
                                )
                              : const RetroPixelSprite(
                                  assetPath: RetroPixelAssets.vhs,
                                  size: 20,
                                  opacity: 0.85,
                                ),
                          onTap: () {
                            themeProvider.setTheme(AppThemes.retroPixelTheme);
                          },
                        ),
                      ),
                    );
                  },
                ),
                if (AppPlatform.isAndroid)
                  Consumer<ThemeProvider>(
                    builder: (context, themeProvider, _) {
                      return ListTile(
                        title: const Text('Material You (Dynamic Colors)',
                            style: TextStyle(color: Colors.white, fontSize: 16)),
                        subtitle: Text(
                          'Use system wallpaper colors',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 12,
                          ),
                        ),
                        trailing: Icon(
                          Icons.palette_outlined,
                          color: themeProvider.isDynamicTheme
                              ? Theme.of(context).primaryColor
                              : Colors.grey,
                        ),
                        onTap: () {
                          themeProvider.setDynamicTheme();
                        },
                      );
                    },
                  ),
                Consumer<ThemeProvider>(
                  builder: (context, themeProvider, _) {
                    if (!themeProvider.isOmarchyLinux) {
                      return const SizedBox.shrink();
                    }
                    return ListTile(
                      title: const Text('Omarchy Theme',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                          )),
                      trailing: const Text(
                        'Omarchy',
                        style: TextStyle(
                          color: Colors.grey,
                          fontFamily: 'RobotoMono',
                        ),
                      ),
                      onTap: () {
                        themeProvider.setOmarchyTheme();
                      },
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _openLetterboxdSettings() async {
    final url = Uri.parse('https://letterboxd.com/settings/data/');
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not launch Letterboxd settings URL')),
        );
      }
    }
  }

  List<List<String>> _parseCsv(String content) {
    final List<List<String>> rows = [];
    List<String> currentRow = [];
    StringBuffer currentField = StringBuffer();
    bool inQuotes = false;

    for (int i = 0; i < content.length; i++) {
      final char = content[i];
      if (inQuotes) {
        if (char == '"') {
          if (i + 1 < content.length && content[i + 1] == '"') {
            currentField.write('"');
            i++; // Skip next quote
          } else {
            inQuotes = false;
          }
        } else {
          currentField.write(char);
        }
      } else {
        if (char == '"') {
          inQuotes = true;
        } else if (char == ',') {
          currentRow.add(currentField.toString().trim());
          currentField.clear();
        } else if (char == '\n' || char == '\r') {
          currentRow.add(currentField.toString().trim());
          currentField.clear();
          if (currentRow.any((field) => field.isNotEmpty)) {
            rows.add(currentRow);
          }
          currentRow = [];
          if (char == '\r' && i + 1 < content.length && content[i + 1] == '\n') {
            i++; // Skip \n
          }
        } else {
          currentField.write(char);
        }
      }
    }
    if (currentField.isNotEmpty || currentRow.isNotEmpty) {
      currentRow.add(currentField.toString().trim());
      if (currentRow.any((field) => field.isNotEmpty)) {
        rows.add(currentRow);
      }
    }
    return rows;
  }

  void _importLetterboxdCsv() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
        withData: true,
        // On web the default blur handling cancels the pick one second after
        // the window regains focus, which races the browser's change event.
        cancelUploadOnWindowBlur: false,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      String content = '';
      if (file.bytes != null) {
        content = utf8.decode(file.bytes!);
      } else if (file.path != null) {
        final ioFile = File(file.path!);
        content = await ioFile.readAsString();
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to read file content')),
          );
        }
        return;
      }

      final rows = _parseCsv(content);
      if (rows.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Selected CSV file is empty')),
          );
        }
        return;
      }

      final header = rows.first.map((e) => e.trim().toLowerCase()).toList();
      final dateIdx = header.indexOf('date');
      final nameIdx = header.indexOf('name');
      final yearIdx = header.indexOf('year');

      if (dateIdx == -1 || nameIdx == -1 || yearIdx == -1) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Invalid Letterboxd CSV. Missing columns: Date, Name, or Year.'),
            ),
          );
        }
        return;
      }

      final region = Provider.of<RegionProvider>(context, listen: false).currentRegion;
      final baseUrl = getBaseUrl(region);
      final apiKey = dotenv.env['TMDB_API_KEY'];

      if (apiKey == null || apiKey.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('TMDB API Key is missing. Check setup.')),
          );
        }
        return;
      }

      if (mounted) {
        final importedCount = await showDialog<int>(
          context: context,
          barrierDismissible: false,
          builder: (context) => ImportProgressDialog(
            csvRows: rows,
            dateIdx: dateIdx,
            nameIdx: nameIdx,
            yearIdx: yearIdx,
            baseUrl: baseUrl,
            apiKey: apiKey,
          ),
        );

        if (importedCount != null && importedCount > 0 && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Successfully imported $importedCount watched movies!'),
              backgroundColor: Colors.green,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error picking or parsing CSV file: $e')),
        );
      }
    }
  }

  void _importTvTimeJson() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: true,
        cancelUploadOnWindowBlur: false,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      String content = '';
      if (file.bytes != null) {
        content = utf8.decode(file.bytes!);
      } else if (file.path != null) {
        final ioFile = File(file.path!);
        content = await ioFile.readAsString();
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to read file content')),
          );
        }
        return;
      }

      final dynamic decoded = json.decode(content);
      if (decoded is! List) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Invalid JSON format. Expected a JSON array.')),
          );
        }
        return;
      }

      if (!mounted) return;
      final region = Provider.of<RegionProvider>(context, listen: false).currentRegion;
      final baseUrl = getBaseUrl(region);
      final apiKey = dotenv.env['TMDB_API_KEY'];

      if (apiKey == null || apiKey.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('TMDB API Key is missing. Check setup.')),
          );
        }
        return;
      }

      if (mounted) {
        final importedCount = await showDialog<int>(
          context: context,
          barrierDismissible: false,
          builder: (context) => TvTimeImportProgressDialog(
            jsonList: decoded,
            baseUrl: baseUrl,
            apiKey: apiKey,
          ),
        );

        if (importedCount != null && importedCount > 0 && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Successfully imported $importedCount items!'),
              backgroundColor: Colors.green,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error picking or parsing JSON file: $e')),
        );
      }
    }
  }

  void _exportMoviesJson() async {
    try {
      final db = WatchHistoryDatabase();
      final movies = await db.getWatchedMovies();
      if (movies.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No watched movies to export.')),
          );
        }
        return;
      }

      final listMap = movies.map((item) => item.toMap()).toList();
      final jsonString = const JsonEncoder.withIndent('  ').convert(listMap);

      if (kIsWeb) {
        fs.saveFile(jsonString, 'watched_movies.json');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Movies exported successfully!'),
              backgroundColor: Colors.green,
            ),
          );
        }
      } else if (Platform.isLinux || Platform.isWindows) {
        final outputFile = await FilePicker.saveFile(
          dialogTitle: 'Save Watched Movies JSON',
          fileName: 'watched_movies.json',
          type: FileType.custom,
          allowedExtensions: ['json'],
        );
        if (outputFile != null) {
          final file = File(outputFile);
          await file.writeAsString(jsonString);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Movies exported successfully to $outputFile'),
                backgroundColor: Colors.green,
              ),
            );
          }
        }
      } else {
        final directory = await getTemporaryDirectory();
        final filePath = '${directory.path}/watched_movies.json';
        final file = File(filePath);
        await file.writeAsString(jsonString);

        await Share.shareXFiles(
          [XFile(filePath)],
          subject: 'Mirarr Watched Movies Export',
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error exporting movies: $e')),
        );
      }
    }
  }

  void _exportShowsJson() async {
    try {
      final db = WatchHistoryDatabase();
      final shows = await db.getWatchedShows();
      if (shows.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No watched TV shows to export.')),
          );
        }
        return;
      }

      final listMap = shows.map((item) => item.toMap()).toList();
      final jsonString = const JsonEncoder.withIndent('  ').convert(listMap);

      if (kIsWeb) {
        fs.saveFile(jsonString, 'watched_shows.json');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('TV shows exported successfully!'),
              backgroundColor: Colors.green,
            ),
          );
        }
      } else if (Platform.isLinux || Platform.isWindows) {
        final outputFile = await FilePicker.saveFile(
          dialogTitle: 'Save Watched TV Shows JSON',
          fileName: 'watched_shows.json',
          type: FileType.custom,
          allowedExtensions: ['json'],
        );
        if (outputFile != null) {
          final file = File(outputFile);
          await file.writeAsString(jsonString);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('TV shows exported successfully to $outputFile'),
                backgroundColor: Colors.green,
              ),
            );
          }
        }
      } else {
        final directory = await getTemporaryDirectory();
        final filePath = '${directory.path}/watched_shows.json';
        final file = File(filePath);
        await file.writeAsString(jsonString);

        await Share.shareXFiles(
          [XFile(filePath)],
          subject: 'Mirarr Watched TV Shows Export',
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error exporting TV shows: $e')),
        );
      }
    }
  }

  void _exportDbFile() async {
    if (kIsWeb) return;
    try {
      final documentsDirectory = await getApplicationDocumentsDirectory();
      final dbPath = p.join(documentsDirectory.path, 'watch_history.db');
      final dbFile = File(dbPath);

      if (!await dbFile.exists()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Database file does not exist yet.')),
          );
        }
        return;
      }

      if (Platform.isLinux || Platform.isWindows) {
        final outputFile = await FilePicker.saveFile(
          dialogTitle: 'Save Database File',
          fileName: 'watch_history.db',
          type: FileType.custom,
          allowedExtensions: ['db'],
        );
        if (outputFile != null) {
          await dbFile.copy(outputFile);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Database exported successfully to $outputFile'),
                backgroundColor: Colors.green,
              ),
            );
          }
        }
      } else {
        final tempDirectory = await getTemporaryDirectory();
        final tempDbPath = p.join(tempDirectory.path, 'watch_history.db');
        await dbFile.copy(tempDbPath);

        await Share.shareXFiles(
          [XFile(tempDbPath)],
          subject: 'Mirarr Database Export',
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error exporting database file: $e')),
        );
      }
    }
  }

  void _importMoviesJson() => _importWatchHistoryJson(
        kind: 'movies',
        progressLabel: 'Importing movie watch history...',
      );

  void _importShowsJson() => _importWatchHistoryJson(
        kind: 'TV shows',
        progressLabel: 'Importing TV shows watch history...',
      );

  Future<void> _importWatchHistoryJson({
    required String kind,
    required String progressLabel,
  }) async {
    bool isDialogOpen = false;
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: true,
        cancelUploadOnWindowBlur: false,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      String content = '';
      if (file.bytes != null) {
        content = utf8.decode(file.bytes!);
      } else if (!kIsWeb && file.path != null) {
        final ioFile = File(file.path!);
        content = await ioFile.readAsString();
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to read file content')),
          );
        }
        return;
      }

      final dynamic decoded = json.decode(content);
      if (decoded is! List) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Invalid JSON format. Expected a JSON list.')),
          );
        }
        return;
      }

      final List<WatchHistoryItem> items = [];
      var skipped = 0;
      for (final rawMap in decoded) {
        if (rawMap is! Map) {
          skipped++;
          continue;
        }
        try {
          items.add(
            WatchHistoryItem.fromMap(Map<String, dynamic>.from(rawMap)),
          );
        } catch (e) {
          skipped++;
          debugPrint('Skipping invalid $kind watch history item: $e');
        }
      }

      if (items.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('No valid $kind watch history items found.')),
          );
        }
        return;
      }

      if (mounted) {
        isDialogOpen = true;
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (context) => PopScope(
            canPop: false,
            child: AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
                side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.3),
                ),
              ),
              content: Row(
                children: [
                  const M3ExpressiveSpinner(size: 28),
                  const SizedBox(width: 20),
                  Expanded(child: Text(progressLabel)),
                ],
              ),
            ),
          ),
        ).then((_) => isDialogOpen = false);
      }

      final db = WatchHistoryDatabase();
      await db.importWatchHistory(items);

      if (mounted && isDialogOpen) {
        Navigator.of(context).pop();
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Successfully imported ${items.length} watched $kind!'
              '${skipped > 0 ? ' Skipped $skipped unreadable entries.' : ''}',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted && isDialogOpen) {
        Navigator.of(context).pop();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error importing $kind: $e')),
        );
      }
    }
  }

  void _importDbFile() async {
    if (kIsWeb) return;
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['db'],
        cancelUploadOnWindowBlur: false,
      );
      if (result == null || result.files.isEmpty || !mounted) return;

      final cloudflareProvider =
          Provider.of<CloudflareProvider>(context, listen: false);
      final file = result.files.first;
      final documentsDirectory = await getApplicationDocumentsDirectory();
      final dbPath = p.join(documentsDirectory.path, 'watch_history.db');

      final db = WatchHistoryDatabase();
      await db.close();

      if (file.bytes != null) {
        final ioFile = File(dbPath);
        await ioFile.writeAsBytes(file.bytes!);
      } else if (file.path != null) {
        final ioFile = File(file.path!);
        await ioFile.copy(dbPath);
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to read database file.')),
          );
        }
        return;
      }

      await cloudflareProvider.onLocalDatabaseReplaced();

      if (mounted) {
        await _loadSyncStatus();
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Database restored successfully!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error restoring database: $e')),
        );
      }
    }
  }
}

class ImportProgressDialog extends StatefulWidget {
  final List<List<String>> csvRows;
  final int dateIdx;
  final int nameIdx;
  final int yearIdx;
  final String baseUrl;
  final String? apiKey;

  const ImportProgressDialog({
    Key? key,
    required this.csvRows,
    required this.dateIdx,
    required this.nameIdx,
    required this.yearIdx,
    required this.baseUrl,
    required this.apiKey,
  }) : super(key: key);

  @override
  _ImportProgressDialogState createState() => _ImportProgressDialogState();
}

class _ImportProgressDialogState extends State<ImportProgressDialog> {
  int _processedCount = 0;
  int _successCount = 0;
  int _failedCount = 0;
  bool _isCancelled = false;
  bool _isFinished = false;
  String _currentMovieName = '';
  final WatchHistoryDatabase _db = WatchHistoryDatabase();

  @override
  void initState() {
    super.initState();
    _startImport();
  }

  void _startImport() async {
    for (int i = 1; i < widget.csvRows.length; i++) {
      if (_isCancelled) break;

      final row = widget.csvRows[i];
      if (row.length <= widget.nameIdx || row.length <= widget.dateIdx || row.length <= widget.yearIdx) {
        if (mounted) {
          setState(() {
            _processedCount++;
            _failedCount++;
          });
        }
        continue;
      }

      final dateStr = row[widget.dateIdx].trim();
      final name = row[widget.nameIdx].trim();
      final yearStr = row[widget.yearIdx].trim();

      if (name.isEmpty) {
        if (mounted) {
          setState(() {
            _processedCount++;
            _failedCount++;
          });
        }
        continue;
      }

      if (mounted) {
        setState(() {
          _currentMovieName = name;
        });
      }

      final date = DateTime.tryParse(dateStr) ?? DateTime.now();

      try {
        int? tmdbId;
        String? title;
        String? posterPath;

        String searchUrl = '${widget.baseUrl}search/movie?api_key=${widget.apiKey}&query=${Uri.encodeComponent(name)}';
        if (yearStr.isNotEmpty) {
          searchUrl += '&primary_release_year=$yearStr';
        }

        var response = await apiClient.get(Uri.parse(searchUrl));
        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          final List<dynamic> results = data['results'] ?? [];
          if (results.isNotEmpty) {
            final first = results.first;
            tmdbId = first['id'];
            title = first['title'];
            posterPath = first['poster_path'];
          }
        }

        if (tmdbId == null && yearStr.isNotEmpty) {
          final fallbackUrl = '${widget.baseUrl}search/movie?api_key=${widget.apiKey}&query=${Uri.encodeComponent(name)}';
          response = await apiClient.get(Uri.parse(fallbackUrl));
          if (response.statusCode == 200) {
            final data = json.decode(response.body);
            final List<dynamic> results = data['results'] ?? [];
            if (results.isNotEmpty) {
              final first = results.first;
              tmdbId = first['id'];
              title = first['title'];
              posterPath = first['poster_path'];
            }
          }
        }

        if (tmdbId != null && title != null) {
          await _db.addMovieToHistory(
            tmdbId: tmdbId,
            title: title,
            posterPath: posterPath,
            watchedAt: date,
          );
          _successCount++;
        } else {
          _failedCount++;
        }
      } catch (e) {
        _failedCount++;
      }

      if (mounted) {
        setState(() {
          _processedCount++;
        });
      }

      await Future.delayed(const Duration(milliseconds: 100));
    }

    if (mounted) {
      setState(() {
        _isFinished = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.csvRows.length - 1;
    final progress = total > 0 ? _processedCount / total : 0.0;

    return PopScope(
      canPop: _isFinished || _isCancelled,
      child: AlertDialog(
        backgroundColor: Colors.grey[900],
        title: Text(
          _isFinished
              ? 'Import Completed'
              : _isCancelled
                  ? 'Import Cancelled'
                  : 'Importing movies...',
          style: const TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_isFinished && !_isCancelled) ...[
              Text(
                'Processing: $_currentMovieName',
                style: const TextStyle(color: Colors.grey, fontSize: 14),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
            ],
            LinearProgressIndicator(
              value: progress,
              backgroundColor: Colors.grey[800],
              valueColor: AlwaysStoppedAnimation<Color>(Theme.of(context).primaryColor),
            ),
            const SizedBox(height: 16),
            Text(
              'Total processed: $_processedCount / $total',
              style: const TextStyle(color: Colors.white),
            ),
            Text(
              'Successful: $_successCount',
              style: const TextStyle(color: Colors.green),
            ),
            Text(
              'Failed / Unmatched: $_failedCount',
              style: const TextStyle(color: Colors.red),
            ),
          ],
        ),
        actions: [
          if (!_isFinished && !_isCancelled)
            TextButton(
              onPressed: () {
                setState(() {
                  _isCancelled = true;
                });
              },
              child: const Text('Cancel', style: TextStyle(color: Colors.red)),
            ),
          if (_isFinished || _isCancelled)
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(_successCount);
              },
              child: Text(
                'Close',
                style: TextStyle(color: Theme.of(context).primaryColor),
              ),
            ),
        ],
      ),
    );
  }
}

class TvTimeImportProgressDialog extends StatefulWidget {
  final List<dynamic> jsonList;
  final String baseUrl;
  final String? apiKey;

  const TvTimeImportProgressDialog({
    Key? key,
    required this.jsonList,
    required this.baseUrl,
    required this.apiKey,
  }) : super(key: key);

  @override
  State<TvTimeImportProgressDialog> createState() => _TvTimeImportProgressDialogState();
}

class _TvTimeImportProgressDialogState extends State<TvTimeImportProgressDialog> {
  int _processedCount = 0;
  int _totalCount = 0;
  int _successCount = 0;
  int _failedCount = 0;
  bool _isCancelled = false;
  bool _isFinished = false;
  bool _isSeries = false;
  String _currentName = '';
  final WatchHistoryDatabase _db = WatchHistoryDatabase();

  // Cache show/movie lookups to avoid redundant API queries
  final Map<String, Map<String, dynamic>?> _tmdbCache = {};

  @override
  void initState() {
    super.initState();
    _startImport();
  }

  Future<Map<String, dynamic>?> _findMovieTmdb({
    required String title,
    int? tvdbId,
    String? imdbId,
    int? year,
    required String baseUrl,
    required String apiKey,
  }) async {
    if (imdbId != null && imdbId.isNotEmpty) {
      try {
        final findUrl = '${baseUrl}find/$imdbId?api_key=$apiKey&external_source=imdb_id';
        final response = await apiClient.get(Uri.parse(findUrl));
        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          final List<dynamic> results = data['movie_results'] ?? [];
          if (results.isNotEmpty) {
            return results.first;
          }
        }
      } catch (_) {}
    }

    if (tvdbId != null) {
      try {
        final findUrl = '${baseUrl}find/$tvdbId?api_key=$apiKey&external_source=tvdb_id';
        final response = await apiClient.get(Uri.parse(findUrl));
        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          final List<dynamic> results = data['movie_results'] ?? [];
          if (results.isNotEmpty) {
            return results.first;
          }
        }
      } catch (_) {}
    }

    // Fallback to search
    try {
      String searchUrl = '${baseUrl}search/movie?api_key=$apiKey&query=${Uri.encodeComponent(title)}';
      if (year != null) {
        searchUrl += '&primary_release_year=$year';
      }
      var response = await apiClient.get(Uri.parse(searchUrl));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final List<dynamic> results = data['results'] ?? [];
        if (results.isNotEmpty) {
          return results.first;
        }
      }

      if (year != null) {
        // Try search without year
        final searchUrlNoYear = '${baseUrl}search/movie?api_key=$apiKey&query=${Uri.encodeComponent(title)}';
        response = await apiClient.get(Uri.parse(searchUrlNoYear));
        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          final List<dynamic> results = data['results'] ?? [];
          if (results.isNotEmpty) {
            return results.first;
          }
        }
      }
    } catch (_) {}

    return null;
  }

  Future<Map<String, dynamic>?> _findTvTmdb({
    required String title,
    int? tvdbId,
    String? imdbId,
    required String baseUrl,
    required String apiKey,
  }) async {
    if (tvdbId != null) {
      try {
        final findUrl = '${baseUrl}find/$tvdbId?api_key=$apiKey&external_source=tvdb_id';
        final response = await apiClient.get(Uri.parse(findUrl));
        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          final List<dynamic> results = data['tv_results'] ?? [];
          if (results.isNotEmpty) {
            return results.first;
          }
        }
      } catch (_) {}
    }

    if (imdbId != null && imdbId.isNotEmpty) {
      try {
        final findUrl = '${baseUrl}find/$imdbId?api_key=$apiKey&external_source=imdb_id';
        final response = await apiClient.get(Uri.parse(findUrl));
        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          final List<dynamic> results = data['tv_results'] ?? [];
          if (results.isNotEmpty) {
            return results.first;
          }
        }
      } catch (_) {}
    }

    // Fallback to search
    try {
      final searchUrl = '${baseUrl}search/tv?api_key=$apiKey&query=${Uri.encodeComponent(title)}';
      final response = await apiClient.get(Uri.parse(searchUrl));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final List<dynamic> results = data['results'] ?? [];
        if (results.isNotEmpty) {
          return results.first;
        }
      }
    } catch (_) {}

    return null;
  }

  void _startImport() async {
    // Determine if movies or series JSON
    final isSeriesDetected = widget.jsonList.any((item) => item is Map && item.containsKey('seasons'));

    if (mounted) {
      setState(() {
        _isSeries = isSeriesDetected;
      });
    }

    if (isSeriesDetected) {
      // Parse series and flatten episodes
      final List<Map<String, dynamic>> watchedEpisodes = [];
      for (var seriesItem in widget.jsonList) {
        if (seriesItem is Map<String, dynamic>) {
          final seriesTitle = seriesItem['title'] as String? ?? 'Unknown Series';
          final idMap = seriesItem['id'] as Map<String, dynamic>?;
          final tvdbId = idMap?['tvdb'] as int?;
          final imdbId = idMap?['imdb'] as String?;
          final seriesCreatedAtStr = seriesItem['created_at'] as String?;

          final seasons = seriesItem['seasons'] as List<dynamic>?;
          if (seasons != null) {
            for (var season in seasons) {
              if (season is Map<String, dynamic>) {
                final seasonNumber = season['number'] as int? ?? 1;
                final episodes = season['episodes'] as List<dynamic>?;
                if (episodes != null) {
                  for (var episode in episodes) {
                    if (episode is Map<String, dynamic>) {
                      final isWatched = episode['is_watched'];
                      if (isWatched == true || isWatched == 'true') {
                        final episodeNumber = episode['number'] as int? ?? 1;
                        final episodeTitle = episode['name'] as String? ?? 'Episode $episodeNumber';
                        final watchedAtStr = episode['watched_at'] as String?;

                        watchedEpisodes.add({
                          'seriesTitle': seriesTitle,
                          'tvdbId': tvdbId,
                          'imdbId': imdbId,
                          'seasonNumber': seasonNumber,
                          'episodeNumber': episodeNumber,
                          'episodeTitle': episodeTitle,
                          'watchedAt': watchedAtStr,
                          'seriesCreatedAt': seriesCreatedAtStr,
                        });
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }

      if (watchedEpisodes.isEmpty) {
        if (mounted) {
          setState(() {
            _isFinished = true;
          });
        }
        return;
      }

      if (mounted) {
        setState(() {
          _totalCount = watchedEpisodes.length;
        });
      }

      for (int i = 0; i < watchedEpisodes.length; i++) {
        if (_isCancelled) break;

        final episode = watchedEpisodes[i];
        final seriesTitle = episode['seriesTitle'] as String;
        final tvdbId = episode['tvdbId'] as int?;
        final imdbId = episode['imdbId'] as String?;
        final seasonNumber = episode['seasonNumber'] as int;
        final episodeNumber = episode['episodeNumber'] as int;
        final episodeTitle = episode['episodeTitle'] as String;
        final watchedAtStr = episode['watchedAt'] as String?;
        final seriesCreatedAtStr = episode['seriesCreatedAt'] as String?;

        if (mounted) {
          setState(() {
            _currentName = '$seriesTitle S${seasonNumber}E$episodeNumber';
          });
        }

        final date = (watchedAtStr != null && watchedAtStr.isNotEmpty)
            ? (DateTime.tryParse(watchedAtStr) ?? DateTime.now())
            : (seriesCreatedAtStr != null && seriesCreatedAtStr.isNotEmpty
                ? (DateTime.tryParse(seriesCreatedAtStr) ?? DateTime.now())
                : DateTime.now());

        try {
          final cacheKey = tvdbId != null ? 'tvdb_$tvdbId' : (imdbId != null ? 'imdb_$imdbId' : 'title_$seriesTitle');
          Map<String, dynamic>? tmdbData;

          if (_tmdbCache.containsKey(cacheKey)) {
            tmdbData = _tmdbCache[cacheKey];
          } else {
            tmdbData = await _findTvTmdb(
              title: seriesTitle,
              tvdbId: tvdbId,
              imdbId: imdbId,
              baseUrl: widget.baseUrl,
              apiKey: widget.apiKey ?? '',
            );
            _tmdbCache[cacheKey] = tmdbData;
          }

          if (tmdbData != null) {
            final tmdbId = tmdbData['id'] as int;
            final resolvedTitle = tmdbData['name'] as String? ?? seriesTitle;
            final posterPath = tmdbData['poster_path'] as String?;

            await _db.addShowToHistory(
              tmdbId: tmdbId,
              title: resolvedTitle,
              posterPath: posterPath,
              watchedAt: date,
              seasonNumber: seasonNumber,
              episodeNumber: episodeNumber,
              episodeTitle: episodeTitle,
            );
            _successCount++;
          } else {
            _failedCount++;
          }
        } catch (e) {
          _failedCount++;
        }

        if (mounted) {
          setState(() {
            _processedCount++;
          });
        }

        await Future.delayed(const Duration(milliseconds: 100));
      }
    } else {
      // Parse movies
      final List<Map<String, dynamic>> watchedMovies = [];
      for (var item in widget.jsonList) {
        if (item is Map<String, dynamic>) {
          final isWatched = item['is_watched'];
          if (isWatched == true || isWatched == 'true') {
            watchedMovies.add(item);
          }
        }
      }

      if (watchedMovies.isEmpty) {
        if (mounted) {
          setState(() {
            _isFinished = true;
          });
        }
        return;
      }

      if (mounted) {
        setState(() {
          _totalCount = watchedMovies.length;
        });
      }

      for (int i = 0; i < watchedMovies.length; i++) {
        if (_isCancelled) break;

        final movie = watchedMovies[i];
        final title = movie['title'] as String? ?? 'Unknown Movie';
        final idMap = movie['id'] as Map<String, dynamic>?;
        final tvdbId = idMap?['tvdb'] as int?;
        final imdbId = idMap?['imdb'] as String?;
        final year = movie['year'] as int?;
        final watchedAtStr = movie['watched_at'] as String?;
        final createdAtStr = movie['created_at'] as String?;

        if (mounted) {
          setState(() {
            _currentName = title;
          });
        }

        final date = (watchedAtStr != null && watchedAtStr.isNotEmpty)
            ? (DateTime.tryParse(watchedAtStr) ?? DateTime.now())
            : (createdAtStr != null && createdAtStr.isNotEmpty
                ? (DateTime.tryParse(createdAtStr) ?? DateTime.now())
                : DateTime.now());

        try {
          final cacheKey = imdbId != null ? 'imdb_$imdbId' : (tvdbId != null ? 'tvdb_$tvdbId' : 'title_$title');
          Map<String, dynamic>? tmdbData;

          if (_tmdbCache.containsKey(cacheKey)) {
            tmdbData = _tmdbCache[cacheKey];
          } else {
            tmdbData = await _findMovieTmdb(
              title: title,
              tvdbId: tvdbId,
              imdbId: imdbId,
              year: year,
              baseUrl: widget.baseUrl,
              apiKey: widget.apiKey ?? '',
            );
            _tmdbCache[cacheKey] = tmdbData;
          }

          if (tmdbData != null) {
            final tmdbId = tmdbData['id'] as int;
            final resolvedTitle = tmdbData['title'] as String? ?? title;
            final posterPath = tmdbData['poster_path'] as String?;

            await _db.addMovieToHistory(
              tmdbId: tmdbId,
              title: resolvedTitle,
              posterPath: posterPath,
              watchedAt: date,
            );
            _successCount++;
          } else {
            _failedCount++;
          }
        } catch (e) {
          _failedCount++;
        }

        if (mounted) {
          setState(() {
            _processedCount++;
          });
        }

        await Future.delayed(const Duration(milliseconds: 100));
      }
    }

    if (mounted) {
      setState(() {
        _isFinished = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _totalCount > 0 ? _processedCount / _totalCount : 0.0;

    return PopScope(
      canPop: _isFinished || _isCancelled,
      child: AlertDialog(
        backgroundColor: Colors.grey[900],
        title: Text(
          _isFinished
              ? 'Import Completed'
              : _isCancelled
                  ? 'Import Cancelled'
                  : (_isSeries ? 'Importing TV Time series...' : 'Importing TV Time movies...'),
          style: const TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_isFinished && !_isCancelled) ...[
              Text(
                'Processing: $_currentName',
                style: const TextStyle(color: Colors.grey, fontSize: 14),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
            ],
            LinearProgressIndicator(
              value: progress,
              backgroundColor: Colors.grey[800],
              valueColor: AlwaysStoppedAnimation<Color>(Theme.of(context).primaryColor),
            ),
            const SizedBox(height: 16),
            Text(
              'Total processed: $_processedCount / $_totalCount',
              style: const TextStyle(color: Colors.white),
            ),
            Text(
              'Successful: $_successCount',
              style: const TextStyle(color: Colors.green),
            ),
            Text(
              'Failed / Unmatched: $_failedCount',
              style: const TextStyle(color: Colors.red),
            ),
          ],
        ),
        actions: [
          if (!_isFinished && !_isCancelled)
            TextButton(
              onPressed: () {
                setState(() {
                  _isCancelled = true;
                });
              },
              child: const Text('Cancel', style: TextStyle(color: Colors.red)),
            ),
          if (_isFinished || _isCancelled)
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(_successCount);
              },
              child: Text(
                'Close',
                style: TextStyle(color: Theme.of(context).primaryColor),
              ),
            ),
        ],
      ),
    );
  }
}
