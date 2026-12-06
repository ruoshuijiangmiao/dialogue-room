package com.example.dialogue_studio

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException

class MainActivity : FlutterActivity() {
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingContents: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FILE_EXPORT_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != SAVE_TEXT_METHOD) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                if (pendingSaveResult != null) {
                    result.error("save_in_progress", "A file save is already in progress", null)
                    return@setMethodCallHandler
                }

                val fileName = call.argument<String>("fileName")
                val mimeType = call.argument<String>("mimeType")
                val contents = call.argument<String>("contents")
                if (fileName == null || mimeType == null || contents == null) {
                    result.error("invalid_arguments", "File name, MIME type, and contents are required", null)
                    return@setMethodCallHandler
                }

                pendingSaveResult = result
                pendingContents = contents
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = mimeType
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                try {
                    startActivityForResult(intent, CREATE_DOCUMENT_REQUEST)
                } catch (error: Exception) {
                    pendingSaveResult = null
                    pendingContents = null
                    result.error("save_dialog_failed", error.message, null)
                }
            }
    }

    @Deprecated("Deprecated in Android, retained for compatibility with FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != CREATE_DOCUMENT_REQUEST) return

        val result = pendingSaveResult ?: return
        val contents = pendingContents.orEmpty()
        pendingSaveResult = null
        pendingContents = null

        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result.success(false)
            return
        }

        try {
            val output = contentResolver.openOutputStream(data.data!!)
                ?: throw IOException("Could not open the selected document")
            output.use { it.write(contents.toByteArray(Charsets.UTF_8)) }
            result.success(true)
        } catch (error: Exception) {
            result.error("write_failed", error.message, null)
        }
    }

    private companion object {
        const val FILE_EXPORT_CHANNEL = "dialogue_studio/file_export"
        const val SAVE_TEXT_METHOD = "saveTextFile"
        const val CREATE_DOCUMENT_REQUEST = 48107
    }
}
