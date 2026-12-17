package com.toneisle.toneisle.audio

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

/**
 * SAF 文件服务：导入、另存为、可用空间、分享，以及覆盖写回所需的
 * 备份 / 原子替换 / 回滚（PRD §5.2.2、§7.1）。
 */
class SafFileService(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var pendingResult: MethodChannel.Result? = null
    private var pendingRequest: Int = 0
    private var pendingSaveFile: File? = null
    private var pendingMultiple = false

    /** ACTION_SEND 分享进来的临时 URI（本次进程内有效）。 */
    var sharedAudioUri: String? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickAudio" -> startPicker(result, multiple = false)
            // 多轨入口：一次勾选多个音频，分别建立音轨（PRD §14.6）。
            "pickAudioFiles" -> startPicker(result, multiple = true)
            "createDocument" -> startCreate(
                result,
                call.argument<String>("fileName") ?: "音频.mp3",
                call.argument<String>("mime") ?: "audio/mpeg",
            )
            // 把应用私有目录的录音产物另存到用户选择的位置（ACTION_CREATE_DOCUMENT）。
            "saveFile" -> startSaveFile(
                result,
                call.argument<String>("path") ?: "",
                call.argument<String>("fileName") ?: "音频.m4a",
                call.argument<String>("mime") ?: "audio/mp4",
            )
            "freeBytes" -> result.success(freeBytes())
            "getSharedAudio" -> {
                val shared = sharedAudioUri
                result.success(
                    if (shared == null) {
                        null
                    } else {
                        mapOf("uri" to shared, "displayName" to displayName(Uri.parse(shared)))
                    },
                )
            }
            "listBackups" -> result.success(listBackups())
            "deleteBackup" -> result.success(deleteBackup(call.argument<String>("path") ?: ""))
            "restoreBackup" -> result.success(restoreBackup(call.argument<String>("projectId") ?: ""))
            "share" -> {
                val uri = Uri.parse(call.argument<String>("uri") ?: "")
                val mime = call.argument<String>("mime") ?: "audio/*"
                result.success(share(uri, mime))
            }
            "persistPermission" -> {
                val uri = Uri.parse(call.argument<String>("uri") ?: "")
                result.success(persist(uri))
            }
            else -> result.notImplemented()
        }
    }

    private fun startPicker(result: MethodChannel.Result, multiple: Boolean) {
        if (pendingResult != null) {
            result.error(EngineErrors.E_UNKNOWN, "已有文件选择任务", null)
            return
        }
        pendingResult = result
        pendingRequest = REQ_OPEN
        pendingMultiple = multiple
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "audio/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("audio/*", "application/ogg", "video/mp4"))
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        activity.startActivityForResult(intent, REQ_OPEN)
    }

    private fun startCreate(result: MethodChannel.Result, fileName: String, mime: String) {
        if (!reserve(result, REQ_CREATE)) return
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
            putExtra(Intent.EXTRA_TITLE, fileName)
            addFlags(
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        activity.startActivityForResult(intent, REQ_CREATE)
    }

    private fun startSaveFile(result: MethodChannel.Result, path: String, fileName: String, mime: String) {
        val file = File(path)
        if (path.isEmpty() || !file.exists()) {
            result.success(null)
            return
        }
        if (!reserve(result, REQ_SAVE_FILE)) return
        pendingSaveFile = file
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
            putExtra(Intent.EXTRA_TITLE, fileName)
            addFlags(
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        activity.startActivityForResult(intent, REQ_SAVE_FILE)
    }

    private fun reserve(result: MethodChannel.Result, request: Int): Boolean {
        if (pendingResult != null) {
            result.error(EngineErrors.E_UNKNOWN, "已有文件选择任务", null)
            return false
        }
        pendingResult = result
        pendingRequest = request
        return true
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != pendingRequest) return
        val result = pendingResult ?: return
        pendingResult = null
        val multiple = pendingMultiple
        pendingMultiple = false
        if (resultCode != Activity.RESULT_OK || data == null) {
            pendingSaveFile = null
            result.success(null)
            return
        }
        val clip = data.clipData
        // 小米「安全访问」多选时只给 clipData，data 可能为 null（真机 16:25 复现）。
        val uri: Uri = data.data
            ?: (if (clip != null && clip.itemCount > 0) clip.getItemAt(0).uri else null)
            ?: run {
                pendingSaveFile = null
                result.success(null)
                return
            }
        val source = pendingSaveFile
        pendingSaveFile = null
        if (source == null && requestCode == REQ_OPEN && multiple) {
            // 多选：clipData 优先，兼容只返回 data 的选择器；统一返回 List<Map>。
            val uris = mutableListOf<Uri>()
            if (clip != null) {
                for (i in 0 until clip.itemCount) {
                    val item = clip.getItemAt(i).uri
                    if (item != null && item !in uris) uris.add(item)
                }
            }
            if (uris.isEmpty()) uris.add(uri)
            val flags = data.flags
            uris.take(MIX_MAX_TRACKS).forEach { item -> persist(item, flags) }
            result.success(uris.take(MIX_MAX_TRACKS).map { item ->
                mapOf(
                    "uri" to item.toString(),
                    "displayName" to displayName(item),
                    "sizeBytes" to size(item),
                )
            })
            return
        }
        persist(uri, data.flags)
        if (source == null) {
            result.success(
                mapOf(
                    "uri" to uri.toString(),
                    "displayName" to displayName(uri),
                    "sizeBytes" to size(uri),
                )
            )
            return
        }
        // 文件复制放后台线程，完成后回主线程答复，避免大录音阻塞 UI。
        Thread {
            val ok = writeFileToUri(source, uri)
            activity.runOnUiThread {
                result.success(
                    if (ok) {
                        mapOf(
                            "uri" to uri.toString(),
                            "displayName" to displayName(uri),
                            "sizeBytes" to size(uri),
                        )
                    } else {
                        null
                    }
                )
            }
        }.start()
    }

    fun persist(uri: Uri, flags: Int? = null): Boolean {
        if (AudioPaths.isLocal(uri)) return false
        return try {
            val takeFlags = (flags ?: (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)) and
                (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            activity.contentResolver.takePersistableUriPermission(uri, takeFlags)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun displayName(uri: Uri): String {
        if (AudioPaths.isLocal(uri)) return AudioPaths.fileOf(uri).name
        return try {
            activity.contentResolver.query(uri, null, null, null, null)?.use { cursor: Cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0 && cursor.moveToFirst() && !cursor.isNull(index)) {
                    return cursor.getString(index)
                }
            }
            uri.lastPathSegment ?: "未命名音频"
        } catch (_: Exception) {
            uri.lastPathSegment ?: "未命名音频"
        }
    }

    fun size(uri: Uri): Long {
        if (AudioPaths.isLocal(uri)) return AudioPaths.fileOf(uri).length()
        return try {
            activity.contentResolver.query(uri, null, null, null, null)?.use { cursor: Cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (index >= 0 && cursor.moveToFirst() && !cursor.isNull(index)) return cursor.getLong(index)
            }
            0L
        } catch (_: Exception) {
            0L
        }
    }

    /**
     * 是否"值得尝试"覆盖：部分厂商 provider（如 com.android.fileexplorer.documents）
     * 返回 COLUMN_FLAGS=0，不声明 FLAG_SUPPORTS_WRITE，但实际允许写入。
     * 因此只在 provider 明确标记为虚拟/目录等不可写类型时否决，其余交给
     * writeBackInternal 的「备份 → 写 → 失败回滚」事务兜底，避免误降级。
     */
    fun isWritable(uri: Uri): Boolean {
        // 私有目录录音文件始终可写（覆盖链路同样走备份 + 回滚事务）。
        if (AudioPaths.isLocal(uri)) return true
        return try {
            activity.contentResolver.query(
                uri,
                arrayOf(DocumentsContract.Document.COLUMN_FLAGS),
                null,
                null,
                null,
            )?.use { cursor: Cursor ->
                val index = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_FLAGS)
                if (index >= 0 && cursor.moveToFirst() && !cursor.isNull(index)) {
                    val flags = cursor.getInt(index)
                    val supportsWrite = (flags and DocumentsContract.Document.FLAG_SUPPORTS_WRITE) != 0
                    val isCreatableDir = (flags and DocumentsContract.Document.FLAG_DIR_SUPPORTS_CREATE) != 0
                    // 明确是"仅支持创建子项"的目录时才否决；flags=0 的普通文件不否决。
                    if (isCreatableDir && !supportsWrite) return false
                }
            }
            true
        } catch (_: Exception) {
            // 查询异常不阻塞尝试，写回失败仍会回滚并降级。
            true
        }
    }

    fun copyUriToFile(uri: Uri, dest: File): Boolean {
        return try {
            if (AudioPaths.isLocal(uri)) {
                val source = AudioPaths.fileOf(uri)
                if (!source.exists()) return false
                source.copyTo(dest, overwrite = true)
            } else {
                activity.contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(dest).use { output -> input.copyTo(output, 64 * 1024) }
                } ?: return false
            }
            dest.length() > 0
        } catch (_: Exception) {
            false
        }
    }

    /** 事务性写回：先写临时文件 → 校验 → 再以 wt 截断写目标，失败由调用方回滚。 */
    fun writeFileToUri(file: File, uri: Uri): Boolean {
        return try {
            if (AudioPaths.isLocal(uri)) {
                val target = AudioPaths.fileOf(uri)
                if (file.absolutePath == target.absolutePath) return true
                file.copyTo(target, overwrite = true)
            } else {
                activity.contentResolver.openOutputStream(uri, "wt")?.use { output ->
                    FileInputStream(file).use { input -> input.copyTo(output, 64 * 1024) }
                } ?: return false
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    fun tempFile(extension: String): File =
        File(activity.cacheDir, "toneisle_${System.nanoTime()}.$extension")

    fun freeBytes(): Long = try {
        StatFs(activity.filesDir.absolutePath).availableBytes
    } catch (_: Exception) {
        0L
    }

    /** 备份记录：projectId → (源 URI, 备份文件路径)，供一键恢复使用。 */
    fun saveBackupRecord(projectId: String, uri: Uri, backup: File) {
        activity.getSharedPreferences("toneisle_backups", Context.MODE_PRIVATE)
            .edit()
            .putString("${projectId}_uri", uri.toString())
            .putString("${projectId}_path", backup.absolutePath)
            .apply()
    }

    fun createBackup(uri: Uri, projectId: String, extension: String): File? {
        val dir = File(activity.filesDir, "backups")
        if (!dir.exists() && !dir.mkdirs()) return null
        val backup = File(dir, "backup_${projectId}_${System.currentTimeMillis()}.$extension")
        if (!copyUriToFile(uri, backup)) return null
        saveBackupRecord(projectId, uri, backup)
        return backup
    }

    fun restoreBackup(projectId: String): Boolean {
        val prefs = activity.getSharedPreferences("toneisle_backups", Context.MODE_PRIVATE)
        val uriString = prefs.getString("${projectId}_uri", null) ?: return false
        val path = prefs.getString("${projectId}_path", null) ?: return false
        val backup = File(path)
        if (!backup.exists()) return false
        return writeFileToUri(backup, Uri.parse(uriString))
    }

    /** 覆盖备份清单：以 SharedPreferences 记录为准，避免解析文件名歧义。 */
    fun listBackups(): List<Map<String, Any?>> {
        val prefs = activity.getSharedPreferences("toneisle_backups", Context.MODE_PRIVATE)
        return prefs.all
            .filterKeys { it.endsWith("_path") }
            .mapNotNull { (key, value) ->
                val projectId = key.removeSuffix("_path")
                val path = value as? String ?: return@mapNotNull null
                val file = File(path)
                if (!file.exists()) return@mapNotNull null
                mapOf<String, Any?>(
                    "projectId" to projectId,
                    "uri" to prefs.getString("${projectId}_uri", null),
                    "path" to path,
                    "name" to file.name,
                    "sizeBytes" to file.length(),
                    "createdAtMs" to file.lastModified(),
                )
            }
            .sortedByDescending { (it["createdAtMs"] as? Long) ?: 0L }
    }

    fun deleteBackup(path: String): Boolean {
        return try {
            val file = File(path)
            val deleted = !file.exists() || file.delete()
            val prefs = activity.getSharedPreferences("toneisle_backups", Context.MODE_PRIVATE)
            val key = prefs.all.entries.firstOrNull { it.value == path }?.key
            if (key != null) {
                prefs.edit().remove(key).remove(key.removeSuffix("_path") + "_uri").apply()
            }
            deleted
        } catch (_: Exception) {
            false
        }
    }

    fun share(uri: Uri, mime: String): Boolean {
        return try {
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = mime
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivity(Intent.createChooser(intent, "分享音频"))
            true
        } catch (_: Exception) {
            false
        }
    }

    companion object {
        const val REQ_OPEN = 4101
        const val REQ_CREATE = 4102
        const val REQ_SAVE_FILE = 4103
        const val MIX_MAX_TRACKS = 8
    }
}
