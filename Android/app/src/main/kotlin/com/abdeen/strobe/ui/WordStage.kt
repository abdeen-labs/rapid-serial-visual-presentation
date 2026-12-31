package com.abdeen.strobe.ui

import android.provider.Settings
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.abdeen.strobe.design.StrobeFonts
import com.abdeen.strobe.design.composeAnchorColor
import com.abdeen.strobe.design.composeTextColor
import com.abdeen.strobe.engine.ContextWords
import com.abdeen.strobe.engine.GuideLineStyle
import com.abdeen.strobe.engine.ReaderFont
import com.abdeen.strobe.engine.ReaderHighlightColor
import com.abdeen.strobe.engine.ReaderLimits
import com.abdeen.strobe.engine.ReaderTextTone
import com.abdeen.strobe.engine.WordOrp
import com.abdeen.strobe.engine.WordPopMath
import kotlin.math.roundToInt

/**
 * Displays a single RSVP word aligned on its ORP anchor letter.
 *
 * Key improvements over upstream iOS WordView:
 * - Measures the **single shaped AnnotatedString** via Compose TextMeasurer and
 *   TextLayoutResult.getBoundingBox(anchorCharStart), preserving kerning,
 *   ligatures, and Arabic cursive glyph joining.
 * - Full RTL handling for Arabic, Hebrew, Syriac, Thaana, etc. via WordOrp.
 * - Uses bounded LRU caching instead of clear-all eviction at 4,096 entries.
 */
