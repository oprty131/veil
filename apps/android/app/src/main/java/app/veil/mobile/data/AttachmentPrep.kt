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
 * Shrinks photos before they are uploaded.
 *
 * Phones produce 3–12 MB camera files. The blueprint targets ~150–250 KB per
 * photo, so the longest side is capped at 1600 px and re-encoded at quality 82.
 * GIFs keep their animation, transparent images stay PNG, and anything that
 * cannot be decoded is uploaded untouched. Video, audio and documents are never
 * touched here.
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
        if (kind != "image" || mime == "image/gif") {
            return copyOriginal(context, uri, target, filename, mime)
        }
        // Any decoding/OOM/encoder failure must still send the original photo:
        // on low-RAM phones a 12 MP bitmap can throw OutOfMemoryError, and that
        // used to leave the whole message stuck as a local bubble.
        return runCatching { compress(context, uri, target, filename, mime) }
            .getOrElse { error ->
                lastError = error.stackTraceToString()
                copyOriginal(context, uri, target, filename, mime)
            }
    }

    private fun compress(
        context: Context,
        uri: Uri,
        target: File,
        filename: String,
        mime: String,
    ): Prepared {
        val resolver = context.contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
            ?: throw IllegalStateException("That file could not be opened")

        val sourceWidth = bounds.outWidth
        val sourceHeight = bounds.outHeight
        if (sourceWidth <= 0 || sourceHeight <= 0) {
            // Some codecs (HEIC on old releases, odd provider streams) refuse a
            // bounds-only decode; fall back to the untouched file.
            return copyOriginal(context, uri, target, filename, mime)
        }
        val sourceBytes = runCatching {
            resolver.openAssetFileDescriptor(uri, "r")?.use { it.length }
        }.getOrNull() ?: -1L
        if (max(sourceWidth, sourceHeight) <= MAX_DIMEN && sourceBytes in 1L..SMALL_ENOUGH.toLong()) {
            return copyOriginal(context, uri, target, filename, mime)
        }

        val decoded = decodeSampled(context, uri, sourceWidth, sourceHeight)
            ?: return copyOriginal(context, uri, target, filename, mime)
        val upright = applyExifRotation(context, uri, decoded)
        val scaled = scaleDown(upright)
        val outWidth = scaled.width
        val outHeight = scaled.height

        // Bitmap.hasAlpha() is about the pixel format (ARGB_8888 is always
        // "alpha capable"), not the pixels. Treating every camera photo as
        // transparent made us encode a huge lossless PNG, which was larger
        // than the source and forced the original fallback.
        val transparent = hasTransparency(scaled)
        val extension = if (transparent) "png" else "jpg"
        val outMime = if (transparent) "image/png" else "image/jpeg"
        val base = filename.substringBeforeLast('.', filename).ifEmpty { "photo" }
        val outName = "$base.$extension"
        // Cache files are prefixed with the client id and index, so two picks
        // with the same display name never collide.
        val uniqueBase = target.name.substringBeforeLast('.', target.name)
        val outFile = File(target.parentFile ?: target.absoluteFile.parentFile, "$uniqueBase.$extension")

        val wrote = runCatching {
            outFile.outputStream().use { stream ->
                scaled.compress(
                    if (transparent) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG,
                    QUALITY,
                    stream,
                )
            }
        }.getOrDefault(false)

        val compressed = wrote && outFile.length() > 0L &&
            (sourceBytes <= 0 || outFile.length() < sourceBytes)

        if (scaled !== upright) scaled.recycle()
        if (upright !== decoded) upright.recycle()
        decoded.recycle()

        if (!compressed) {
            outFile.delete()
            return copyOriginal(context, uri, target, filename, mime)
        }
        return Prepared(outFile, outName, outMime, outWidth, outHeight)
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

    private fun decodeSampled(context: Context, uri: Uri, width: Int, height: Int): Bitmap? {
        var sample = 1
        // Decode close to the target size instead of 2x it; a 12 MP ARGB_8888
        // bitmap is 48 MB and was enough to break low-RAM Android phones.
        while (max(width, height) / sample > 2048) sample *= 2
        val options = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        return context.contentResolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, options)
        }
    }

    private fun applyExifRotation(context: Context, uri: Uri, bitmap: Bitmap): Bitmap {
        val orientation = runCatching {
            context.contentResolver.openInputStream(uri)?.use { stream ->
                ExifInterface(stream).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                )
            }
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
