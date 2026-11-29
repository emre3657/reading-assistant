package com.emreekincidev.reading_assistant

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var paddleOcrBridge: PaddleOcrBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        paddleOcrBridge = PaddleOcrBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        paddleOcrBridge?.close()
        paddleOcrBridge = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
