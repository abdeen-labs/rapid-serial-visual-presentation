package com.abdeen.strobe.design

import androidx.compose.ui.graphics.Color
import java.util.UUID

/**
 * Deterministic book cloth palette & FNV-1a UUID hashing copied faithfully
 * from Strobe's CoverTone.swift so books get identical colors across platforms.
 */
data class CoverTone(val rgb: Int, val foilRgb: Int) {
    val background: Color get() = Color(0xFF000000L or (rgb.toLong() and 0xFFFFFFL))
    val foil: Color get() = Color(0xFF000000L or (foilRgb.toLong() and 0xFFFFFFL))

    val lit: Color get() = scaleHsb(rgb, satScale = 1.05f, briScale = 1.5f)
    val shaded: Color get() = scaleHsb(rgb, satScale = 1.12f, briScale = 0.82f)
    val glow: Color get() = scaleHsb(rgb, satScale = 1.15f, briScale = 1.6f, briCap = 0.4f)

    companion object {
        val Ink = Color(0xFFF4ECE1)
        val Ember = CoverTone(rgb = 0x4A1713, foilRgb = 0xF0B49C)
        val Slate = CoverTone(rgb = 0x2E343B, foilRgb = 0xC9D1D9)

        // Exact order preserved from Strobe iOS CoverTone.palette.
        val Palette: List<CoverTone> = listOf(
            CoverTone(0x4A1C2A, 0xE3B58C), // wine
            CoverTone(0x1C2B44, 0xD9C08A), // ink blue
            CoverTone(0x1E3B30, 0xD8BE82), // forest
            CoverTone(0x3D2344, 0xDDB4C4), // plum
            CoverTone(0x4B3424, 0xE6C48E), // tobacco
            CoverTone(0x16393D, 0xCFC9A0), // deep teal
            Slate,
            CoverTone(0x3F3D1E, 0xE0D08C), // olive
            CoverTone(0x221F40, 0xB9B6E8), // indigo
            CoverTone(0x4F2C1C, 0xEDB98A), // rust
            CoverTone(0x2A3A22, 0xD3CF92), // moss
            CoverTone(0x3A2A33, 0xDDBBAA), // mauve
        )

        fun forDocumentId(id: String): CoverTone {
            val h = fnv1aHash(id)
            val idx = ((h.toLong() and 0xFFFFFFFFL) % Palette.size.toLong()).toInt()
            return Palette[idx]
        }

        fun motifIndex(id: String): Int {
            val h = fnv1aHash(id)
            return (((h shr 8).toLong() and 0xFFFFFFFFL) % 8L).toInt()
        }

        private fun fnv1aHash(id: String): UInt {
            val bytes = runCatching {
                val u = UUID.fromString(id)
                ByteArray(16).also { out ->
                    var msb = u.mostSignificantBits
                    var lsb = u.leastSignificantBits
                    for (i in 7 downTo 0) { out[i] = (msb and 0xFF).toByte(); msb = msb ushr 8 }
                    for (i in 15 downTo 8) { out[i] = (lsb and 0xFF).toByte(); lsb = lsb ushr 8 }
                }
            }.getOrElse { id.toByteArray(Charsets.UTF_8) }

            var hash = 2_166_136_261u
            for (b in bytes) {
                hash = (hash xor b.toUByte().toUInt()) * 16_777_619u
            }
            return hash
        }

        private fun scaleHsb(rgb: Int, satScale: Float, briScale: Float, briCap: Float = 1f): Color {
            val r = (rgb ushr 16) and 0xFF
            val g = (rgb ushr 8) and 0xFF
            val b = rgb and 0xFF
            val hsv = FloatArray(3)
            android.graphics.Color.RGBToHSV(r, g, b, hsv)
            hsv[1] = (hsv[1] * satScale).coerceIn(0f, 1f)
            hsv[2] = (hsv[2] * briScale).coerceIn(0f, briCap)
            return Color(android.graphics.Color.HSVToColor(hsv))
        }
    }
}
