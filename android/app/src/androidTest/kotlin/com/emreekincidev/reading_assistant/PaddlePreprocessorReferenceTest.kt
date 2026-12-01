package com.emreekincidev.reading_assistant

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.paddle.ocr.PaddleOCRConfig
import com.paddle.ocr.postprocess.DBPostProcessor
import com.paddle.ocr.preprocess.DetPreprocessor
import com.paddle.ocr.preprocess.RecPreprocessor
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.GZIPInputStream
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.opencv.core.Mat
import org.opencv.core.MatOfByte
import org.opencv.imgcodecs.Imgcodecs
import kotlin.math.abs

@RunWith(AndroidJUnit4::class)
class PaddlePreprocessorReferenceTest {
    private val assets = InstrumentationRegistry.getInstrumentation().context.assets
    private val prefix = "paddle_reference"

    private fun image(name: String): Mat {
        val encoded = MatOfByte(*assets.open("$prefix/$name.png").use { it.readBytes() })
        return try {
            Imgcodecs.imdecode(encoded, Imgcodecs.IMREAD_COLOR).also { assertFalse(it.empty()) }
        } finally {
            encoded.release()
        }
    }

    private fun assertReference(name: String, actual: FloatArray, shape: LongArray) {
        val shapes = JSONObject(assets.open("$prefix/shapes.json").bufferedReader().use { it.readText() })
        val expectedShape = shapes.getJSONArray(name)
        assertEquals(expectedShape.length(), shape.size)
        for (i in shape.indices) assertEquals(expectedShape.getLong(i), shape[i])
        val bytes = GZIPInputStream(assets.open("$prefix/$name.f32.gz")).use { it.readBytes() }
        assertEquals(actual.size * Float.SIZE_BYTES, bytes.size)
        val reference = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer()
        for (i in actual.indices) {
            val expected = reference.get()
            if (!actual[i].isFinite() || abs(expected - actual[i]) > 0.00001f) {
                fail("$name tensor mismatch at $i: expected $expected, got ${actual[i]}")
            }
        }
    }

    @Test
    fun recognitionMatchesOfficialSingleAndBatchTensors() {
        System.loadLibrary("opencv_java4")
        val names = listOf("narrow", "fractional", "wide")
        val crops = names.map(::image)
        try {
            for ((name, crop) in names.zip(crops)) {
                val result = RecPreprocessor.preprocessBatch(listOf(crop))
                assertReference(name, result.tensorData, result.shape)
            }
            val batch = RecPreprocessor.preprocessBatch(crops)
            assertReference("batch", batch.tensorData, batch.shape)
        } finally {
            crops.forEach { it.release() }
        }
    }

    @Test
    fun detectionMatchesOfficialBgrNormalizationAndResizeTensor() {
        System.loadLibrary("opencv_java4")
        for (name in listOf("det", "det_tiny")) {
            val src = image(name)
            try {
                val result = DetPreprocessor.preprocess(src, 64, "min", 4000, "BGR")
                assertEquals(src.rows(), result.originalH)
                assertEquals(src.cols(), result.originalW)
                assertReference(name, result.tensorData, result.shape)
            } finally {
                src.release()
            }
        }
    }

    @Test
    fun detectionUsesOfficialCandidateLimit() {
        System.loadLibrary("opencv_java4")
        val side = 384
        val probabilities = FloatArray(side * side)
        for (row in 0 until 32) {
            for (column in 0 until 32) {
                for (y in row * 12 + 2 until row * 12 + 8) {
                    for (x in column * 12 + 2 until column * 12 + 8) {
                        probabilities[y * side + x] = 0.9f
                    }
                }
            }
        }
        val config = PaddleOCRConfig()
        fun detect(maxCandidates: Int) = DBPostProcessor.process(
            pred = probabilities,
            predShape = longArrayOf(1, 1, side.toLong(), side.toLong()),
            thresh = config.detThresh,
            boxThresh = config.detBoxThresh,
            unclipRatio = config.detUnclipRatio,
            maxCandidates = maxCandidates,
            useDilation = config.detUseDilation,
            scoreMode = config.detScoreMode,
            boxType = config.detBoxType,
            originalH = side,
            originalW = side,
        )
        assertEquals(1024, detect(1024).size)
        assertEquals(1000, detect(config.detMaxCandidates).size)
    }
}
