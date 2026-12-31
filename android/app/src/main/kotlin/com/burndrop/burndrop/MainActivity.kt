package com.burndrop.burndrop

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Main Android activity extending [AudioServiceActivity] and exposing a native
 * Storage Access Framework (`ACTION_OPEN_DOCUMENT_TREE`) folder importer so
 * album folders in `Music/`, `Download/`, etc. import reliably under Android
 * 13–17 Scoped Storage without needing `MANAGE_EXTERNAL_STORAGE`.
 */
class MainActivity : AudioServiceActivity() {

    companion object {
        private const val CHANNEL = "com.burndrop.burndrop/media_import"
        private const val REQ_PICK_FOLDER = 9101
        private const val REQ_MEDIA_AUDIO = 9102
        private const val MAX_TRAVERSAL_DEPTH = 12
        private const val MAX_COVER_BYTES = 5L * 1024L * 1024L

        private val ALLOWED_AUDIO_EXTENSIONS = setOf(
            "mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "ogg", "oga", "opus",
        )

        private val MIME_TO_EXTENSION = mapOf(
            "audio/mpeg" to "mp3",
            "audio/mp3" to "mp3",
            "audio/mp4" to "m4a",
            "audio/x-m4a" to "m4a",
            "audio/m4a" to "m4a",
            "audio/aac" to "aac",
            "audio/flac" to "flac",
            "audio/x-flac" to "flac",
            "audio/wav" to "wav",
            "audio/x-wav" to "wav",
            "audio/wave" to "wav",
            "audio/aiff" to "aiff",
            "audio/x-aiff" to "aiff",
            "audio/ogg" to "ogg",
            "audio/opus" to "opus",
        )

        private val COVER_STEMS = setOf("cover", "folder", "front", "artwork", "albumart")
        private val COVER_EXTENSIONS = setOf("jpg", "jpeg", "png", "webp")
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()

    private var pendingFolderResult: MethodChannel.Result? = null
    private var pendingStagingDir: String? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickDirectorySaf" -> {
                        val stagingDir = call.argument<String>("stagingDir")
                        if (stagingDir.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "stagingDir is required", null)
                            return@setMethodCallHandler
                        }
                        if (pendingFolderResult != null) {
                            result.error("BUSY", "Another folder picker is already open", null)
                            return@setMethodCallHandler
                        }
                        pendingFolderResult = result
                        pendingStagingDir = stagingDir
                        try {
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                                addFlags(
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                        Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
                                )
                            }
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, REQ_PICK_FOLDER)
                        } catch (e: Exception) {
                            pendingFolderResult = null
                            pendingStagingDir = null
                            result.error("LAUNCH_FAILED", e.message, null)
                        }
                    }

                    "requestMediaAudioPermission" -> {
                        val permission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            Manifest.permission.READ_MEDIA_AUDIO
                        } else {
                            Manifest.permission.READ_EXTERNAL_STORAGE
                        }
                        val granted = ContextCompat.checkSelfPermission(this, permission) ==
                            PackageManager.PERMISSION_GRANTED
                        if (granted) {
                            result.success(true)
                            return@setMethodCallHandler
                        }
                        if (pendingPermissionResult != null) {
                            result.error("BUSY", "Permission request already in progress", null)
                            return@setMethodCallHandler
                        }
                        pendingPermissionResult = result
                        ActivityCompat.requestPermissions(this, arrayOf(permission), REQ_MEDIA_AUDIO)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQ_PICK_FOLDER) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }

        val callback = pendingFolderResult
        val stagingDirPath = pendingStagingDir
        pendingFolderResult = null
        pendingStagingDir = null

        if (callback == null) return
        val treeUri = data?.data
        if (resultCode != Activity.RESULT_OK || treeUri == null || stagingDirPath == null) {
            callback.success(mapOf("cancelled" to true))
            return
        }

        ioExecutor.execute {
            try {
                val payload = copySafTreeToStaging(treeUri, File(stagingDirPath))
                mainHandler.post { callback.success(payload) }
            } catch (e: Exception) {
                mainHandler.post {
                    callback.error("SAF_READ_FAILED", e.message ?: "Failed to read folder", null)
                }
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == REQ_MEDIA_AUDIO) {
            val callback = pendingPermissionResult
            pendingPermissionResult = null
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            callback?.success(granted)
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun copySafTreeToStaging(treeUri: Uri, stagingRoot: File): Map<String, Any> {
        val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val rawFolderName = queryRootDisplayName(treeUri, rootDocId)
            ?: rootDocId.substringAfter(':', rootDocId).substringAfterLast('/')
        val folderName = rawFolderName.trim().ifEmpty { "Imported Album" }
        val safeRootName = sanitizeSegment(folderName, "Imported Album")

        val stagedRoot = File(stagingRoot, safeRootName)
        if (!stagedRoot.exists()) {
            stagedRoot.mkdirs()
        }

        val audioPaths = mutableListOf<String>()
        val visited = mutableSetOf<String>()
        var skippedUnsupported = 0

        fun traverse(parentDocId: String, targetDir: File, depth: Int) {
            if (depth > MAX_TRAVERSAL_DEPTH) return
            if (!visited.add(parentDocId)) return

            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
            val projection = arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
                DocumentsContract.Document.COLUMN_SIZE,
            )

            contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                val idCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                val nameCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                val mimeCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                val sizeCol = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)

                while (cursor.moveToNext()) {
                    val docId = if (idCol >= 0) cursor.getString(idCol) else null
                    val rawName = if (nameCol >= 0) cursor.getString(nameCol) else null
                    val mime = if (mimeCol >= 0) cursor.getString(mimeCol)?.lowercase() ?: "" else ""
                    val declaredSize = if (sizeCol >= 0 && !cursor.isNull(sizeCol)) {
                        cursor.getLong(sizeCol)
                    } else {
                        -1L
                    }

                    if (docId.isNullOrBlank() || rawName.isNullOrBlank()) continue
                    if (rawName.startsWith(".") || rawName == "__MACOSX") continue

                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        val childDir = File(targetDir, sanitizeSegment(rawName, "disc"))
                        if (!childDir.exists()) childDir.mkdirs()
                        traverse(docId, childDir, depth + 1)
                        continue
                    }

                    val ext = rawName.substringAfterLast('.', "").lowercase()
                    val isAudioByExt = ext in ALLOWED_AUDIO_EXTENSIONS
                    val mappedExt = if (ext.isEmpty()) MIME_TO_EXTENSION[mime] else null
                    val isAudio = isAudioByExt || mappedExt != null
                    val isCover = isCoverFilename(rawName)

                    if (!isAudio && !isCover) {
                        skippedUnsupported++
                        continue
                    }
                    if (isCover && declaredSize > MAX_COVER_BYTES) {
                        skippedUnsupported++
                        continue
                    }

                    val targetNameBase = if (mappedExt != null) "$rawName.$mappedExt" else rawName
                    val safeFileName = sanitizeSegment(targetNameBase, if (isAudio) "track.mp3" else "cover.jpg")
                    val destFile = uniqueDestinationFile(targetDir, safeFileName)
                    val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)

                    val copiedBytes = copyUriToFile(docUri, destFile, if (isCover) MAX_COVER_BYTES else -1L)
                    if (copiedBytes < 0L) {
                        destFile.delete()
                        skippedUnsupported++
                        continue
                    }
                    if (isAudio) {
                        audioPaths.add(destFile.absolutePath)
                    }
                }
            }
        }

        traverse(rootDocId, stagedRoot, 0)

        return mapOf(
            "cancelled" to false,
            "folderName" to folderName,
            "stagedRootPath" to stagedRoot.absolutePath,
            "audioPaths" to audioPaths,
            "skippedUnsupported" to skippedUnsupported,
        )
    }

    private fun queryRootDisplayName(treeUri: Uri, rootDocId: String): String? {
        return try {
            val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, rootDocId)
            contentResolver.query(
                docUri,
                arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun copyUriToFile(uri: Uri, destFile: File, maxBytes: Long): Long {
        return try {
            contentResolver.openInputStream(uri)?.use { input ->
                var total = 0L
                val buffer = ByteArray(64 * 1024)
                FileOutputStream(destFile).use { output ->
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        total += read
                        if (maxBytes > 0 && total > maxBytes) {
                            return -1L
                        }
                        output.write(buffer, 0, read)
                    }
                    output.fd.sync()
                }
                total
            } ?: -1L
        } catch (_: Exception) {
            -1L
        }
    }

    private fun isCoverFilename(filename: String): Boolean {
        val lower = filename.lowercase()
        val ext = lower.substringAfterLast('.', "")
        if (ext !in COVER_EXTENSIONS) return false
        val stem = lower.substringBeforeLast('.', "")
        return stem in COVER_STEMS
    }

    private fun sanitizeSegment(raw: String, fallback: String): String {
        val cleaned = raw
            .replace(Regex("""[/\\:*?"<>|\u0000-\u001F]"""), "_")
            .trim()
            .trimEnd('.')
        return if (cleaned.isEmpty() || cleaned == "." || cleaned == "..") fallback else cleaned
    }

    private fun uniqueDestinationFile(dir: File, filename: String): File {
        var candidate = File(dir, filename)
        if (!candidate.exists()) return candidate
        val dot = filename.lastIndexOf('.')
        val stem = if (dot > 0) filename.substring(0, dot) else filename
        val ext = if (dot > 0) filename.substring(dot) else ""
        var counter = 2
        while (candidate.exists()) {
            candidate = File(dir, "${stem}_$counter$ext")
            counter++
        }
        return candidate
    }
}
