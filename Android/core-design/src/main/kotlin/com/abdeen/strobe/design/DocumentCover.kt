package com.abdeen.strobe.design

import android.graphics.BitmapFactory
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.cos
import kotlin.math.sin

@Composable
fun AmbientBackdrop(
    tone: CoverTone,
    strength: Float = 0.72f,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier.background(
            Brush.verticalGradient(
                0f to tone.glow.copy(alpha = strength),
                0.42f to tone.glow.copy(alpha = strength * 0.28f),
                0.85f to StrobeColors.Background,
                1f to StrobeColors.Background,
            )
        )
    )
}

@Composable
fun ReaderBackdrop(
    trueBlack: Boolean,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier.background(if (trueBlack) StrobeColors.TrueBlack else StrobeColors.Background)
    )
}

@Composable
fun DocumentCoverView(
    documentId: String,
    title: String,
    coverFile: File?,
    coverFingerprint: String?,
    modifier: Modifier = Modifier,
    cornerRadius: Dp = 10.dp,
    showTitleOnGenerated: Boolean = true,
) {
    val tone = CoverTone.forDocumentId(documentId)
    val motif = CoverTone.motifIndex(documentId)
    val shape = RoundedCornerShape(cornerRadius)

    val bitmap = produceState<ImageBitmap?>(initialValue = null, coverFile, coverFingerprint) {
        value = if (coverFile != null && coverFile.exists() && coverFingerprint != null) {
            withContext(Dispatchers.IO) {
                runCatching {
                    BitmapFactory.decodeFile(coverFile.absolutePath)?.asImageBitmap()
                }.getOrNull()
            }
        } else null
    }.value

    Box(
        modifier = modifier
            .clip(shape)
            .background(
                Brush.linearGradient(
                    colors = listOf(tone.lit, tone.background, tone.shaded),
                )
            )
            .border(0.75.dp, Color.White.copy(alpha = 0.14f), shape)
    ) {
        if (bitmap != null) {
            Image(
                bitmap = bitmap,
                contentDescription = title,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            // Subtle foil-stamped geometric motif unique to each document
            Canvas(modifier = Modifier.fillMaxSize()) {
                val stroke = Stroke(width = 1.2f * density)
                val foil = tone.foil.copy(alpha = 0.24f)
                val w = size.width
                val h = size.height
                when (motif % 4) {
                    0 -> {
                        val r = minOf(w, h) * 0.28f
                        drawCircle(foil, r, Offset(w * 0.5f, h * 0.65f), style = stroke)
                        drawCircle(foil, r * 0.65f, Offset(w * 0.5f, h * 0.65f), style = stroke)
                    }
                    1 -> {
                        for (k in 0 until 5) {
                            val y = h * (0.58f + k * 0.06f)
                            drawLine(foil, Offset(w * 0.18f, y), Offset(w * 0.82f, y), strokeWidth = stroke.width)
                        }
                    }
                    2 -> {
                        val cx = w * 0.5f
                        val cy = h * 0.66f
                        val r = minOf(w, h) * 0.24f
                        for (i in 0 until 6) {
                            val a = Math.toRadians(i * 60.0)
                            drawLine(
                                foil,
                                Offset(cx, cy),
                                Offset(cx + (cos(a) * r).toFloat(), cy + (sin(a) * r).toFloat()),
                                strokeWidth = stroke.width,
                            )
                        }
                        drawCircle(foil, r, Offset(cx, cy), style = stroke)
                    }
                    else -> {
                        val inset = minOf(w, h) * 0.12f
                        drawRect(
                            color = foil,
                            topLeft = Offset(inset, inset),
                            size = androidx.compose.ui.geometry.Size(w - inset * 2, h - inset * 2),
                            style = stroke,
                        )
                    }
                }
                // Spine crease highlight along leading edge
                drawRect(
                    brush = Brush.horizontalGradient(
                        0f to Color.Black.copy(alpha = 0.35f),
                        0.06f to Color.White.copy(alpha = 0.10f),
                        0.11f to Color.Transparent,
                    ),
                    size = androidx.compose.ui.geometry.Size(w * 0.12f, h),
                )
            }

            if (showTitleOnGenerated) {
                Text(
                    text = title,
                    color = CoverTone.Ink,
                    fontFamily = StrobeFonts.frauncesDisplay(18f, FontWeight.SemiBold),
                    fontSize = 16.sp,
                    lineHeight = 19.sp,
                    maxLines = 4,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(start = 12.dp, end = 12.dp, top = 14.dp),
                )
            }
        }
    }
}
