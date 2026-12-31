package com.abdeen.strobe.design

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import com.abdeen.strobe.engine.ReaderFont
import com.abdeen.strobe.engine.ReaderHighlightColor
import com.abdeen.strobe.engine.ReaderTextTone

object StrobeColors {
    val Background = Color(0xFF050505)
    val TrueBlack = Color(0xFF000000)
    val Surface = Color(0xFF121212)
    val ElevatedSurface = Color(0xFF1C1C1E)
    val Accent = Color(0xFFFF3B30) // Strobe Red
    val VoicedBlue = Color(0xFF0A84FF) // Read-aloud chart color matching iOS
    val TextPrimary = Color(0xFFFAFAFA)
    val TextSecondary = Color(0xFFA0A0A0)
    val Hairline = Color(0x26FFFFFF)
}

private val StrobeDarkScheme = darkColorScheme(
    primary = StrobeColors.Accent,
    onPrimary = Color.White,
    secondary = StrobeColors.VoicedBlue,
    onSecondary = Color.White,
    background = StrobeColors.Background,
    onBackground = StrobeColors.TextPrimary,
    surface = StrobeColors.Surface,
    onSurface = StrobeColors.TextPrimary,
    surfaceVariant = StrobeColors.ElevatedSurface,
    onSurfaceVariant = StrobeColors.TextSecondary,
    outline = Color(0x33FFFFFF),
)

@Composable
fun StrobeTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = StrobeDarkScheme,
        content = content,
    )
}

fun ReaderTextTone.composeTextColor(): Color = Color(0xFF000000L or (textRgb.toLong() and 0xFFFFFFL))

fun ReaderTextTone.composeAnchorColor(highlight: ReaderHighlightColor): Color =
    Color(0xFF000000L or (highlight.rgb(this).toLong() and 0xFFFFFFL))

fun ReaderTextTone.composeTextColorOnAnchor(highlight: ReaderHighlightColor): Color =
    if (highlight.prefersDarkText(this)) Color.Black else Color.White

@OptIn(ExperimentalTextApi::class)
object StrobeFonts {
    fun opticalSizeFor(sizeSp: Float): Float = (sizeSp * 4f).coerceIn(9f, 144f)

    fun frauncesDisplay(sizeSp: Float, weight: FontWeight = FontWeight.SemiBold): FontFamily =
        FontFamily(
            Font(
                resId = R.font.fraunces_variable,
                weight = weight,
                variationSettings = FontVariation.Settings(
                    FontVariation.weight(weight.weight),
                    FontVariation.opticalSizing(androidx.compose.ui.unit.TextUnit(opticalSizeFor(sizeSp), androidx.compose.ui.unit.TextUnitType.Sp)),
                    FontVariation.Setting("SOFT", 0f),
                    FontVariation.Setting("WONK", 0f),
                ),
            )
        )

    fun fontFamily(font: ReaderFont, sizeSp: Float = 40f): FontFamily = when (font) {
        ReaderFont.FRAUNCES -> FontFamily(
            Font(
                resId = R.font.fraunces_variable,
                weight = FontWeight.Normal,
                variationSettings = FontVariation.Settings(
                    FontVariation.weight(400),
                    FontVariation.Setting("SOFT", 0f),
                    FontVariation.Setting("WONK", 0f),
                ),
            ),
            Font(
                resId = R.font.fraunces_variable,
                weight = FontWeight.Bold,
                variationSettings = FontVariation.Settings(
                    FontVariation.weight(700),
                    FontVariation.Setting("SOFT", 0f),
                    FontVariation.Setting("WONK", 0f),
                ),
            ),
        )
        ReaderFont.INTER -> FontFamily(
            Font(R.font.inter_regular, FontWeight.Normal),
            Font(R.font.inter_bold, FontWeight.Bold),
        )
        ReaderFont.SPACE_GROTESK -> FontFamily(
            Font(
                resId = R.font.space_grotesk_variable,
                weight = FontWeight.Normal,
                variationSettings = FontVariation.Settings(FontVariation.weight(400)),
            ),
            Font(
                resId = R.font.space_grotesk_variable,
                weight = FontWeight.Bold,
                variationSettings = FontVariation.Settings(FontVariation.weight(700)),
            ),
        )
        ReaderFont.PT_SANS -> FontFamily(
            Font(R.font.pt_sans_regular, FontWeight.Normal),
            Font(R.font.pt_sans_bold, FontWeight.Bold),
        )
        ReaderFont.PT_SERIF -> FontFamily(
            Font(R.font.pt_serif_regular, FontWeight.Normal),
            Font(R.font.pt_serif_bold, FontWeight.Bold),
        )
        ReaderFont.PT_MONO -> FontFamily(
            Font(R.font.pt_mono_regular, FontWeight.Normal),
            Font(R.font.pt_mono_bold, FontWeight.Bold),
        )
        ReaderFont.JET_BRAINS_MONO -> FontFamily(
            Font(R.font.jetbrains_mono_regular, FontWeight.Normal),
            Font(R.font.jetbrains_mono_bold, FontWeight.Bold),
        )
    }
}
