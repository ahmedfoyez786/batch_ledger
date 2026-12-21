package com.batchledger.batch_ledger

import android.app.Activity
import android.app.AlarmManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import java.io.OutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Exposes the Storage Access Framework to Flutter.
 *
 * The system folder picker hands back a `content://` tree URI. Dart cannot read
 * or write such URIs with `dart:io`, so every file operation on the chosen
 * folder goes through [android.content.ContentResolver] here.
 *
 * Using SAF also means cloud folders (Google Drive, OneDrive, Dropbox, ...) can
 * be picked directly: the provider uploads whatever BatchLedger writes into
 * them, without any account or OAuth setup inside the app.
 */
class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL_NAME = "batchledger/storage"
        private const val EXACT_ALARM_CHANNEL_NAME = "batchledger/exact_alarm"
        private const val APP_UPDATE_CHANNEL_NAME = "batchledger/app_update"
        private const val PICK_FOLDER_REQUEST = 4107
        private const val MIME_TYPE = "application/octet-stream"
    }

    private var pendingPick: MethodChannel.Result? = null
    private val io: ExecutorService = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickFolder" -> openFolderPicker(result)
                    "folderInfo" -> withUri(call, result) { folderInfo(it) }
                    "listFiles" -> withUri(call, result) { listFiles(it) }
                    "readFile" -> withUri(call, result) { readFile(it) }
                    "deleteFile" -> withUri(call, result) { deleteBackupFile(it) }
                    "writeFile" -> writeFile(call, result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            EXACT_ALARM_CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "canScheduleExactAlarms" -> result.success(canScheduleExactAlarms())
                "openExactAlarmSettings" -> {
                    openExactAlarmSettings()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_UPDATE_CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "canInstallPackages" -> result.success(canInstallPackages())
                "openInstallSettings" -> {
                    openInstallSettings()
                    result.success(null)
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("bad_arguments", "path is required.", null)
                    } else {
                        try {
                            installApk(path)
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("install_failed", error.message, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun canScheduleExactAlarms(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        return alarmManager.canScheduleExactAlarms()
    }

    private fun openExactAlarmSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        val intent = Intent(
            Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
            Uri.parse("package:$packageName")
        )
        try {
            startActivity(intent)
        } catch (_: Exception) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
            })
        }
    }

    private fun canInstallPackages(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()
    }

    private fun openInstallSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val intent = Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:$packageName")
        )
        try {
            startActivity(intent)
        } catch (_: Exception) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:$packageName")
            })
        }
    }

    private fun installApk(path: String) {
        val apk = File(path)
        if (!apk.exists()) throw FileNotFoundException("Downloaded update not found.")
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    // ------------------------------------------------------------------ pick

    private fun openFolderPicker(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("picker_active", "The folder picker is already open.", null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
            )
        }
        try {
            startActivityForResult(intent, PICK_FOLDER_REQUEST)
        } catch (error: Exception) {
            pendingPick = null
            result.error(
                "picker_unavailable",
                "No file manager app is available to pick a folder on this device.",
                null
            )
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_FOLDER_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingPick ?: return
        pendingPick = null

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }

        // Keep access across app restarts. Some providers refuse a persistable
        // grant; the URI still works for this session, so ignore that failure.
        val takeFlags = data.flags and (
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
        try {
            contentResolver.takePersistableUriPermission(uri, takeFlags)
        } catch (_: SecurityException) {
        }

        runAsync(result) { folderInfo(uri.toString()) }
    }

    // ------------------------------------------------------------- operations

    private fun folderInfo(uriString: String): Map<String, Any?> {
        val treeUri = Uri.parse(uriString)
        val treeDocumentId = DocumentsContract.getTreeDocumentId(treeUri)
        val documentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocumentId)

        var displayName: String? = null
        var canWrite = true
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_FLAGS,
        )
        contentResolver.query(documentUri, projection, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                displayName = cursor.getString(0)
                val flags = if (cursor.isNull(1)) 0 else cursor.getInt(1)
                canWrite = (flags and DocumentsContract.Document.FLAG_DIR_SUPPORTS_CREATE) != 0
            }
        }

        val name = displayName
            ?: treeDocumentId.substringAfterLast(':').ifEmpty { "Selected folder" }
        return mapOf(
            "uri" to treeUri.toString(),
            "name" to name,
            "canWrite" to canWrite,
        )
    }

    private fun listFiles(uriString: String): List<Map<String, Any?>> {
        val treeUri = Uri.parse(uriString)
        val treeDocumentId = DocumentsContract.getTreeDocumentId(treeUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocumentId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            DocumentsContract.Document.COLUMN_SIZE,
        )
        val files = mutableListOf<Map<String, Any?>>()
        contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                val mime = cursor.getString(2)
                val documentId = cursor.getString(0)
                val name = cursor.getString(1)
                val isFolder = mime == DocumentsContract.Document.MIME_TYPE_DIR
                if (!isFolder && documentId != null && name != null) {
                    files.add(
                        mapOf(
                            "uri" to DocumentsContract
                                .buildDocumentUriUsingTree(treeUri, documentId).toString(),
                            "name" to name,
                            "size" to if (cursor.isNull(4)) 0L else cursor.getLong(4),
                            "modified" to if (cursor.isNull(3)) 0L else cursor.getLong(3),
                        )
                    )
                }
            }
        }
        return files
    }

    private fun readFile(uriString: String): ByteArray {
        val uri = Uri.parse(uriString)
        return contentResolver.openInputStream(uri)?.use { it.readBytes() }
            ?: throw FileNotFoundException("Could not read the selected file.")
    }

    private fun deleteBackupFile(uriString: String): Boolean {
        return DocumentsContract.deleteDocument(contentResolver, Uri.parse(uriString))
    }

    private fun writeFile(call: MethodCall, result: MethodChannel.Result) {
        val uri = call.argument<String>("uri")
        val name = call.argument<String>("name")
        val bytes = call.argument<ByteArray>("bytes")
        if (uri == null || name == null || bytes == null) {
            result.error("bad_arguments", "uri, name and bytes are required.", null)
            return
        }
        runAsync(result) { writeFileToFolder(uri, name, bytes) }
    }

    private fun writeFileToFolder(
        uriString: String,
        name: String,
        bytes: ByteArray
    ): Map<String, Any?> {
        val treeUri = Uri.parse(uriString)
        val treeDocumentId = DocumentsContract.getTreeDocumentId(treeUri)
        val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocumentId)

        val documentUri = findChild(treeUri, name)
            ?: DocumentsContract.createDocument(contentResolver, parentUri, MIME_TYPE, name)
            ?: throw FileNotFoundException("Could not create $name in the chosen folder.")

        val stream = openOutputStream(documentUri)
        try {
            stream.write(bytes)
            stream.flush()
        } finally {
            stream.close()
        }

        return mapOf(
            "uri" to documentUri.toString(),
            "name" to name,
            "size" to bytes.size.toLong(),
            "modified" to System.currentTimeMillis(),
        )
    }

    /// Opens a document for writing, falling back when a provider rejects the
    /// truncating "wt" mode.
    private fun openOutputStream(documentUri: Uri): OutputStream {
        val stream = try {
            contentResolver.openOutputStream(documentUri, "wt")
        } catch (_: FileNotFoundException) {
            contentResolver.openOutputStream(documentUri, "w")
        }
        return stream ?: throw FileNotFoundException("Could not open the document for writing.")
    }

    private fun findChild(treeUri: Uri, name: String): Uri? {
        val treeDocumentId = DocumentsContract.getTreeDocumentId(treeUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocumentId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
        )
        contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                if (cursor.getString(1) == name) {
                    val documentId = cursor.getString(0) ?: return null
                    return DocumentsContract.buildDocumentUriUsingTree(treeUri, documentId)
                }
            }
        }
        return null
    }

    // ---------------------------------------------------------------- helpers

    private inline fun withUri(
        call: MethodCall,
        result: MethodChannel.Result,
        crossinline block: (String) -> Any?
    ) {
        val uri = call.argument<String>("uri")
        if (uri == null) {
            result.error("bad_arguments", "uri is required.", null)
            return
        }
        runAsync(result) { block(uri) }
    }

    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) {
        io.execute {
            try {
                val value = block()
                runOnUiThread { result.success(value) }
            } catch (error: SecurityException) {
                runOnUiThread {
                    result.error(
                        "permission_denied",
                        "BatchLedger no longer has access to that folder. Choose it again.",
                        null
                    )
                }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error("storage_error", error.message ?: error.toString(), null)
                }
            }
        }
    }

    override fun onDestroy() {
        io.shutdownNow()
        pendingPick = null
        super.onDestroy()
    }
}
