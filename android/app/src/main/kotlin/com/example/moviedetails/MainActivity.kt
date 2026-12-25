package com.mirarrapp.Mirarr

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATER_CHANNEL = "com.mirarrapp.Mirarr/app_updater"
        private const val UPDATES_SUBDIR = "updates"
        private const val APK_MIME_TYPE = "application/vnd.android.package-archive"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canRequestPackageInstalls" -> {
                        val canInstall = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(canInstall)
                    }

                    "openInstallPermissionSettings" -> {
                        result.success(openInstallPermissionSettings())
                    }

                    "installApk" -> {
                        val apkPath = call.argument<String>("path")
                        if (apkPath.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK path is missing.", null)
                            return@setMethodCallHandler
                        }
                        handleInstallApk(apkPath, result)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun openInstallPermissionSettings(): Boolean {
        val candidates = mutableListOf<Intent>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            candidates.add(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                )
            )
        }
        candidates.add(Intent(Settings.ACTION_SECURITY_SETTINGS))
        candidates.add(
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName")
            )
        )

        for (intent in candidates) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
                // Try next fallback settings screen.
            } catch (_: SecurityException) {
                // Try next fallback settings screen.
            }
        }
        return false
    }

    private fun handleInstallApk(apkPath: String, result: MethodChannel.Result) {
        val updatesDir = try {
            File(cacheDir, UPDATES_SUBDIR).canonicalFile
        } catch (e: Exception) {
            result.error("CACHE_ERROR", "Unable to access update cache directory.", e.message)
            return
        }

        val apkFile = try {
            File(apkPath).canonicalFile
        } catch (e: Exception) {
            result.error("INVALID_PATH", "Invalid APK file path.", e.message)
            return
        }

        val allowedPrefix = updatesDir.path + File.separator
        if (!apkFile.path.startsWith(allowedPrefix)) {
            result.error(
                "DISALLOWED_PATH",
                "APK file must be located inside the app updates cache directory.",
                null
            )
            return
        }

        if (!apkFile.exists() ||
            !apkFile.isFile ||
            apkFile.length() <= 0L ||
            !apkFile.extension.equals("apk", ignoreCase = true)
        ) {
            result.error("FILE_NOT_FOUND", "Downloaded APK file is missing, empty, or invalid.", null)
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            result.success("permission_required")
            return
        }

        val uri: Uri = try {
            FileProvider.getUriForFile(
                this,
                "$packageName.update_fileprovider",
                apkFile
            )
        } catch (e: Exception) {
            result.error("URI_ERROR", "Could not create install URI for APK.", e.message)
            return
        }

        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, APK_MIME_TYPE)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            clipData = ClipData.newRawUri("APK", uri)
        }

        try {
            startActivity(installIntent)
            result.success("started")
        } catch (e: ActivityNotFoundException) {
            result.error(
                "INSTALLER_NOT_FOUND",
                "No package installer is available on this device. Please use Open in Browser.",
                e.message
            )
        } catch (e: SecurityException) {
            result.error(
                "SECURITY_ERROR",
                "Permission denied while launching the package installer.",
                e.message
            )
        } catch (e: Exception) {
            result.error(
                "INSTALL_ERROR",
                "Could not launch the Android package installer.",
                e.message
            )
        }
    }
}
