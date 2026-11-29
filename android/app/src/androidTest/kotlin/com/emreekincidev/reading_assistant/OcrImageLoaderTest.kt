package com.emreekincidev.reading_assistant

import android.graphics.Bitmap
import android.graphics.Color
import androidx.exifinterface.media.ExifInterface
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class OcrImageLoaderTest {
    @Test
    fun allExifOrientationsAreAppliedOnce() {
        val source = Bitmap.createBitmap(40, 24, Bitmap.Config.ARGB_8888)
        val colors = listOf(Color.RED, Color.GREEN, Color.BLUE, Color.YELLOW)
        for (y in 0 until 24) for (x in 0 until 40) {
            source.setPixel(x, y, colors[(if (y < 12) 0 else 2) + if (x < 20) 0 else 1])
        }
        val file = File(InstrumentationRegistry.getInstrumentation().context.cacheDir, "orientation.jpg")
        try {
            file.outputStream().use { assertTrue(source.compress(Bitmap.CompressFormat.JPEG, 100, it)) }
            val expected = mapOf(
                1 to listOf(0, 1, 2, 3), 2 to listOf(1, 0, 3, 2),
                3 to listOf(3, 2, 1, 0), 4 to listOf(2, 3, 0, 1),
                5 to listOf(0, 2, 1, 3), 6 to listOf(2, 0, 3, 1),
                7 to listOf(3, 1, 2, 0), 8 to listOf(1, 3, 0, 2),
            )
            for ((orientation, order) in expected) {
                ExifInterface(file.path).apply {
                    setAttribute(ExifInterface.TAG_ORIENTATION, orientation.toString())
                    saveAttributes()
                }
                val bitmap = OcrImageLoader.load(file.path)
                try {
                    val swapped = orientation >= 5
                    assertEquals(if (swapped) 24 else 40, bitmap.width)
                    assertEquals(if (swapped) 40 else 24, bitmap.height)
                    val samples = listOf(
                        bitmap.getPixel(bitmap.width / 4, bitmap.height / 4),
                        bitmap.getPixel(bitmap.width * 3 / 4, bitmap.height / 4),
                        bitmap.getPixel(bitmap.width / 4, bitmap.height * 3 / 4),
                        bitmap.getPixel(bitmap.width * 3 / 4, bitmap.height * 3 / 4),
                    )
                    samples.zip(order).forEach { (actual, index) ->
                        val color = colors[index]
                        assertTrue("Orientation $orientation color $index",
                            kotlin.math.abs(Color.red(actual) - Color.red(color)) < 20 &&
                            kotlin.math.abs(Color.green(actual) - Color.green(color)) < 20 &&
                            kotlin.math.abs(Color.blue(actual) - Color.blue(color)) < 20)
                    }
                } finally {
                    bitmap.recycle()
                }
            }
        } finally {
            source.recycle()
            file.delete()
        }
    }
}
