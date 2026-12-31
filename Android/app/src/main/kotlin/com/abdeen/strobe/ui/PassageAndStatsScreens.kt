package com.abdeen.strobe.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.abdeen.strobe.design.ReaderBackdrop
import com.abdeen.strobe.design.StrobeColors
import com.abdeen.strobe.design.StrobeFonts
import com.abdeen.strobe.design.composeAnchorColor
import com.abdeen.strobe.design.composeTextColor
import com.abdeen.strobe.design.composeTextColorOnAnchor
import com.abdeen.strobe.engine.ReaderHighlightColor
import com.abdeen.strobe.engine.ReaderTextTone
import com.abdeen.strobe.engine.ReadingSessionSnapshot
import com.abdeen.strobe.engine.ReadingStatistics
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun PassageScreen(
    words: List<String>,
    currentWordIndex: Int,
    isRtl: Boolean,
    trueBlack: Boolean,
    textTone: ReaderTextTone,
    highlightColor: ReaderHighlightColor,
    onSelectWord: (Int) -> Unit,
    onBack: () -> Unit,
) {
    val chunkSize = 80
    val chunks = remember(words) {
        words.indices.chunked(chunkSize)
    }
    var query by remember { mutableStateOf("") }
    var matchCursor by remember { mutableStateOf(0) }
    val matches = remember(words, query) {
        if (query.length < 2) emptyList()
        else words.indices.filter { words[it].contains(query, ignoreCase = true) }
    }
    val listState = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val anchorColor = textTone.composeAnchorColor(highlightColor)
    val onAnchor = textTone.composeTextColorOnAnchor(highlightColor)

    LaunchedEffect(currentWordIndex) {
        val targetChunk = (currentWordIndex / chunkSize).coerceIn(0, (chunks.size - 1).coerceAtLeast(0))
        listState.scrollToItem(targetChunk)
    }

    Box(modifier = Modifier.fillMaxSize()) {
        ReaderBackdrop(trueBlack = trueBlack, modifier = Modifier.fillMaxSize())
        Scaffold(
            containerColor = Color.Transparent,
            topBar = {
                TopAppBar(
                    colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent),
                    navigationIcon = {
                        IconButton(onClick = onBack) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = StrobeColors.TextPrimary)
                        }
                    },
                    title = {
                        Text("Full Text", fontFamily = StrobeFonts.frauncesDisplay(20f), color = StrobeColors.TextPrimary)
                    },
                )
            },
        ) { padding ->
            Column(modifier = Modifier.fillMaxSize().padding(padding)) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    OutlinedTextField(
                        value = query,
                        onValueChange = { query = it; matchCursor = 0 },
                        placeholder = { Text("Search text") },
                        singleLine = true,
                        modifier = Modifier.weight(1f),
                    )
                    if (matches.isNotEmpty()) {
                        Spacer(Modifier.width(6.dp))
                        Text("${matchCursor + 1}/${matches.size}", color = StrobeColors.TextSecondary, fontSize = 12.sp)
                        IconButton(onClick = {
                            matchCursor = (matchCursor - 1 + matches.size) % matches.size
                            scope.launch { listState.scrollToItem(matches[matchCursor] / chunkSize) }
                        }) {
                            Icon(Icons.Default.KeyboardArrowUp, "Previous match", tint = StrobeColors.TextPrimary)
                        }
                        IconButton(onClick = {
                            matchCursor = (matchCursor + 1) % matches.size
                            scope.launch { listState.scrollToItem(matches[matchCursor] / chunkSize) }
                        }) {
                            Icon(Icons.Default.KeyboardArrowDown, "Next match", tint = StrobeColors.TextPrimary)
                        }
                    }
                }

                CompositionLocalProvider(
                    LocalLayoutDirection provides if (isRtl) LayoutDirection.Rtl else LayoutDirection.Ltr
                ) {
                    LazyColumn(
                        state = listState,
                        contentPadding = PaddingValues(16.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        itemsIndexed(chunks) { _, indices ->
                            FlowRow(
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                verticalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                for (idx in indices) {
                                    val w = words[idx]
                                    val isCurrent = idx == currentWordIndex
                                    val isMatch = query.length >= 2 && w.contains(query, ignoreCase = true)
                                    val bg = when {
                                        isCurrent -> anchorColor
                                        isMatch -> Color(0xFFFFD60A).copy(alpha = 0.35f)
                                        else -> Color.Transparent
                                    }
                                    val fg = if (isCurrent) onAnchor else textTone.composeTextColor()
                                    Text(
                                        text = w,
                                        color = fg,
                                        fontSize = 17.sp,
                                        fontWeight = if (isCurrent) FontWeight.Bold else FontWeight.Normal,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(4.dp))
                                            .background(bg)
                                            .clickable { onSelectWord(idx) }
                                            .padding(horizontal = 3.dp, vertical = 1.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StatisticsScreen(
    sessions: List<ReadingSessionSnapshot>,
    onBack: () -> Unit,
) {
    var period by remember { mutableStateOf(ReadingStatistics.Period.WEEK) }
    val stats = remember(sessions, period) { ReadingStatistics.compute(sessions, period) }

    Box(modifier = Modifier.fillMaxSize().background(StrobeColors.Background)) {
        Scaffold(
            containerColor = Color.Transparent,
            topBar = {
                TopAppBar(
                    colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent),
                    navigationIcon = {
                        IconButton(onClick = onBack) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = StrobeColors.TextPrimary)
                        }
                    },
                    title = {
                        Text("Statistics", fontFamily = StrobeFonts.frauncesDisplay(24f), fontSize = 24.sp, color = StrobeColors.TextPrimary)
                    },
                )
            },
        ) { padding ->
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
                    .padding(horizontal = 16.dp),
            ) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    ReadingStatistics.Period.entries.forEach { p ->
                        FilterChip(
                            selected = period == p,
                            onClick = { period = p },
                            label = { Text(p.title) },
                        )
                    }
                }
                Spacer(Modifier.height(16.dp))

                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    StatCard("Words Read", "${stats.total.words}", Modifier.weight(1f))
                    StatCard("Sessions", "${stats.sessionCount}", Modifier.weight(1f))
                }
                Spacer(Modifier.height(12.dp))
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    StatCard(
                        "Plain Speed",
                        stats.plain.wordsPerMinute?.let { "${it.toInt()} WPM" } ?: "—",
                        Modifier.weight(1f),
                        accent = StrobeColors.Accent,
                    )
                    StatCard(
                        "Read Aloud",
                        stats.voiced.wordsPerMinute?.let { "${it.toInt()} WPM" } ?: "—",
                        Modifier.weight(1f),
                        accent = StrobeColors.VoicedBlue,
                    )
                }

                Spacer(Modifier.height(20.dp))
                Text("Time Read (${period.phrase})", color = StrobeColors.TextSecondary, fontSize = 13.sp)
                Spacer(Modifier.height(10.dp))

                val maxSec = (stats.buckets.maxOfOrNull { it.total.seconds } ?: 60.0).coerceAtLeast(60.0)
                Canvas(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(180.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(StrobeColors.ElevatedSurface)
                        .padding(16.dp),
                ) {
                    val count = stats.buckets.size.coerceAtLeast(1)
                    val slotW = size.width / count
                    val barW = (slotW * 0.62f).coerceAtLeast(4f)
                    stats.buckets.forEachIndexed { idx, bucket ->
                        val plainH = ((bucket.plain.seconds / maxSec) * size.height).toFloat()
                        val voicedH = ((bucket.voiced.seconds / maxSec) * size.height).toFloat()
                        val x = idx * slotW + (slotW - barW) / 2f
                        if (plainH > 0f) {
                            drawRect(
                                color = StrobeColors.Accent,
                                topLeft = Offset(x, size.height - plainH),
                                size = Size(barW, plainH),
                            )
                        }
                        if (voicedH > 0f) {
                            drawRect(
                                color = StrobeColors.VoicedBlue,
                                topLeft = Offset(x, size.height - plainH - voicedH),
                                size = Size(barW, voicedH),
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun StatCard(label: String, value: String, modifier: Modifier = Modifier, accent: Color = StrobeColors.TextPrimary) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .background(StrobeColors.ElevatedSurface)
            .padding(14.dp),
    ) {
        Text(label, color = StrobeColors.TextSecondary, fontSize = 12.sp)
        Spacer(Modifier.height(6.dp))
        Text(value, color = accent, fontFamily = StrobeFonts.frauncesDisplay(22f), fontSize = 22.sp)
    }
}
