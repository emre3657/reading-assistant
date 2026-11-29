package com.emreekincidev.reading_assistant

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PaddleOcrBridgeTest {
    private class Messenger : BinaryMessenger {
        override fun send(channel: String, message: ByteBuffer?) {}
        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {}
        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {}
    }

    private class Response : MethodChannel.Result {
        val done = CountDownLatch(1)
        var value: Any? = null
        var error: String? = null
        var calls = 0
        override fun success(result: Any?) { value = result; calls++; done.countDown() }
        override fun error(code: String, message: String?, details: Any?) { error = code; calls++; done.countDown() }
        override fun notImplemented() { error = "not_implemented"; calls++; done.countDown() }
        fun await() = assertTrue("OCR request timed out", done.await(60, TimeUnit.SECONDS))
    }

    @Test
    fun serialRequestsAndFailureAreReturned() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val image = File(instrumentation.context.cacheDir, "bridge-test.png")
        val bitmap = Bitmap.createBitmap(1000, 110, Bitmap.Config.ARGB_8888)
        Canvas(bitmap).apply {
            drawColor(Color.WHITE)
            drawText("Çığ ŞÖLEN Üzüm İpek ışık", 15f, 75f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.BLACK
                textSize = 55f
            })
        }
        image.outputStream().use { assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        bitmap.recycle()
        lateinit var bridge: PaddleOcrBridge
        val first = Response()
        val missing = Response()
        val second = Response()
        try {
            instrumentation.runOnMainSync {
                bridge = PaddleOcrBridge(context, Messenger())
                bridge.onMethodCall(MethodCall("recognize", mapOf("path" to image.path)), first)
                bridge.onMethodCall(MethodCall("recognize", mapOf("path" to image.path + ".missing")), missing)
                bridge.onMethodCall(MethodCall("recognize", mapOf("path" to image.path)), second)
            }
            first.await()
            missing.await()
            second.await()
            assertNull(first.error)
            assertEquals("ocr_failed", missing.error)
            assertNull(second.error)
            assertTrue((first.value as List<*>).isNotEmpty())
            assertEquals(first.value, second.value)
            assertEquals(listOf(1, 1, 1), listOf(first.calls, missing.calls, second.calls))
        } finally {
            instrumentation.runOnMainSync { bridge.close() }
            image.delete()
        }
    }

    @Test
    fun closeCompletesPendingRequestOnce() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val pending = Response()
        instrumentation.runOnMainSync {
            val bridge = PaddleOcrBridge(instrumentation.targetContext, Messenger())
            bridge.onMethodCall(MethodCall("recognize", mapOf("path" to "pending")), pending)
            bridge.close()
        }
        pending.await()
        assertEquals("ocr_closed", pending.error)
        assertEquals(1, pending.calls)
    }
}
