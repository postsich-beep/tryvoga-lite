package io.github.postsichbeep.chutky

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Крім запуску застосунку, дає йому встановити власне оновлення: повідомляє номер
 * встановленої збірки, перевіряє завантажений файл і відкриває системне встановлення.
 * Завантажує файл сам застосунок (lib/update).
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chutky/update")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "versionCode" -> result.success(installedCode())
                        "updateDir" -> result.success(updateDir().path)
                        "apkVersionCode" -> result.success(downloadedCode())
                        "install" -> result.success(install())
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("update", e.message ?: e.javaClass.simpleName, null)
                }
            }
    }

    private fun updateDir(): File = File(cacheDir, "upd").apply { mkdirs() }

    @Suppress("DEPRECATION")
    private fun installedCode(): Long {
        val info = packageManager.getPackageInfo(packageName, 0)
        return if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
    }

    /** Номер збірки завантаженого файла, якщо це справді наш застосунок; інакше -1. */
    @Suppress("DEPRECATION")
    private fun downloadedCode(): Long {
        val file = File(updateDir(), ApkProvider.FILE_NAME)
        if (!file.exists() || file.length() < 100_000) return -1
        val info = packageManager.getPackageArchiveInfo(file.path, 0) ?: return -1
        if (info.packageName != packageName) return -1
        return if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
    }

    /**
     * Відкриває системне встановлення завантаженого файла. Якщо Android ще не дозволив
     * цьому застосунку встановлювати оновлення, відкриває перемикач дозволу.
     */
    private fun install(): String {
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")),
            )
            return "permission"
        }
        val uri = Uri.parse("content://$packageName.apk/${ApkProvider.FILE_NAME}")
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, ApkProvider.MIME)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
        return "started"
    }
}
