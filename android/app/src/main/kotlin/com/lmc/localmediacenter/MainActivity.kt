package com.lmc.localmediacenter

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Environment
import android.os.SystemClock
import android.os.storage.StorageManager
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
            "resolveStoragePath" -> result.success(
                resolveStoragePath(call.argument("path")),
            )
            "openFile" -> openFile(
                call.argument("path"),
                call.argument("mime"),
                call.argument("package"),
                result,
            )
            "isPackageInstalled" -> result.success(
                isPackageInstalled(call.argument("package")),
            )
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

    /// 内部存储与各外置卷 (U 盘 / SD 卡) 的根目录，给「添加媒体库」的快捷入口用。
    ///
    /// 用 `StorageManager.storageVolumes` 而不是 `getExternalFilesDirs`：后者只列出
    /// 已经有应用私有目录的卷 —— 刚插上的 U 盘往往还不在里面 (本机实测：插着 U 盘时
    /// 快捷入口只有内部存储，而用户想加的恰恰是刚插上的那块盘)。`directory` 需要
    /// API 30 (minSdk 就是 30)，拿到的是 `/storage/1231-100E` 这种真实可读路径
    /// (前提是有「所有文件访问」，添加入口本来就要求先拿到它)。
    private fun storageRoots(): List<String> {
        val roots = linkedSetOf<String>()
        getSystemService(StorageManager::class.java)
            ?.storageVolumes
            ?.forEach { volume ->
                if (volume.state != Environment.MEDIA_MOUNTED) return@forEach
                val dir = volume.directory?.absolutePath ?: return@forEach
                roots.add(dir)
            }
        // 兜底：拿不到 StorageVolume 列表的机器上退回老路，至少还能加内部存储。
        if (roots.isEmpty()) {
            Environment.getExternalStorageDirectory()?.absolutePath?.let {
                roots.add(it)
            }
        }
        return roots.toList()
    }

    /// 开一次选择器。
    ///
    /// 异常必须在这里回掉：Dart 侧那个 Future 只在收到回复或 90 秒超时后才结束
    /// (`FolderPicker.timeout`)，只 catch `ActivityNotFoundException` 的话，
    /// `SecurityException` 之类的逃逸会让它挂到超时；而 `pending*` 不清掉，
    /// 之后每次点选择器都回 `busy` —— 选择器从此永久卡死。
    ///
    /// 另外给待回复的 Result 记一个起始时刻：系统始终没回 `onActivityResult` 时
    /// (低内存回收、某些 ROM 吞掉 SAF 回调)，那条 Result 会一直挂在伴生对象里，
    /// 之后的请求全被判成 `busy`。超过 [PICK_STALE_MILLIS] 的一律当作已经丢了
    /// (Dart 侧 90 秒就放弃了)，回复掉再接受新的。
    private fun pickFolder(result: MethodChannel.Result) {
        if (takeStale(pendingFolder) == false) {
            result.error("busy", "选择器已经打开", null)
            return
        }
        pendingFolder = PendingPick(result, SystemClock.elapsedRealtime())
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            startActivityForResult(intent, REQUEST_FOLDER)
        } catch (error: ActivityNotFoundException) {
            pendingFolder = null
            result.error("picker_unavailable", "系统里没有文件夹选择器", null)
        } catch (error: Exception) {
            pendingFolder = null
            result.error("picker_failed", "打不开文件夹选择器：${describe(error)}", null)
        }
    }

    private fun pickFile(result: MethodChannel.Result) {
        if (takeStale(pendingFile) == false) {
            result.error("busy", "选择器已经打开", null)
            return
        }
        pendingFile = PendingPick(result, SystemClock.elapsedRealtime())
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }
        try {
            startActivityForResult(intent, REQUEST_FILE)
        } catch (error: ActivityNotFoundException) {
            pendingFile = null
            result.error("picker_unavailable", "系统里没有文件选择器", null)
        } catch (error: Exception) {
            pendingFile = null
            result.error("picker_failed", "打不开文件选择器：${describe(error)}", null)
        }
    }

    /// 手上那条待回复的请求还能不能继续等。
    ///
    /// 返回 null 表示没有在等的，true 表示等得太久 (已回复成 `picker_lost`，
    /// 可以接新的)，false 表示真的还在等 —— 这时新请求按 `busy` 拒绝。
    private fun takeStale(pending: PendingPick?): Boolean? {
        if (pending == null) return null
        if (!pending.isStale(SystemClock.elapsedRealtime())) return false
        replyError(pending.result, "picker_lost", "上一次选择没有返回结果")
        return true
    }

    private fun describe(error: Exception): String =
        error.message?.takeIf { it.isNotBlank() } ?: error.javaClass.simpleName

    /// 销毁时把还挂着的选择器回复掉 (Activity 正在退出，用户看不到结果了)。
    ///
    /// 只是尽力而为：引擎可能已经先一步销毁，那条回复会抛异常 —— 吞掉即可，
    /// Dart 侧还有超时兜底 (见 `FolderPicker.timeout`)。
    override fun onDestroy() {
        if (isFinishing) {
            replyError(pendingFolder?.result, "picker_lost", "选择器没有返回结果")
            replyError(pendingFile?.result, "picker_lost", "选择器没有返回结果")
            pendingFolder = null
            pendingFile = null
        }
        super.onDestroy()
    }

    /// 回复一个可能已经失效的 Result。
    ///
    /// Activity 被系统回收重建之后 `onActivityResult` 落到新实例上，手上那个 Result
    /// 属于**旧引擎**：直接 `success` / `error` 会抛 `IllegalStateException`。
    /// 所有「可能已经过期」的回复 (onActivityResult 与 onDestroy) 都走这两个小工具，
    /// 抛了就吞掉 —— Dart 侧收不到也无所谓，它有超时兜底。
    private fun replySuccess(result: MethodChannel.Result?, value: Any?) {
        if (result == null) return
        try {
            result.success(value)
        } catch (_: Exception) {
            // 引擎已销毁。
        }
    }

    private fun replyError(
        result: MethodChannel.Result?,
        code: String,
        message: String,
    ) {
        if (result == null) return
        try {
            result.error(code, message, null)
        } catch (_: Exception) {
            // 引擎已销毁。
        }
    }

    /// 把视频交给系统里注册的播放器。
    ///
    /// 这里的 `content://` 由 FileProvider 提供：`file://` 从 targetSdk 24 起会直接
    /// 抛 FileUriExposedException。读权限只随这一次 Intent 下发。
    ///
    /// [targetPackage] 非空时只在那个应用里找接收者 (「弹弹 play 概念版」那一档)：
    /// 先确认它装没装，再让系统按它的 Intent filter 挑入口 —— 不写死 Activity 类名，
    /// 概念版以后换入口也不用改这里。它不认这个文件时回 `no_handler`，没装时回
    /// `package_missing`，两条都给 Dart 侧翻成人话。
    private fun openFile(
        path: String?,
        mime: String?,
        targetPackage: String?,
        result: MethodChannel.Result,
    ) {
        if (path.isNullOrBlank()) {
            result.error("bad_args", "没有可打开的文件", null)
            return
        }
        val file = File(path)
        if (!file.isFile) {
            result.error("file_not_found", "视频文件不存在", null)
            return
        }
        if (!targetPackage.isNullOrBlank() && !isPackageInstalled(targetPackage)) {
            result.error("package_missing", "没有安装这个应用", null)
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
            if (!targetPackage.isNullOrBlank()) {
                setPackage(targetPackage)
            }
        }
        try {
            startActivity(intent)
            result.success(null)
        } catch (error: ActivityNotFoundException) {
            if (!targetPackage.isNullOrBlank()) {
                result.error("no_handler", "这个应用不接受这种文件", null)
            } else {
                result.error("no_handler", "系统里没有能播放它的应用", null)
            }
        } catch (error: Exception) {
            // SecurityException 等：必须回一次，否则调用方的 Future 要挂到超时。
            result.error("open_failed", "无法调起播放器：${describe(error)}", null)
        }
    }

    /// 设备上装没装 [package]。
    ///
    /// Android 11 起的包可见性会让 `getPackageInfo` 对没在 `<queries>` 里声明的包
    /// 抛 NameNotFoundException —— 概念版的包名已经在 Manifest 的 `<queries>` 里
    /// 声明过，查不到就是真的没装。
    private fun isPackageInstalled(packageName: String?): Boolean {
        if (packageName.isNullOrBlank()) return false
        return try {
            packageManager.getPackageInfo(packageName, 0)
            true
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQUEST_FOLDER -> {
                val pending = pendingFolder ?: return
                pendingFolder = null
                val result = pending.result
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    replySuccess(result, null)
                    return
                }
                val path = treeUriToPath(uri)
                if (path == null) {
                    replyError(result, "unmappable_path", "无法把这个位置换算成文件路径")
                    return
                }
                if (!File(path).canRead()) {
                    replyError(result, "permission_denied", "这个位置读不了，请先开启「所有文件访问」")
                    return
                }
                replySuccess(result, path)
            }
            REQUEST_FILE -> {
                val pending = pendingFile ?: return
                pendingFile = null
                val result = pending.result
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    replySuccess(result, null)
                    return
                }
                val copy = copyToCache(uri)
                if (copy == null) {
                    replyError(result, "read_failed", "读取选中的文件失败")
                } else {
                    replySuccess(result, copy)
                }
            }
        }
    }

    /// SAF 的 tree id → 真实文件路径。
    ///
    /// `DocumentsContract` 的 document id 形如 `primary:Movies/Anime` 或
    /// `1A2B-3C4D:Anime`：`primary` 是内部存储，其余是外置卷 (SD 卡 / U 盘) 的卷 id。
    ///
    /// **外置卷的挂载点不能按 `/storage/<卷 id>` 硬拼**：本机 (TB371FC / ZUI,
    /// 2026-11-02 实测 U 盘 1231-100E) 应用能读的是 `/mnt/media_rw/1231-100E`，
    /// `/storage/1231-100E` 根本不存在 —— 按 `/storage` 拼出来的路径一路传到
    /// `canRead()` 就变成「这个位置读不了，请先开启「所有文件访问」」，把用户引到
    /// 权限设置里白转一圈。这里改成问 `StorageManager` 要该卷的目录，再退回两个
    /// 常见的挂载点。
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
            else -> volumeRoot(volume) ?: return null
        }
        return if (relative.isEmpty()) root else File(root, relative).absolutePath
    }

    /// 外置卷 id (例如 `1231-100E`) → 应用真正读得动的根目录。
    ///
    /// 先问 `StorageManager`：`StorageVolume.directory` 就是本机 vold 给出的真实挂载点
    /// (内部存储 `/storage/emulated/0`、外置卷在有些 ROM 上是 `/storage/<卷 id>`，
    /// 在这台机上是 `/mnt/media_rw/<卷 id>`)。拿不到就退回这两个常见位置。
    ///
    /// 卷 id 的大小写不能信：SAF 的 tree id、用户手输、`StorageVolume.uuid` 三处
    /// 可能不一致 (实测有 ROM 上 tree id 是小写、挂载点是大写)。所以两条路都按
    /// `equals(..., ignoreCase = true)` 比，退回路还要在父目录里逐个匹配名字，
    /// 不能拿卷 id 直接拼字符串。
    private fun volumeRoot(volumeId: String): String? {
        getSystemService(StorageManager::class.java)
            ?.storageVolumes
            ?.forEach { volume ->
                val matches =
                    volume.uuid?.equals(volumeId, ignoreCase = true) == true ||
                        volume.directory?.name?.equals(volumeId, ignoreCase = true) == true
                if (!matches) return@forEach
                val dir = volume.directory?.absolutePath ?: return@forEach
                if (File(dir).exists()) return dir
            }
        for (parent in listOf("/storage", "/mnt/media_rw")) {
            val match = try {
                File(parent).listFiles()?.firstOrNull {
                    it.name.equals(volumeId, ignoreCase = true)
                }
            } catch (_: Exception) {
                null
            }
            if (match != null && match.exists()) return match.absolutePath
        }
        return null
    }

    /// 把用户输入 / 选择器换出来的路径落到本机真正可读的挂载点。
    ///
    /// `/storage/<卷 id>` 是 Android 文档里的写法，但外置卷在部分 ROM 上只挂在
    /// `/mnt/media_rw/<卷 id>` (本机 iPlay60 / Android 15 实测)，用户按习惯填前者
    /// 只会得到「目录不存在」。这里只改卷根那一段：卷 id → `StorageVolume.directory`
    /// 或常见的两个挂载点，后面的子目录原样拼回去。映射不出来就原样返回，让 Dart
    /// 侧照常校验并给出「目录不存在」。
    private fun resolveStoragePath(path: String?): String? {
        val raw = path?.trim().orEmpty()
        if (raw.isEmpty()) return null
        val normalized = raw.trimEnd('/').ifEmpty { "/" }
        if (File(normalized).exists()) return normalized

        // /sdcard 与 /storage/self/primary 都是内部存储的别名。
        for (alias in listOf("/sdcard", "/storage/self/primary")) {
            if (normalized == alias || normalized.startsWith("$alias/")) {
                val suffix = normalized.substring(alias.length)
                val candidate =
                    Environment.getExternalStorageDirectory().absolutePath + suffix
                if (File(candidate).exists()) return candidate
            }
        }

        for (prefix in listOf("/storage/", "/mnt/media_rw/")) {
            if (!normalized.startsWith(prefix)) continue
            val rest = normalized.substring(prefix.length)
            val separator = rest.indexOf('/')
            val volumeId = if (separator < 0) rest else rest.substring(0, separator)
            if (volumeId.isEmpty() ||
                volumeId.equals("emulated", ignoreCase = true) ||
                volumeId.equals("self", ignoreCase = true)
            ) {
                continue
            }
            val root = volumeRoot(volumeId) ?: continue
            val suffix = if (separator < 0) "" else rest.substring(separator)
            val candidate = root + suffix
            if (File(candidate).exists()) return candidate
        }
        return normalized
    }

    /// SAF 选中的文件先抄进应用缓存，再交给 Dart 侧按普通路径解析。
    ///
    /// 每次导入顺手清一遍旧副本：这个目录原先只进不出，用久了会慢慢堆满
    /// (导入一次就是一份原文件)。过期界线给得很宽 (7 天)，只删确定没人再用的。
    private fun copyToCache(uri: Uri): String? {
        return try {
            val name = displayName(uri) ?: "import-${System.currentTimeMillis()}"
            val directory = File(cacheDir, "imports").apply { mkdirs() }
            pruneImports(directory)
            val target = File(directory, name.replace('/', '_'))
            contentResolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            }
            if (target.isFile) target.absolutePath else null
        } catch (error: Exception) {
            null
        }
    }

    /// 删掉 [directory] 里超过 [IMPORT_MAX_AGE_MILLIS] 没动过的导入副本。
    private fun pruneImports(directory: File) {
        val deadline = System.currentTimeMillis() - IMPORT_MAX_AGE_MILLIS
        directory.listFiles()?.forEach { file ->
            try {
                if (file.isFile && file.lastModified() < deadline) file.delete()
            } catch (_: Exception) {
                // 删不掉就算了：缓存目录由系统兜底清理，不值得影响导入本身。
            }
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

        /// 导入副本的保留期 (7 天)。
        const val IMPORT_MAX_AGE_MILLIS = 7L * 24 * 60 * 60 * 1000

        /// 选择请求的最长等待时间 (2 分钟)。
        const val PICK_STALE_MILLIS = 2L * 60 * 1000

        /// 待回复的选择器请求。
        ///
        /// **放在伴生对象里而不是实例字段**：Activity 被系统回收重建 (低内存、
        /// 或某些 ROM 上打开 SAF 时) 之后实例字段就没了，`onActivityResult` 回到
        /// 新实例上却找不到 Result，Dart 侧那个 Future 便永远不完成 ——
        /// 「添加媒体库」永久卡住。挂在类上就能跨这一次重建活下来。
        ///
        /// 它会连 Dart 引擎一起留住，所以配一个过期判据 ([PICK_STALE_MILLIS])：
        /// 系统始终不回 `onActivityResult` 时不能让它一直挡着后面的请求。
        var pendingFolder: PendingPick? = null
        var pendingFile: PendingPick? = null
    }

    /// 一条还等着 `onActivityResult` 的选择请求。
    private class PendingPick(
        val result: MethodChannel.Result,
        val startedAt: Long,
    ) {
        /// 超过 [PICK_STALE_MILLIS] 就认定系统不会回了：Dart 侧等 90 秒就放弃
        /// (`FolderPicker.timeout`)，两分钟之后还能来的新请求，说明旧的早就没戏。
        fun isStale(now: Long): Boolean = now - startedAt > PICK_STALE_MILLIS
    }
}
