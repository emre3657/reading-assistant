package com.emreekincidev.reading_assistant

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.paddle.ocr.EngineConfig
import com.paddle.ocr.PaddleOCRConfig
import com.paddle.ocr.engine.OCREngine
import com.paddle.ocr.model.ModelConfig
import com.paddle.ocr.postprocess.CTCDecoder
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PaddleOcrEngineTest {
    @Test
    fun dictionaryAndCtcDecodeTurkishCharacters() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val characters = ModelConfig.parse(context, "paddleocr/latin.yml").characterList
        val expected = "ÇçĞğİıÖöŞşÜü "
        val indices = expected.map { characters.indexOf(it.toString()) + 1 }
        assertTrue(indices.all { it > 0 })
        assertEquals(838, characters.size + 1)
        val classes = characters.size + 1
        val output = FloatArray(indices.size * classes)
        indices.forEachIndexed { index, value -> output[index * classes + value] = 1f }
        val decoded = CTCDecoder.decode(output, longArrayOf(1, indices.size.toLong(), classes.toLong()), characters)
        assertEquals(expected, decoded.single().first)
    }

    @Test
    fun modelsRecognizeTurkishTextOnRepeatedRequests() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        System.loadLibrary("opencv_java4")
        val engine = OCREngine(
            context, PaddleOCRConfig(), EngineConfig(),
            "paddleocr/det.onnx", "paddleocr/latin.onnx", "paddleocr/latin.yml",
        )
        val bitmap = Bitmap.createBitmap(1000, 110, Bitmap.Config.ARGB_8888)
        try {
            Canvas(bitmap).apply {
                drawColor(Color.WHITE)
                drawText("Çığ ŞÖLEN Üzüm İpek ışık", 15f, 75f, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = Color.BLACK
                    textSize = 55f
                })
            }
            repeat(2) {
                val lines = engine.run(bitmap).results
                val text = lines.joinToString(" ") { it.text }
                assertTrue("Turkish characters missing from synthetic result: $text", text.contains('ı') && text.contains('ü'))
                assertTrue(lines.all { line ->
                    line.box.points.all { point ->
                        point.x.isFinite() && point.y.isFinite() &&
                            point.x >= 0 && point.x <= bitmap.width &&
                            point.y >= 0 && point.y <= bitmap.height
                    }
                })
            }
        } finally {
            bitmap.recycle()
            engine.release()
        }
    }
}
