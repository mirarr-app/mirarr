import 'dart:async';
import 'dart:io';

import 'package:Mirarr/utils/retro_pixel_theme.dart';
import 'package:Mirarr/widgets/retro_pixel_widgets.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Maps network or API exceptions into concise, user-friendly error messages.
String formatNetworkError(Object error) {
  if (error is TimeoutException) {
    return 'Request timed out. Please try again.';
  }
  if (error is SocketException || error is http.ClientException) {
    return 'Could not connect. Check your internet connection and try again.';
  }
  final message = error.toString().toLowerCase();
  if (message.contains('timed out') || message.contains('timeout')) {
    return 'Request timed out. Please try again.';
  }
  if (message.contains('socket') ||
      message.contains('network') ||
      message.contains('connection')) {
    return 'Could not connect. Check your internet connection and try again.';
  }
  if (message.contains('401') || message.contains('unauthorized')) {
    return 'Session expired or unauthorized. Please sign in again.';
  }
  return 'Something went wrong while loading. Please try again.';
}

/// Reusable error state with a retry button supporting both Material 3 and
/// Retro Pixel themes.
class AsyncErrorRetry extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  final bool compact;
  final String retryLabel;

  const AsyncErrorRetry({
    super.key,
    required this.message,
    required this.onRetry,
    this.compact = false,
    this.retryLabel = 'Try Again',
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bool isRetro = RetroPixelThemeExtension.isActive(context);
    final double radius = RetroPixelThemeExtension.radiusOr(context, 20);

    if (compact) {
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: RetroPixelThemeExtension.adaptiveDecoration(
          context,
          fallbackRadius: 16,
          color: colorScheme.errorContainer.withValues(alpha: 0.25),
          fallbackBorderColor: colorScheme.error.withValues(alpha: 0.35),
          retroBorderColor: colorScheme.error,
        ),
        child: Row(
          children: [
            RetroAdaptiveIcon(
              icon: Icons.cloud_off_rounded,
              pixelAsset: RetroPixelAssets.warning,
              size: 22,
              pixelSize: 20,
              color: colorScheme.error,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.tonal(
              onPressed: onRetry,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    RetroPixelThemeExtension.radiusOr(context, 20),
                  ),
                ),
              ),
              child: Text(retryLabel),
            ),
          ],
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: RetroPixelThemeExtension.adaptiveDecoration(
              context,
              fallbackRadius: 24,
              color: colorScheme.surfaceContainerHigh,
              fallbackBorderColor:
                  colorScheme.outlineVariant.withValues(alpha: 0.3),
              includeShadow: isRetro,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RetroAdaptiveIcon(
                  icon: Icons.cloud_off_rounded,
                  pixelAsset: RetroPixelAssets.warning,
                  size: 48,
                  pixelSize: 44,
                  color: colorScheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(retryLabel),
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(radius),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