@Composable
fun WordStage(
    word: String,
    wordTrigger: Int?,
    fontSizeSp: Int,
    readerFont: ReaderFont,
    textTone: ReaderTextTone,
    highlightColor: ReaderHighlightColor,
    guideLineStyle: GuideLineStyle,
    guideLineOpacity: Double,
    guideLineWidthDp: Double,
    wordPopEnabled: Boolean,
    isPlaying: Boolean,
    effectiveWpm: Int,
    wordIntervalSeconds: Double?,
    contextNeighbors: ContextWords.Neighbors? = null,
    contextIsRtl: Boolean = false,
    contextOpacityLevel: Double = 0.0,
    enclosingMarks: String = "",
    enclosingMarksSize: Double = 1.0,
    enclosingMarksOpacity: Double = ReaderTextTone.FADED_LEVEL,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val textMeasurer = rememberTextMeasurer()

    val reduceMotion = remember(context) {
        val scale = runCatching {
            Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
        }.getOrDefault(1f)
        scale == 0f
    }

    val parts = remember(word) { WordOrp.parts(word) }
    val textColor = textTone.composeTextColor()
    val anchorColor = textTone.composeAnchorColor(highlightColor)
    val fontFamily = remember(readerFont, fontSizeSp) { StrobeFonts.fontFamily(readerFont, fontSizeSp.toFloat()) }

    val popScale = remember { Animatable(1f) }
    LaunchedEffect(wordTrigger, wordPopEnabled, isPlaying, reduceMotion) {
        if (!wordPopEnabled || !isPlaying || reduceMotion || wordTrigger == null || word.isEmpty()) {
            popScale.snapTo(1f)
            return@LaunchedEffect
        }
        val durMs = (WordPopMath.durationSeconds(effectiveWpm, wordIntervalSeconds) * 1000.0).toInt().coerceAtLeast(30)
        val riseMs = (durMs * WordPopMath.RISE_FRACTION).toInt().coerceAtLeast(15)
        val settleMs = (durMs - riseMs).coerceAtLeast(15)
        popScale.snapTo(WordPopMath.START_SCALE)
        popScale.animateTo(WordPopMath.PEAK_SCALE, tween(riseMs, easing = FastOutSlowInEasing))
        popScale.animateTo(1f, tween(settleMs, easing = FastOutSlowInEasing))
    }

    val annotated: AnnotatedString = remember(word, parts, textColor, anchorColor) {
        buildAnnotatedString {
            append(word)
            if (word.isNotEmpty() && parts.anchorCharStart < parts.anchorCharEnd) {
                addStyle(
                    style = SpanStyle(
                        color = anchorColor,
                        // Only color for cursive Arabic/Syriac to avoid breaking glyph shaping.
                        fontWeight = if (parts.isCursiveJoining) FontWeight.Normal else FontWeight.Bold,
                    ),
                    start = parts.anchorCharStart,
                    end = parts.anchorCharEnd,
                )
            }
        }
    }

    val stageHeight = maxOf(120f, fontSizeSp * 2.3f).dp

    BoxWithConstraints(
        modifier = modifier
            .fillMaxWidth()
            .height(stageHeight)
            .semantics { contentDescription = word },
        contentAlignment = Alignment.Center,
    ) {
        val horizontalMarginPx = with(density) { 8.dp.toPx() }
        val availableWidthPx = (constraints.maxWidth.toFloat() - 2f * horizontalMarginPx).coerceAtLeast(1f)

        val baseStyle = TextStyle(
            color = textColor,
            fontFamily = fontFamily,
            fontSize = fontSizeSp.sp,
            textDirection = if (parts.isRtl) TextDirection.Rtl else TextDirection.Ltr,
        )

        // Single-run measurement on the shaped AnnotatedString.
        val layoutBase = if (word.isNotEmpty()) {
            textMeasurer.measure(text = annotated, style = baseStyle, maxLines = 1, softWrap = false)
        } else null

        val fittedFontSizeSp = if (layoutBase != null && layoutBase.size.width > 0) {
            val anchorBox = layoutBase.getBoundingBox(parts.anchorCharStart.coerceIn(0, (word.length - 1).coerceAtLeast(0)))
            val anchorCenter = (anchorBox.left + anchorBox.right) / 2f
            val neededHalf = maxOf(anchorCenter, layoutBase.size.width - anchorCenter).coerceAtLeast(1f)
            val availHalf = availableWidthPx / 2f
            val scale = if (neededHalf > availHalf) availHalf / neededHalf else 1f
            (fontSizeSp * scale).coerceAtLeast(12f)
        } else fontSizeSp.toFloat()

        val fittedStyle = baseStyle.copy(fontSize = fittedFontSizeSp.sp)
        val layoutFitted = if (word.isNotEmpty()) {
            if (fittedFontSizeSp == fontSizeSp.toFloat()) layoutBase
            else textMeasurer.measure(text = annotated, style = fittedStyle, maxLines = 1, softWrap = false)
        } else null

        val wordWidthPx = layoutFitted?.size?.width?.toFloat() ?: 0f
        val anchorBox = if (layoutFitted != null && word.isNotEmpty()) {
            layoutFitted.getBoundingBox(parts.anchorCharStart.coerceIn(0, word.lastIndex))
        } else null
        val anchorCenterPx = anchorBox?.let { (it.left + it.right) / 2f } ?: (wordWidthPx / 2f)

        val idealOffsetPx = (wordWidthPx / 2f) - anchorCenterPx
        val clampedOffsetPx = WordOrp.clampedAnchorOffset(idealOffsetPx, wordWidthPx, availableWidthPx)
        val popAnchorX = if (anchorBox != null) {
            WordPopMath.anchorFractionX(anchorBox.left, anchorBox.right, wordWidthPx)
        } else 0.5f

        // Guide line anchored at horizontal center
        if (guideLineOpacity > 0.0) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                val cx = size.width / 2f
                val cy = size.height / 2f
                val lineHalfH = with(density) { (fittedFontSizeSp.sp.toPx() * ReaderLimits.GUIDE_LINE_HEIGHT_RATIO) / 2f }
                val strokePx = with(density) { guideLineWidthDp.dp.toPx() }
                val color = anchorColor.copy(alpha = guideLineOpacity.toFloat().coerceIn(0f, 1f))
                when (guideLineStyle) {
                    GuideLineStyle.LINE -> {
                        drawLine(color, Offset(cx, cy - lineHalfH), Offset(cx, cy + lineHalfH), strokeWidth = strokePx)
                    }
                    GuideLineStyle.TICKS -> {
                        val wordHalfH = with(density) { fittedFontSizeSp.sp.toPx() * 0.62f }
                        drawLine(color, Offset(cx, cy - lineHalfH), Offset(cx, cy - wordHalfH), strokeWidth = strokePx)
                        drawLine(color, Offset(cx, cy + wordHalfH), Offset(cx, cy + lineHalfH), strokeWidth = strokePx)
                    }
                }
            }
        }

        // Opening quotation / parenthesis marks hovering above fixation line
        if (enclosingMarks.isNotEmpty()) {
            Text(
                text = enclosingMarks,
                color = textColor.copy(alpha = textTone.opacity(enclosingMarksOpacity)),
                fontFamily = fontFamily,
                fontSize = (fittedFontSizeSp * 0.42f * enclosingMarksSize.toFloat()).coerceIn(11f, 36f).sp,
                modifier = Modifier
                    .align(Alignment.Center)
                    .offset(y = -(fittedFontSizeSp * 0.85f).dp),
            )
        }

        // Previous & Next context words placed as non-shifting overlays
        if (contextNeighbors != null) {
            val gapPx = with(density) { (fittedFontSizeSp * 0.75f).sp.toPx() }
            val ctxOpacity = ContextWords.opacity(isPlaying, contextOpacityLevel, textTone)
            val leftWord = if (contextIsRtl) contextNeighbors.next else contextNeighbors.previous
            val rightWord = if (contextIsRtl) contextNeighbors.previous else contextNeighbors.next

            if (!leftWord.isNullOrEmpty()) {
                val leftW = textMeasurer.measure(leftWord, fittedStyle, maxLines = 1, softWrap = false).size.width
                val xOffset = (clampedOffsetPx - wordWidthPx / 2f - gapPx - leftW / 2f).roundToInt()
                Text(
                    text = leftWord,
                    style = fittedStyle.copy(color = textColor.copy(alpha = ctxOpacity)),
                    maxLines = 1,
                    softWrap = false,
                    overflow = TextOverflow.Clip,
                    modifier = Modifier.offset { IntOffset(xOffset, 0) },
                )
            }
            if (!rightWord.isNullOrEmpty()) {
                val rightW = textMeasurer.measure(rightWord, fittedStyle, maxLines = 1, softWrap = false).size.width
                val xOffset = (clampedOffsetPx + wordWidthPx / 2f + gapPx + rightW / 2f).roundToInt()
                Text(
                    text = rightWord,
                    style = fittedStyle.copy(color = textColor.copy(alpha = ctxOpacity)),
                    maxLines = 1,
                    softWrap = false,
                    overflow = TextOverflow.Clip,
                    modifier = Modifier.offset { IntOffset(xOffset, 0) },
                )
            }
        }

        // Main focal word scaled around its ORP anchor letter with zero layout shift
        if (word.isNotEmpty()) {
            Text(
                text = annotated,
                style = fittedStyle,
                maxLines = 1,
                softWrap = false,
                modifier = Modifier
                    .padding(horizontal = 8.dp)
                    .offset { IntOffset(clampedOffsetPx.roundToInt(), 0) }
                    .graphicsLayer {
                        val s = popScale.value
                        scaleX = s
                        scaleY = s
                        transformOrigin = TransformOrigin(popAnchorX, 0.5f)
                    },
            )
        }
    }
}
