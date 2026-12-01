package app.veil.mobile

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.net.Uri
import androidx.core.content.FileProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.veil.mobile.data.AttachmentPrep
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/**
 * Real photo pipeline: a content:// URI from the picker goes through
 * AttachmentPrep and must produce a usable file (never leave `file = null`,
 * which was the path that made every Android image look "client sided").
 */
@RunWith(AndroidJUnit4::class)
class AttachmentPrepInstrumentedTest {
    @Test(timeout = 120_000)
    fun largePickerPhotoBecomesUploadableJpeg() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        // Camera-like noisy photo: flat test patterns can be smaller after a
        // re-encode, which would make the view correctly keep the original.
        val source = writeNoise(context, width = 3000, height = 2000, name = "picker-${UUID.randomUUID()}.jpg")
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", source)
        val target = File(context.cacheDir, "prepared-${UUID.randomUUID()}.jpg")
        val prepared = AttachmentPrep.prepare(context, uri, "image", "image/jpeg", target, "camera photo.jpg")

        assertTrue("prepared file does not exist", prepared.file.exists())
        assertTrue("prepared file is empty", prepared.file.length() > 0)
        assertEquals("image/jpeg", prepared.mime)
        assertTrue("filename lost its jpg extension", prepared.filename.endsWith(".jpg"))

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(prepared.file.absolutePath, bounds)
        assertTrue(
            "decoded width ${bounds.outWidth}; prepError=${AttachmentPrep.lastError}",
            bounds.outWidth in 1..1600,
        )
        assertTrue("decoded height ${bounds.outHeight}", bounds.outHeight in 1..1600)
        assertTrue("prepared width missing", (prepared.width ?: 0) in 1..1600)
        source.delete()
    }

    @Test(timeout = 60_000)
    fun corruptImageStillFallsBackToOriginalBytes() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val source = File(context.cacheDir, "corrupt-${UUID.randomUUID()}.jpg")
        source.writeBytes(ByteArray(4096) { (it * 31).toByte() })
        val uri: Uri = Uri.fromFile(source)
        val target = File(context.cacheDir, "prepared-corrupt-${UUID.randomUUID()}.jpg")
        val prepared = AttachmentPrep.prepare(context, uri, "image", "image/jpeg", target, "corrupt.jpg")
        assertTrue(prepared.file.exists())
        assertEquals(source.length(), prepared.file.length())
        source.delete()
    }

    private fun writeNoise(context: android.content.Context, width: Int, height: Int, name: String): File {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val pixels = IntArray(width * height)
        val random = java.util.Random(7)
        for (i in pixels.indices) {
            pixels[i] = 0xFF000000.toInt() or (random.nextInt(0xFFFFFF))
        }
        bitmap.setPixels(pixels, 0, width, 0, 0, width, height)
        val file = File(context.cacheDir, name)
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 95, it) }
        bitmap.recycle()
        return file
    }
}
