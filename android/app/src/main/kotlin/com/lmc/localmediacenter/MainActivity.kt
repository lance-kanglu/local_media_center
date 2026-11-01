package com.lmc.localmediacenter

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Android 侧的平台能力入口。
///
/// Dart 侧只通过 `local_media_center/platform` 这一个通道说话，集中处理四件事：
/// 应用私有目录、全盘访问权限、文件夹/文件选择器、把视频交给系统播放器。
/// 通道实现在这里，Dart 封装见 `lib/services/platform_bridge.dart`。
class MainActivity : FlutterActivity() {
    private var folderResult: MethodChannel.Result? = null
    private var fileResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL,
        ).setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getDataDirectory" -> result.success(filesDir.absolutePath)
            "hasAllFilesAccess" -> result.success(Environment.isExternalStorageManager())
            // 返回「系统里有没有真的打开某个页面」：国产 ROM 三个 Intent 都可能没人接，
            // Dart 侧据此从「送你去设置」改成「教你自己去找」。
            "requestAllFilesAccess" -> result.success(openAllFilesAccessSettings())
            "getStorageRoots" -> result.success(storageRoots())
            "openFile" -> openFile(call.argument("path"), call.argument("mime"), result)
            "pickFolder" -> pickFolder(result)
            "pickFile" -> pickFile(result)
            else -> result.notImplemented()
        }
    }

    /// 系统里「所有文件访问」的开关页，返回有没有真的打开。
    ///
    /// 依次试三个入口：应用级的「所有文件访问」页、全局的「所有文件访问」页、
    /// 应用详情页。国产 ROM 常把这项权限收进自家权限管家 (有的连全局页都没有)，
    /// 三个都打不开时返回 false，由 Dart 侧让用户手动去找 —— 点了「去开启」却
    /// 什么都不发生，比给一段说明更像是按钮坏了。
    private fun openAllFilesAccessSettings(): Boolean {
        val intents = listOf(
            Intent(
                Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                Uri.parse("package:$packageName"),
            ),
            Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName"),
            ),
        )
        for (intent in intents) {
            try {
                startActivity(intent)
                return true
            } catch (_: Exception) {
                // SecurityException / ActivityNotFoundException 都往下一档退。
            }
        }
        return false
    }

    /// 内部存储与各外置存储的根目录，给「添加媒体库」的快捷入口用。
    private fun storageRoots(): List<String> {
        val roots = linkedSetOf<String>()
        Environment.getExternalStorageDirectory()?.absolutePath?.let { roots.add(it) }
        getExternalFilesDirs(null)?.forEach { dir ->
            val path = dir?.absolutePath ?: return@forEach
            val marker = path.indexOf("/Android/data/")
            if (marker > 0) {
                roots.add(path.substring(0, marker))
            }
        }
        return roots.toList()
    }

    private fun pickFolder(result: MethodChannel.Result) {
        if (folderResult != null) {
            result.error("busy", "选择器已经打开", null)
            return
        }
        folderResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            startActivityForResult(intent, REQUEST_FOLDER)
        } catch (error: ActivityNotFoundException) {
            folderResult = null
            result.error("picker_unavailable", "系统里没有文件夹选择器", null)
        }
    }

    private fun pickFile(result: MethodChannel.Result) {
        if (fileResult != null) {
            result.error("busy", "选择器已经打开", null)
            return
        }
        fileResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }
        try {
            startActivityForResult(intent, REQUEST_FILE)
        } catch (error: ActivityNotFoundException) {
            fileResult = null
            result.error("picker_unavailable", "系统里没有文件选择器", null)
        }
    }

    /// 把视频交给系统里注册的播放器。
    ///
    /// 这里的 `content://` 由 FileProvider 提供：`file://` 从 targetSdk 24 起会直接
    /// 抛 FileUriExposedException。读权限只随这一次 Intent 下发。
    private fun openFile(path: String?, mime: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank()) {
            result.error("bad_args", "没有可打开的文件", null)
            return
        }
        val file = File(path)
        if (!file.isFile) {
            result.error("file_not_found", "视频文件不存在", null)
            return
        }
        val uri = try {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        } catch (error: IllegalArgumentException) {
            result.error("unmappable_path", "无法把这个文件交给系统", null)
            return
        }
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime ?: "video/*")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            clipData = ClipData.newRawUri("", uri)
        }
        try {
            startActivity(intent)
            result.success(null)
        } catch (error: ActivityNotFoundException) {
            result.error("no_handler", "系统里没有能播放它的应用", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQUEST_FOLDER -> {
                val result = folderResult ?: return
                folderResult = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result.success(null)
                    return
                }
                val path = treeUriToPath(uri)
                if (path == null) {
                    result.error("unmappable_path", "无法把这个位置换算成文件路径", null)
                    return
                }
                if (!File(path).canRead()) {
                    result.error("permission_denied", "这个位置读不了，请先开启「所有文件访问」", null)
                    return
                }
                result.success(path)
            }
            REQUEST_FILE -> {
                val result = fileResult ?: return
                fileResult = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result.success(null)
                    return
                }
                val copy = copyToCache(uri)
                if (copy == null) {
                    result.error("read_failed", "读取选中的文件失败", null)
                } else {
                    result.success(copy)
                }
            }
        }
    }

    /// SAF 的 tree id → 真实文件路径。
    ///
    /// `DocumentsContract` 的 document id 形如 `primary:Movies/Anime` 或
    /// `1A2B-3C4D:Anime`：`primary` 是内部存储，其余是外置存储的卷 id。
    private fun treeUriToPath(uri: Uri): String? {
        val documentId = try {
            DocumentsContract.getTreeDocumentId(uri)
        } catch (error: Exception) {
            return null
        }
        val separator = documentId.indexOf(':')
        if (separator < 0) {
            return null
        }
        val volume = documentId.substring(0, separator)
        val relative = documentId.substring(separator + 1)
        val root = when (volume) {
            "primary" -> Environment.getExternalStorageDirectory().absolutePath
            "home" -> File(Environment.getExternalStorageDirectory(), "Documents").absolutePath
            else -> "/storage/$volume"
        }
        return if (relative.isEmpty()) root else File(root, relative).absolutePath
    }

    /// SAF 选中的文件先抄进应用缓存，再交给 Dart 侧按普通路径解析。
    private fun copyToCache(uri: Uri): String? {
        return try {
            val name = displayName(uri) ?: "import-${System.currentTimeMillis()}"
            val directory = File(cacheDir, "imports").apply { mkdirs() }
            val target = File(directory, name.replace('/', '_'))
            contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            }
            if (target.isFile) target.absolutePath else null
        } catch (error: Exception) {
            null
        }
    }

    private fun displayName(uri: Uri): String? {
        contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0) {
                    return cursor.getString(index)
                }
            }
        }
        return null
    }

    private companion object {
        const val CHANNEL = "local_media_center/platform"
        const val REQUEST_FOLDER = 0x4C10
        const val REQUEST_FILE = 0x4C11
    }
}
