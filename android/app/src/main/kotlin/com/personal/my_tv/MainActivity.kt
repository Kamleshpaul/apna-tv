package com.personal.my_tv

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** Only adds the video view, the installer of updates and files for backups; the rest of the app is written in Dart. */
class MainActivity : FlutterActivity() {
    private var installer: AppInstaller? = null
    private var files: BackupFiles? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        flutterEngine.platformViewsController.registry.registerViewFactory(
            TvPlayerPlatformView.VIEW_TYPE,
            TvPlayerPlatformViewFactory(messenger),
        )
        installer = AppInstaller(this, messenger)
        files = BackupFiles(this, messenger)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (files?.onResult(requestCode, resultCode, data) == true) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        installer?.dispose()
        installer = null
        files?.dispose()
        files = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
