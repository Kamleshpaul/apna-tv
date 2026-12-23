package com.personal.my_tv

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** Only adds the video view; the rest of the app is written in Dart. */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            TvPlayerPlatformView.VIEW_TYPE,
            TvPlayerPlatformViewFactory(flutterEngine.dartExecutor.binaryMessenger),
        )
    }
}
