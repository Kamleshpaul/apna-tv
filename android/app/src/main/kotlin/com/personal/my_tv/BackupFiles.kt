package com.personal.my_tv

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/** Saves a text into a file the user picks, and reads one back. */
class BackupFiles(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private companion object {
        const val SAVE = 4101
        const val OPEN = 4102
        const val LARGEST = 4 shl 20
    }

    private val channel = MethodChannel(messenger, "my_tv/files").also { it.setMethodCallHandler(this) }
    private var waiting: MethodChannel.Result? = null
    private var text = ""

    fun dispose() = channel.setMethodCallHandler(null)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val (code, intent) = when (call.method) {
            "save" -> {
                text = call.argument<String>("text") ?: ""
                SAVE to Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .setType("application/json")
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
            }
            // Some file apps don't know what kind of file a .json is.
            "open" -> OPEN to Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*")
            else -> return result.notImplemented()
        }
        waiting?.success(null)
        waiting = result
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent.addCategory(Intent.CATEGORY_OPENABLE), code)
        } catch (_: ActivityNotFoundException) {
            waiting = null
            result.error("files", "This device has no app to choose files with.", null)
        }
    }

    /** Returns true when the answer was meant for this. */
    fun onResult(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != SAVE && code != OPEN) return false
        val result = waiting ?: return true
        waiting = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }
        thread {
            val answer = try {
                if (code == SAVE) {
                    activity.contentResolver.openOutputStream(uri, "wt")!!.use { it.write(text.toByteArray()) }
                    true
                } else {
                    activity.contentResolver.openInputStream(uri)!!.use { file ->
                        val bytes = ByteArray(LARGEST)
                        var size = 0
                        while (size < LARGEST) {
                            val got = file.read(bytes, size, LARGEST - size)
                            if (got < 0) break
                            size += got
                        }
                        String(bytes, 0, size)
                    }
                }
            } catch (_: Exception) {
                null
            }
            activity.runOnUiThread {
                if (answer != null) result.success(answer) else result.error("files", "The file could not be used.", null)
            }
        }
        return true
    }
}
