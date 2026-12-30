package com.abdeen.strobe.importing

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import java.io.ByteArrayOutputStream
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Downscales and validates book covers (JPEG within 600x900 px) and decides whether
 * a PDF's first page looks like a cover rather than a page of text.
 */
object CoverImage {
    const val MAX_WIDTH = 600
    const val MAX_HEIGHT = 900
    const val MAX_INPUT_BYTES = 40 * 1024 * 1024
    const val MAX_STORABLE_BYTES = 2 * 1024 * 1024
    const val MAX_COVER_WORDS = 80
    private const val MAX_PAPER_FRACTION = 0.72

    fun encodeJpeg(bytes: ByteArray): ByteArray? {
        if (bytes.isEmpty() || bytes.size > MAX_INPUT_BYTES) return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        if (bounds.outWidth.toLong() * bounds.outHeight.toLong() > 40_000_000L) return null

        var sample = 1
        while (bounds.outWidth / (sample * 2) >= MAX_WIDTH && bounds.outHeight / (sample * 2) >= MAX_HEIGHT) {
            sample *= 2
        }
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts) ?: return null
        return try {
            val scaled = scaleToFit(decoded, MAX_WIDTH, MAX_HEIGHT, enlarge = false)
            val result = compressJpeg(scaled)
            if (scaled !== decoded) scaled.recycle()
            result
        } finally {
            decoded.recycle()
        }
    }

    fun compressJpeg(bitmap: Bitmap, quality: Int = 84): ByteArray? {
        val out = ByteArrayOutputStream()
        if (!bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)) return null
        val bytes = out.toByteArray()
        return if (bytes.size <= MAX_STORABLE_BYTES) bytes else null
    }

    fun scaleToFit(src: Bitmap, maxW: Int, maxH: Int, enlarge: Boolean): Bitmap {
        val scale = min(maxW.toFloat() / src.width, maxH.toFloat() / src.height)
        val clamped = if (enlarge) scale else min(1f, scale)
        val targetW = max(1, (src.width * clamped).roundToInt())
        val targetH = max(1, (src.height * clamped).roundToInt())
        if (targetW == src.width && targetH == src.height) return src
        return Bitmap.createScaledBitmap(src, targetW, targetH, true)
    }

    /** Heuristic: reject plain white text pages; keep full-bleed / illustrated covers. */
    fun looksLikeCover(bitmap: Bitmap, wordCount: Int): Boolean {
        if (wordCount > MAX_COVER_WORDS) return false
        val thumb = Bitmap.createScaledBitmap(bitmap, 48, 72, true)
        return try {
            var paperPixels = 0
            val total = thumb.width * thumb.height
            for (y in 0 until thumb.height) {
                for (x in 0 until thumb.width) {
                    val p = thumb.getPixel(x, y)
                    val r = Color.red(p)
                    val g = Color.green(p)
                    val b = Color.blue(p)
                    val maxCh = max(r, max(g, b))
                    val minCh = min(r, min(g, b))
                    val isLight = (r * 0.299 + g * 0.587 + b * 0.114) > 220.0
                    val isColorless = abs(maxCh - minCh) < 22
                    if (isLight && isColorless) paperPixels++
                }
            }
            (paperPixels.toDouble() / total.toDouble()) <= MAX_PAPER_FRACTION
        } finally {
            if (thumb !== bitmap) thumb.recycle()
        }
    }
}
