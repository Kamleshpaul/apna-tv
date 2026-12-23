package com.personal.my_tv

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** Only adds the video view and the installer of updates; the rest of the app is written in Dart. */
class MainActivity : FlutterActivity() {
    private var installer: AppInstaller? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        flutterEngine.platformViewsController.registry.registerViewFactory(
            TvPlayerPlatformView.VIEW_TYPE,
            TvPlayerPlatformViewFactory(messenger),
        )
        installer = AppInstaller(this, messenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        installer?.dispose()
        installer = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
