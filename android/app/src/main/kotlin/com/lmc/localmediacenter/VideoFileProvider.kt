package com.lmc.localmediacenter

import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider

/// 带「文档元数据」的 FileProvider。
///
/// 交给外部播放器的文件都经这里变成 `content://`。AndroidX 的 `FileProvider`
/// 只回答 `_display_name` 与 `_size` 两列，而 `DocumentFile`（SAF 的抽象）在
/// `exists()` 里查询 `document_id`、在 `canRead()` 里要求 `mime_type` 非空 ——
/// 投影里落空的那一列会被丢掉，游标变成「1 行 0 列」，`canRead()` 于是返回
/// false。
///
/// 弹弹 play 概念版正是用 `DocumentFileDanmuSource` 读文件算弹幕 hash 的：
/// `canRead()` 一 false 就拿不到流、hash 为 null、匹配整条路静默放弃 ——
/// 表现是「视频能播，但弹幕不加载，也不报错」。这里把 `DocumentFile` 需要
/// 的几列补出来，让它看起来像一个只读的 DocumentsProvider；`openFile` 等仍由
/// `FileProvider` 负责，权限模型（`exported=false` + 一次性读授权）不变。
///
/// 只补请求到的列，不改变 `projection == null` 时的默认行为；未知列仍按
/// `FileProvider` 的语义返回 null。
class VideoFileProvider : FileProvider() {
    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor {
        if (projection == null) {
            return super.query(uri, projection, selection, selectionArgs, sortOrder)
        }

        // 名称与大小仍由 FileProvider 解析路径、读文件属性；顺带把「路径不在
        // 映射表里」之类的异常原样抛给调用方。
        val base = super.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            selection,
            selectionArgs,
            sortOrder,
        ) ?: return MatrixCursor(emptyArray<String>(), 0)
        if (!base.moveToFirst()) {
            base.close()
            return MatrixCursor(emptyArray<String>(), 0)
        }
        val displayName = base.getString(0) ?: uri.lastPathSegment.orEmpty()
        val size = if (base.isNull(1)) 0L else base.getLong(1)
        base.close()

        val mime = mimeOf(displayName)
        val values = arrayOfNulls<Any>(projection.size)
        projection.forEachIndexed { index, column ->
            values[index] = when (column) {
                OpenableColumns.DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME -> displayName

                OpenableColumns.SIZE,
                DocumentsContract.Document.COLUMN_SIZE -> size

                DocumentsContract.Document.COLUMN_MIME_TYPE -> mime

                // DocumentFile.exists() 只数行数，值取什么都行；用文件名便于排查。
                DocumentsContract.Document.COLUMN_DOCUMENT_ID -> displayName

                // DocumentFile.lastModified() 会查这一列；没有可靠的文件时间就回 0。
                DocumentsContract.Document.COLUMN_LAST_MODIFIED -> 0L

                else -> null
            }
        }
        val columns = Array(projection.size) { projection[it] }
        return MatrixCursor(columns, 1).apply { addRow(values) }
    }

    /// 文件名 → MIME。视频容器由扩展名决定，认不出时退回二进制流。
    private fun mimeOf(displayName: String): String {
        val dot = displayName.lastIndexOf('.')
        val extension = if (dot < 0) "" else displayName.substring(dot + 1).lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
            ?: "application/octet-stream"
    }
}
