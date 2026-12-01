package app.veil.mobile.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import java.io.File
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Shrinks photos before upload.
 *
 * The picked content URI is copied to one local cache file first (some pickers
 * only allow a limited number of reads), then that local file is downscaled to
 * 1600 px and JPEG-encoded. Any decode/encoder/OOM failure keeps the original
 * copy, so a photo always has a real file to upload.
 */
object AttachmentPrep {
    /** Last compression failure, for diagnostics/tests. */
    @Volatile var lastError: String? = null

    private const val MAX_DIMEN = 1600
    private const val SMALL_ENOUGH = 400 * 1024
    private const val QUALITY = 82

    data class Prepared(
        val file: File,
        val filename: String,
        val mime: String,
        val width: Int? = null,
        val height: Int? = null,
    )

    fun prepare(
        context: Context,
        uri: Uri,
        kind: String,
        mime: String,
        target: File,
        filename: String,
    ): Prepared {
        // One read from the provider, always produces a usable file.
        val original = copyOriginal(context, uri, target, filename, mime)
        if (kind != "image" || mime == "image/gif") return original
        return runCatching { compress(original.file, filename, mime) }
            .getOrElse { error ->
                lastError = error.stackTraceToString()
                original
            }
    }

    private fun compress(source: File, filename: String, mime: String): Prepared {
        val sourceWidth: Int
        val sourceHeight: Int
        BitmapFactory.Options().apply { inJustDecodeBounds = true }.also { bounds ->
            BitmapFactory.decodeFile(source.absolutePath, bounds)
            sourceWidth = bounds.outWidth
            sourceHeight = bounds.outHeight
        }
        if (sourceWidth <= 0 || sourceHeight <= 0) {
            return Prepared(source, filename, mime)
        }
        if (max(sourceWidth, sourceHeight) <= MAX_DIMEN && source.length() <= SMALL_ENOUGH) {
            return Prepared(source, filename, mime)
        }

        var sample = 1
        while (max(sourceWidth, sourceHeight) / sample > 2048) sample *= 2
        val decoded = BitmapFactory.decodeFile(
            source.absolutePath,
            BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            },
        ) ?: return Prepared(source, filename, mime)

        val upright = applyExifRotation(source, decoded)
        val scaled = scaleDown(upright)
        val outWidth = scaled.width
        val outHeight = scaled.height

        // Bitmap.hasAlpha() only means the format can hold alpha; scan pixels
        // instead. Treating every ARGB_8888 camera photo as transparent made us
        // encode a giant PNG, which was larger than the source and fell back.
        val transparent = hasTransparency(scaled)
        val extension = if (transparent) "png" else "jpg"
        val outMime = if (transparent) "image/png" else "image/jpeg"
        val base = filename.substringBeforeLast('.', filename).ifEmpty { "photo" }
        val outName = "$base.$extension"
        val outFile = File(source.parentFile, source.nameWithoutExtension + "-small.$extension")

        val wrote = runCatching {
            outFile.outputStream().use { stream ->
                scaled.compress(
                    if (transparent) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG,
                    QUALITY,
                    stream,
                )
            }
        }.getOrDefault(false)

        val compressed = wrote && outFile.length() in 1 until source.length()

        if (scaled !== upright) scaled.recycle()
        if (upright !== decoded) upright.recycle()
        decoded.recycle()

        if (!compressed) {
            outFile.delete()
            return Prepared(source, filename, mime)
        }
        source.delete()
        return Prepared(outFile, outName, outMime, outWidth, outHeight)
    }

    private fun applyExifRotation(source: File, bitmap: Bitmap): Bitmap {
        val orientation = runCatching {
            ExifInterface(source.absolutePath).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        }.getOrNull() ?: ExifInterface.ORIENTATION_NORMAL
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }
        }
        if (matrix.isIdentity) return bitmap
        return runCatching {
            Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
        }.getOrDefault(bitmap)
    }

    private fun scaleDown(bitmap: Bitmap): Bitmap {
        val longest = max(bitmap.width, bitmap.height)
        if (longest <= MAX_DIMEN) return bitmap
        val ratio = MAX_DIMEN.toFloat() / longest
        val width = (bitmap.width * ratio).roundToInt().coerceAtLeast(1)
        val height = (bitmap.height * ratio).roundToInt().coerceAtLeast(1)
        return runCatching { Bitmap.createScaledBitmap(bitmap, width, height, true) }
            .getOrDefault(bitmap)
    }

    private fun hasTransparency(bitmap: Bitmap): Boolean {
        val width = bitmap.width
        val row = IntArray(width)
        var y = 0
        while (y < bitmap.height) {
            bitmap.getPixels(row, 0, width, 0, y, width, 1)
            for (pixel in row) {
                if ((pixel ushr 24) < 255) return true
            }
            y += 4
        }
        return false
    }

    private fun copyOriginal(
        context: Context,
        uri: Uri,
        target: File,
        filename: String,
        mime: String,
    ): Prepared {
        target.parentFile?.mkdirs()
        context.contentResolver.openInputStream(uri)?.use { input ->
            target.outputStream().use { output -> input.copyTo(output) }
        } ?: throw IllegalStateException("That file could not be opened")
        return Prepared(target, filename, mime)
    }
}
