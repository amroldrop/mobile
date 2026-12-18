package com.droplink.droplink

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.util.Base64
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class ShareAndClipboardHandler(
    private val activity: Activity,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.droplink.droplink/ecosystem"
        private const val DEFAULT_MAX_IMAGE_BYTES = 10 * 1024 * 1024
    }

    private var initialSharePayload: Map<String, Any?>? = null

    fun handleIntent(intent: Intent?, emitLive: Boolean) {
        if (intent == null) return
        val payload = parseShareIntent(intent) ?: return
        if (emitLive) {
            channel.invokeMethod("onShareReceived", payload)
        } else {
            initialSharePayload = payload
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getInitialShare" -> {
                val payload = initialSharePayload
                initialSharePayload = null
                result.success(payload)
            }
            "getAppInfo" -> {
                try {
                    val pm = activity.packageManager
                    val pInfo = pm.getPackageInfo(activity.packageName, 0)
                    result.success(
                        mapOf(
                            "version" to (pInfo.versionName ?: "0.4.1"),
                            "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
                        )
                    )
                } catch (_: Exception) {
                    result.success(
                        mapOf(
                            "version" to "0.4.1",
                            "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
                        )
                    )
                }
            }
            "openUrl" -> {
                val url = call.argument<String>("url")?.trim()
                if (url.isNullOrEmpty() || !(url.startsWith("https://") || url.startsWith("http://"))) {
                    result.error("INVALID_URL", "Invalid URL", null)
                    return
                }
                try {
                    val viewIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                    activity.startActivity(viewIntent)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("OPEN_URL_ERROR", e.message, null)
                }
            }
            "readClipboardImage" -> {
                val maxBytes = call.argument<Int>("maxBytes") ?: DEFAULT_MAX_IMAGE_BYTES
                try {
                    result.success(readClipboardImage(maxBytes))
                } catch (e: Exception) {
                    result.error("CLIPBOARD_IMAGE_READ_ERROR", e.message, null)
                }
            }
            "writeClipboardImage" -> {
                val b64 = call.argument<String>("imageBase64")
                val mimeType = call.argument<String>("mimeType") ?: "image/png"
                val maxBytes = call.argument<Int>("maxBytes") ?: DEFAULT_MAX_IMAGE_BYTES
                if (b64.isNullOrBlank()) {
                    result.error("INVALID_ARG", "Missing imageBase64", null)
                    return
                }
                try {
                    writeClipboardImage(b64, mimeType, maxBytes)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("CLIPBOARD_IMAGE_WRITE_ERROR", e.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun parseShareIntent(intent: Intent): Map<String, Any?>? {
        val action = intent.action ?: return null
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) {
            return null
        }

        val uris = mutableListOf<Uri>()
        if (action == Intent.ACTION_SEND) {
            val streamUri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            if (streamUri != null) {
                uris.add(streamUri)
            }
        } else if (action == Intent.ACTION_SEND_MULTIPLE) {
            val list: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
            }
            if (list != null) {
                uris.addAll(list)
            }
        }

        if (uris.isNotEmpty()) {
            val resolved = uris.map { uri -> resolveUriMetadata(uri) }
            return mapOf(
                "type" to "files",
                "files" to resolved,
            )
        }

        val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
        if (!sharedText.isNullOrEmpty()) {
            val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)?.trim()
            return mapOf(
                "type" to "text",
                "text" to sharedText,
                "subject" to subject,
            )
        }
        return null
    }

    private fun resolveUriMetadata(uri: Uri): Map<String, Any?> {
        var displayName = uri.lastPathSegment ?: "shared_file"
        var fileSize = 0L
        val mimeType = activity.contentResolver.getType(uri)
        try {
            activity.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (nameIdx >= 0) {
                        cursor.getString(nameIdx)?.let { if (it.isNotBlank()) displayName = it }
                    }
                    if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        fileSize = cursor.getLong(sizeIdx)
                    }
                }
            }
        } catch (_: Exception) {
            // Keep defaults
        }
        return mapOf(
            "uri" to uri.toString(),
            "fileName" to displayName,
            "fileSize" to fileSize,
            "mimeType" to mimeType,
        )
    }

    private fun readClipboardImage(maxBytes: Int): Map<String, Any?>? {
        val cm = activity.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            ?: return null
        val clip = cm.primaryClip ?: return null
        if (clip.itemCount == 0) return null
        val uri = clip.getItemAt(0).uri ?: return null
        val mime = activity.contentResolver.getType(uri) ?: "image/png"
        if (!mime.startsWith("image/")) return null

        val bytes = activity.contentResolver.openInputStream(uri)?.use { input ->
            val buf = input.readBytes()
            if (buf.size > maxBytes) {
                throw IllegalArgumentException("Clipboard image exceeds maximum $maxBytes bytes")
            }
            buf
        } ?: return null

        return mapOf(
            "imageBase64" to Base64.encodeToString(bytes, Base64.NO_WRAP),
            "mimeType" to mime,
            "byteSize" to bytes.size,
        )
    }

    private fun writeClipboardImage(b64: String, mimeType: String, maxBytes: Int) {
        val bytes = Base64.decode(b64, Base64.DEFAULT)
        if (bytes.size > maxBytes) {
            throw IllegalArgumentException("Clipboard image exceeds maximum $maxBytes bytes")
        }
        val dir = File(activity.cacheDir, "clipboard")
        if (!dir.exists()) dir.mkdirs()
        val ext = if (mimeType.contains("jpeg") || mimeType.contains("jpg")) "jpg" else "png"
        val outFile = File(dir, "amroldrop_clip.$ext")
        outFile.writeBytes(bytes)

        val uri = FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.fileprovider",
            outFile,
        )
        val cm = activity.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            ?: return
        val clip = ClipData.newUri(activity.contentResolver, "AmrolDrop Image", uri)
        cm.setPrimaryClip(clip)
    }
}
