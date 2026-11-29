package com.emreekincidev.reading_assistant

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.paddle.ocr.EngineConfig
import com.paddle.ocr.PaddleOCRConfig
import com.paddle.ocr.engine.OCREngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

internal class PaddleOcrBridge(context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "com.emreekincidev.reading_assistant/paddle_ocr")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val pending = mutableMapOf<Int, MethodChannel.Result>()
    private var nextRequestId = 0
    private var engine: OCREngine? = null
    @Volatile private var closed = false

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "recognize") {
            result.notImplemented()
            return
        }
        val path = call.argument<String>("path")
        if (path.isNullOrEmpty()) {
            result.error("invalid_image", "Görsel yolu geçersiz.", null)
            return
        }
        if (closed) {
            result.error("ocr_closed", "Metin çıkarma servisi kapalı.", null)
            return
        }
        val requestId = nextRequestId++
        pending[requestId] = result
        worker.execute {
            if (closed) return@execute
            try {
                val current = engine ?: createEngine().also { engine = it }
                val bitmap = OcrImageLoader.load(path)
                val lines = try {
                    current.run(bitmap).results.filter { it.text.isNotEmpty() }.map { line ->
                        val points = line.box.points
                        mapOf(
                            "text" to line.text,
                            "left" to points.minOf { it.x }.toDouble(),
                            "top" to points.minOf { it.y }.toDouble(),
                            "right" to points.maxOf { it.x }.toDouble(),
                            "bottom" to points.maxOf { it.y }.toDouble(),
                        )
                    }
                } finally {
                    bitmap.recycle()
                }
                main.post { pending.remove(requestId)?.success(lines) }
            } catch (error: Exception) {
                reportError(requestId, error)
            } catch (error: LinkageError) {
                reportError(requestId, error)
            } catch (error: OutOfMemoryError) {
                reportError(requestId, error)
            }
        }
    }

    private fun createEngine(): OCREngine {
        System.loadLibrary("opencv_java4")
        return OCREngine(
            appContext, PaddleOCRConfig(), EngineConfig(),
            "paddleocr/det.onnx", "paddleocr/latin.onnx", "paddleocr/latin.yml",
        )
    }

    private fun reportError(requestId: Int, error: Throwable) {
        Log.e("PaddleOcr", "On-device text recognition failed", error)
        main.post {
            pending.remove(requestId)?.error("ocr_failed", "Görselden metin çıkarılamadı.", null)
        }
    }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        pending.values.forEach { it.error("ocr_closed", "Metin çıkarma servisi kapalı.", null) }
        pending.clear()
        worker.execute {
            try {
                engine?.release()
            } catch (error: Exception) {
                Log.e("PaddleOcr", "Failed to release OCR resources", error)
            } finally {
                engine = null
            }
        }
        worker.shutdown()
    }
}
