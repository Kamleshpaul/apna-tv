package com.personal.my_tv

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/** Tells the app its version and installs a newer one over it. */
class AppInstaller(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "my_tv/app").also { it.setMethodCallHandler(this) }
    private val action = "${activity.packageName}.INSTALL"
    private var waiting: MethodChannel.Result? = null

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
                PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                    @Suppress("DEPRECATION")
                    val question = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                    try {
                        activity.startActivity(question)
                    } catch (_: Exception) {
                        fail("This device doesn't let apps install updates.")
                    }
                }
                PackageInstaller.STATUS_SUCCESS -> {
                    waiting?.success(null)
                    waiting = null
                }
                PackageInstaller.STATUS_FAILURE_ABORTED -> fail("The update was not installed.")
                PackageInstaller.STATUS_FAILURE_CONFLICT, PackageInstaller.STATUS_FAILURE_INCOMPATIBLE ->
                    fail("This update doesn't fit the installed app. Remove Apna TV once and install the new one by hand.")
                PackageInstaller.STATUS_FAILURE_STORAGE -> fail("There isn't enough free space for the update.")
                else -> fail("Android couldn't install the update.")
            }
        }
    }

    init {
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            activity.registerReceiver(receiver, filter)
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        activity.unregisterReceiver(receiver)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "version" -> result.success(activity.packageManager.getPackageInfo(activity.packageName, 0).versionName)
            "install" -> {
                fail("The update was not installed.") // an earlier one nobody answered
                waiting = result
                install(File(call.arguments as String))
            }
            else -> result.notImplemented()
        }
    }

    private fun install(apk: File) = thread {
        try {
            val installer = activity.packageManager.packageInstaller
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            params.setAppPackageName(activity.packageName)
            val id = installer.createSession(params)
            installer.openSession(id).use { session ->
                session.openWrite("update", 0, apk.length()).use { out ->
                    apk.inputStream().use { it.copyTo(out) }
                    session.fsync(out)
                }
                val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
                val answer = PendingIntent.getBroadcast(
                    activity,
                    id,
                    Intent(action).setPackage(activity.packageName),
                    PendingIntent.FLAG_UPDATE_CURRENT or mutable,
                )
                session.commit(answer.intentSender)
            }
        } catch (_: Exception) {
            activity.runOnUiThread { fail("Android couldn't install the update.") }
        }
    }

    private fun fail(message: String) {
        waiting?.error("install", message, null)
        waiting = null
    }
}
