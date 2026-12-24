package com.ktw.circumvent.data

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Build
import androidx.annotation.RequiresApi
import com.ktw.circumvent.util.PhotoCrop
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Turns a chosen or taken photo into the small square JPEG that is uploaded. */
object ProfilePhotoProcessor {
    const val MAX_PIXELS = 512

    /** storage.rules allows less than 2 MB. */
    private const val MAX_BYTES = 1_500_000
    private const val MAX_SHORT_SIDE = 1536f
    private const val MAX_LONG_SIDE = 3072f

    /** The photo, upright and small enough to show on the crop screen. */
    fun decodeForCropping(file: File): Bitmap = decodeUpright(file, ::fittingScale)

    /** The photo, upright and shrunk by what [scaleFor] says for its width and height. */
    fun decodeUpright(file: File, scaleFor: (Int, Int) -> Float): Bitmap = try {
        if (Build.VERSION.SDK_INT >= 28) {
            decodeWithImageDecoder(file, scaleFor)
        } else {
            decodeWithBitmapFactory(file, scaleFor)
        }
    } catch (error: Exception) {
        throw IOException("Couldn't read that photo.", error)
    }

    /**
     * The chosen square as a JPEG of at most 512 × 512. It is drawn anew, so nothing else from
     * the original file, such as its location, is kept.
     */
    fun squareJpeg(photo: Bitmap, square: PhotoCrop.Square): ByteArray {
        var image = Bitmap.createBitmap(photo, square.left, square.top, square.side, square.side)
        // In halves: scaling far down in one step looks jagged.
        while (image.width >= MAX_PIXELS * 2) {
            image = Bitmap.createScaledBitmap(image, image.width / 2, image.width / 2, true)
        }
        val side = min(image.width, MAX_PIXELS)
        image = Bitmap.createScaledBitmap(image, side, side, true)

        // JPEG has no transparency; without this, transparent parts turn black.
        val opaque = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        Canvas(opaque).apply {
            drawColor(Color.WHITE)
            drawBitmap(image, 0f, 0f, null)
        }
        for (quality in listOf(85, 70, 50)) {
            val output = ByteArrayOutputStream()
            if (!opaque.compress(Bitmap.CompressFormat.JPEG, quality, output)) break
            if (output.size() <= MAX_BYTES) return output.toByteArray()
        }
        throw IOException("Couldn't prepare that photo.")
    }

    private fun fittingScale(width: Int, height: Int): Float =
        minOf(1f, MAX_SHORT_SIDE / min(width, height), MAX_LONG_SIDE / max(width, height))

    /** Turns the photo upright by itself. */
    @RequiresApi(28)
    private fun decodeWithImageDecoder(file: File, scaleFor: (Int, Int) -> Float): Bitmap =
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
            val scale = scaleFor(info.size.width, info.size.height)
            decoder.setTargetSize(
                max(1, (info.size.width * scale).roundToInt()),
                max(1, (info.size.height * scale).roundToInt()),
            )
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
        }

    private fun decodeWithBitmapFactory(file: File, scaleFor: (Int, Int) -> Float): Bitmap {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) throw IOException("Not a photo")
        val wanted = scaleFor(bounds.outWidth, bounds.outHeight)
        var sample = 1
        while (1f / (sample * 2) >= wanted) sample *= 2
        val options = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredColorSpace = ColorSpace.get(ColorSpace.Named.SRGB)
        }
        val decoded = BitmapFactory.decodeFile(file.path, options) ?: throw IOException("Not a photo")
        val scale = scaleFor(decoded.width, decoded.height)
        val matrix = Matrix().apply {
            postScale(scale, scale)
            when (orientation(file)) {
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> postScale(-1f, 1f)
                ExifInterface.ORIENTATION_ROTATE_180 -> postRotate(180f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> postScale(1f, -1f)
                ExifInterface.ORIENTATION_TRANSPOSE -> { postRotate(90f); postScale(-1f, 1f) }
                ExifInterface.ORIENTATION_ROTATE_90 -> postRotate(90f)
                ExifInterface.ORIENTATION_TRANSVERSE -> { postRotate(-90f); postScale(-1f, 1f) }
                ExifInterface.ORIENTATION_ROTATE_270 -> postRotate(270f)
            }
        }
        return Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
    }

    private fun orientation(file: File): Int = try {
        ExifInterface(file.path)
            .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
    } catch (_: IOException) {
        ExifInterface.ORIENTATION_NORMAL
    }
}
