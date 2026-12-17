package com.droplink.droplink

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.system.Os
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class SafStorageHandler(
    private val activity: Activity,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.droplink.droplink/saf"
        private const val REQUEST_CODE_PICK_TREE = 41001
        private const val BUFFER_SIZE = 256 * 1024
    }

    private data class WriteSession(
        val documentUri: Uri,
        val outputStream: OutputStream,
    )

    private data class ReadSession(
        val uri: Uri,
        val inputStream: InputStream,
        val readBuffer: ByteArray = ByteArray(BUFFER_SIZE),
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor: ExecutorService = Executors.newFixedThreadPool(2)
    private val writeSessions = ConcurrentHashMap<String, WriteSession>()
    private val readSessions = ConcurrentHashMap<String, ReadSession>()

    private var pendingPickTreeResult: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickTree" -> handlePickTree(result)
            "hasTreePermission" -> {
                val treeUri = call.argument<String>("treeUri")
                if (treeUri.isNullOrBlank()) {
                    result.success(false)
                    return
                }
                ioExecutor.execute {
                    val hasPerm = checkTreePermission(treeUri)
                    mainHandler.post { result.success(hasPerm) }
                }
            }
            "releaseTreePermission" -> {
                val treeUri = call.argument<String>("treeUri")
                if (!treeUri.isNullOrBlank()) {
                    try {
                        val uri = Uri.parse(treeUri)
                        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                            Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        activity.contentResolver.releasePersistableUriPermission(uri, flags)
                    } catch (_: Exception) {
                        // Ignore if permission was already released or invalid
                    }
                }
                result.success(null)
            }
            "getAvailableSpaceBytes" -> {
                val treeUri = call.argument<String>("treeUri")
                ioExecutor.execute {
                    val bytes = queryAvailableSpaceBytes(treeUri)
                    mainHandler.post { result.success(bytes) }
                }
            }
            "openOutputFile" -> {
                val treeUriStr = call.argument<String>("treeUri")
                val fileName = call.argument<String>("fileName")
                val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                if (treeUriStr.isNullOrBlank() || fileName.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "treeUri and fileName are required", null)
                    return
                }
                ioExecutor.execute {
                    try {
                        val opened = createAndOpenOutputFile(treeUriStr, fileName, mimeType)
                        mainHandler.post { result.success(opened) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("SAF_OPEN_WRITE_ERROR", e.message ?: "Failed to open SAF file", null)
                        }
                    }
                }
            }
            "writeChunk" -> {
                val handleId = call.argument<String>("handleId")
                val bytes = call.argument<ByteArray>("bytes")
                if (handleId.isNullOrBlank() || bytes == null) {
                    result.error("INVALID_ARGS", "handleId and bytes are required", null)
                    return
                }
                val session = writeSessions[handleId]
                if (session == null) {
                    result.error("INVALID_HANDLE", "Write session not found", null)
                    return
                }
                ioExecutor.execute {
                    try {
                        session.outputStream.write(bytes)
                        mainHandler.post { result.success(null) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("SAF_WRITE_ERROR", e.message ?: "Failed writing chunk", null)
                        }
                    }
                }
            }
            "closeOutputFile" -> {
                val handleId = call.argument<String>("handleId")
                if (handleId.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "handleId is required", null)
                    return
                }
                val session = writeSessions.remove(handleId)
                if (session == null) {
                    result.success(null)
                    return
                }
                ioExecutor.execute {
                    try {
                        session.outputStream.flush()
                        session.outputStream.close()
                        mainHandler.post { result.success(session.documentUri.toString()) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("SAF_CLOSE_ERROR", e.message ?: "Failed closing SAF file", null)
                        }
                    }
                }
            }
            "abortOutputFile" -> {
                val handleId = call.argument<String>("handleId")
                if (handleId.isNullOrBlank()) {
                    result.success(null)
                    return
                }
                val session = writeSessions.remove(handleId)
                if (session == null) {
                    result.success(null)
                    return
                }
                ioExecutor.execute {
                    try {
                        session.outputStream.close()
                    } catch (_: Exception) {
                    }
                    try {
                        DocumentsContract.deleteDocument(activity.contentResolver, session.documentUri)
                    } catch (_: Exception) {
                    }
                    mainHandler.post { result.success(null) }
                }
            }
            "listTreeFiles" -> {
                val treeUri = call.argument<String>("treeUri")
                if (treeUri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "treeUri is required", null)
                    return
                }
                ioExecutor.execute {
                    try {
                        val files = listTreeFilesRecursive(Uri.parse(treeUri))
                        mainHandler.post { result.success(files) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("SAF_LIST_ERROR", e.message ?: "Failed listing tree files", null)
                        }
                    }
                }
            }
            "getDocumentInfo" -> {
                val uriStr = call.argument<String>("uri")
                if (uriStr.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "uri is required", null)
                    return
                }
                ioExecutor.execute {
                    try {
                        val info = queryDocumentInfo(Uri.parse(uriStr))
                        mainHandler.post { result.success(info) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("SAF_INFO_ERROR", e.message ?: "Failed reading document info", null)
                        }
                    }
                }
            }
            "openInputUri" -> {
                val uriStr = call.argument<String>("uri")
                if (uriStr.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "uri is required", null)
                    return
                }
                ioExecutor.execute {
                    try {
                        val uri = Uri.parse(uriStr)
                        val rawStream = activity.contentResolver.openInputStream(uri)
                            ?: throw IllegalStateException("ContentResolver returned null InputStream")
                        val handleId = UUID.randomUUID().toString()
                        readSessions[handleId] = ReadSession(
                            uri = uri,
                            inputStream = BufferedInputStream(rawStream, BUFFER_SIZE),
                        )
                        val info = queryDocumentInfo(uri).toMutableMap()
                        info["handleId"] = handleId
                        mainHandler.post { result.success(info) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("SAF_OPEN_READ_ERROR", e.message ?: "Failed opening input URI", null)
                        }
                    }
                }
            }
            "readChunk" -> {
                val handleId = call.argument<String>("handleId")
                val maxBytes = (call.argument<Int>("maxBytes") ?: BUFFER_SIZE).coerceIn(1024, 1024 * 1024)
                if (handleId.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "handleId is required", null)
                    return
                }
                val session = readSessions[handleId]
                if (session == null) {
                    result.error("INVALID_HANDLE", "Read session not found", null)
                    return
                }
                ioExecutor.execute {
                    try {
                        val buf = if (maxBytes <= session.readBuffer.size) {
                            session.readBuffer
                        } else {
                            ByteArray(maxBytes)
                        }
                        val read = session.inputStream.read(buf, 0, maxBytes)
                        val payload: ByteArray? = if (read <= 0) null else buf.copyOf(read)
                        mainHandler.post { result.success(payload) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("SAF_READ_ERROR", e.message ?: "Failed reading chunk", null)
                        }
                    }
                }
            }
            "closeInputUri" -> {
                val handleId = call.argument<String>("handleId")
                if (!handleId.isNullOrBlank()) {
                    val session = readSessions.remove(handleId)
                    if (session != null) {
                        ioExecutor.execute {
                            try {
                                session.inputStream.close()
                            } catch (_: Exception) {
                            }
                            mainHandler.post { result.success(null) }
                        }
                        return
                    }
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE_PICK_TREE) {
            return false
        }
        val pending = pendingPickTreeResult ?: return true
        pendingPickTreeResult = null

        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            pending.success(null)
            return true
        }

        val treeUri = data.data!!
        val takeFlags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
            Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        try {
            activity.contentResolver.takePersistableUriPermission(treeUri, takeFlags)
        } catch (e: SecurityException) {
            pending.error("SAF_PERMISSION_ERROR", e.message ?: "Failed to persist folder permission", null)
            return true
        }

        ioExecutor.execute {
            val displayName = resolveTreeDisplayName(treeUri)
            mainHandler.post {
                pending.success(
                    mapOf(
                        "treeUri" to treeUri.toString(),
                        "displayName" to displayName,
                    )
                )
            }
        }
        return true
    }

    fun dispose() {
        for (session in writeSessions.values) {
            try {
                session.outputStream.close()
            } catch (_: Exception) {
            }
        }
        writeSessions.clear()
        for (session in readSessions.values) {
            try {
                session.inputStream.close()
            } catch (_: Exception) {
            }
        }
        readSessions.clear()
        ioExecutor.shutdownNow()
    }

    private fun handlePickTree(result: MethodChannel.Result) {
        if (pendingPickTreeResult != null) {
            result.error("PICKER_ACTIVE", "A folder picker is already open", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
            )
        }
        pendingPickTreeResult = result
        @Suppress("DEPRECATION")
        activity.startActivityForResult(intent, REQUEST_CODE_PICK_TREE)
    }

    private fun checkTreePermission(treeUriStr: String): Boolean {
        val targetUri = try {
            Uri.parse(treeUriStr)
        } catch (_: Exception) {
            return false
        }
        val hasPersisted = activity.contentResolver.persistedUriPermissions.any { perm ->
            perm.uri == targetUri && perm.isReadPermission && perm.isWritePermission
        }
        if (!hasPersisted) return false

        return try {
            val docId = DocumentsContract.getTreeDocumentId(targetUri)
            val docUri = DocumentsContract.buildDocumentUriUsingTree(targetUri, docId)
            activity.contentResolver.query(
                docUri,
                arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID),
                null,
                null,
                null
            )?.use { cursor ->
                cursor.moveToFirst()
            } ?: false
        } catch (_: Exception) {
            false
        }
    }

    private fun resolveTreeDisplayName(treeUri: Uri): String {
        try {
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
            activity.contentResolver.query(
                docUri,
                arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null,
                null,
                null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val name = cursor.getString(0)
                    if (!name.isNullOrBlank()) return name
                }
            }
        } catch (_: Exception) {
        }
        return treeUri.lastPathSegment?.substringAfterLast(':')?.ifBlank { "Selected Folder" }
            ?: "Selected Folder"
    }

    private fun queryAvailableSpaceBytes(treeUriStr: String?): Long? {
        if (!treeUriStr.isNullOrBlank()) {
            try {
                val treeUri = Uri.parse(treeUriStr)
                val docId = DocumentsContract.getTreeDocumentId(treeUri)
                val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                activity.contentResolver.openFileDescriptor(docUri, "r")?.use { pfd ->
                    val stat = Os.fstatvfs(pfd.fileDescriptor)
                    return stat.f_bavail * stat.f_bsize
                }
            } catch (_: Exception) {
                // Fall back to external storage StatFs below
            }
        }
        return try {
            val stat = StatFs(Environment.getExternalStorageDirectory().path)
            stat.availableBytes
        } catch (_: Exception) {
            null
        }
    }

    private fun createAndOpenOutputFile(
        treeUriStr: String,
        rawFileName: String,
        mimeType: String,
    ): Map<String, Any> {
        val resolver: ContentResolver = activity.contentResolver
        val treeUri = Uri.parse(treeUriStr)
        val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocId)

        val sanitized = sanitizeFileName(rawFileName)
        val existingNames = listChildDisplayNames(resolver, treeUri, treeDocId)
        val uniqueName = resolveUniqueName(sanitized, existingNames)

        val createdUri = DocumentsContract.createDocument(
            resolver,
            parentDocUri,
            mimeType.ifBlank { "application/octet-stream" },
            uniqueName
        ) ?: throw IllegalStateException("Could not create document '$uniqueName' in selected folder")

        val rawStream = try {
            resolver.openOutputStream(createdUri, "w")
                ?: throw IllegalStateException("Could not open output stream for '$uniqueName'")
        } catch (e: Exception) {
            try {
                DocumentsContract.deleteDocument(resolver, createdUri)
            } catch (_: Exception) {
            }
            throw e
        }

        val handleId = UUID.randomUUID().toString()
        writeSessions[handleId] = WriteSession(
            documentUri = createdUri,
            outputStream = BufferedOutputStream(rawStream, BUFFER_SIZE),
        )

        return mapOf(
            "handleId" to handleId,
            "documentUri" to createdUri.toString(),
            "fileName" to uniqueName,
        )
    }

    private fun listChildDisplayNames(
        resolver: ContentResolver,
        treeUri: Uri,
        treeDocId: String,
    ): Set<String> {
        val names = HashSet<String>()
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocId)
        resolver.query(
            childrenUri,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null,
            null,
            null
        )?.use { cursor ->
            val idx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            if (idx >= 0) {
                while (cursor.moveToNext()) {
                    val name = cursor.getString(idx)
                    if (!name.isNullOrBlank()) {
                        names.add(name.lowercase())
                    }
                }
            }
        }
        return names
    }

    private fun resolveUniqueName(fileName: String, existingLower: Set<String>): String {
        if (!existingLower.contains(fileName.lowercase())) {
            return fileName
        }
        val dotIndex = fileName.lastIndexOf('.')
        val stem: String
        val ext: String
        if (dotIndex > 0) {
            stem = fileName.substring(0, dotIndex)
            ext = fileName.substring(dotIndex)
        } else {
            stem = fileName
            ext = ""
        }
        var counter = 1
        while (counter < 10_000) {
            val candidate = "$stem ($counter)$ext"
            if (!existingLower.contains(candidate.lowercase())) {
                return candidate
            }
            counter++
        }
        return "${stem}_${System.currentTimeMillis()}$ext"
    }

    private fun sanitizeFileName(raw: String): String {
        val stripped = raw
            .replace('\\', '/')
            .substringAfterLast('/')
            .replace(Regex("[\\x00-\\x1F<>:\"|?*]"), "_")
            .trim()
        if (stripped.isEmpty() || stripped == "." || stripped == "..") {
            return "droplink_file_${System.currentTimeMillis()}"
        }
        return stripped
    }

    private fun queryDocumentInfo(uri: Uri): Map<String, Any?> {
        var displayName: String? = null
        var sizeBytes: Long? = null
        activity.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                    displayName = cursor.getString(nameIdx)
                }
                val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                    sizeBytes = cursor.getLong(sizeIdx)
                }
            }
        }
        val mimeType = activity.contentResolver.getType(uri)
        return mapOf(
            "uri" to uri.toString(),
            "fileName" to (displayName ?: uri.lastPathSegment ?: "file"),
            "sizeBytes" to sizeBytes,
            "mimeType" to mimeType,
        )
    }

    private fun listTreeFilesRecursive(treeUri: Uri): List<Map<String, Any?>> {
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val out = mutableListOf<Map<String, Any?>>()
        val stack = ArrayDeque<Pair<String, String>>()
        stack.addLast(rootDocId to "")

        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        )

        while (stack.isNotEmpty() && out.size < 10_000) {
            val (docId, prefix) = stack.removeLast()
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
            activity.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)

                while (cursor.moveToNext() && out.size < 10_000) {
                    if (idIdx < 0 || nameIdx < 0) continue
                    val childId = cursor.getString(idIdx) ?: continue
                    val name = cursor.getString(nameIdx) ?: continue
                    val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else null
                    val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx) else 0L
                    val modified = if (modIdx >= 0 && !cursor.isNull(modIdx)) cursor.getLong(modIdx) / 1000L else 0L
                    val relPath = if (prefix.isEmpty()) name else "$prefix/$name"

                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        stack.addLast(childId to relPath)
                    } else {
                        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, childId)
                        out.add(
                            mapOf(
                                "uri" to docUri.toString(),
                                "fileName" to name,
                                "relativePath" to relPath,
                                "sizeBytes" to size,
                                "mimeType" to mime,
                                "modifiedAt" to modified,
                            )
                        )
                    }
                }
            }
        }
        return out
    }
}
