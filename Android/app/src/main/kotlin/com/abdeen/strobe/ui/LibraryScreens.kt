package com.abdeen.strobe.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.Book
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.abdeen.strobe.data.DocumentEntity
import com.abdeen.strobe.data.LibraryRepository
import com.abdeen.strobe.data.ReaderPreferences
import com.abdeen.strobe.design.AmbientBackdrop
import com.abdeen.strobe.design.CoverTone
import com.abdeen.strobe.design.DocumentCoverView
import com.abdeen.strobe.design.StrobeColors
import com.abdeen.strobe.design.StrobeFonts
import com.abdeen.strobe.engine.Chapter
import com.abdeen.strobe.engine.DocumentKind
import com.abdeen.strobe.engine.ReadingStatus
import com.abdeen.strobe.engine.ReadingTime
import com.abdeen.strobe.importing.LikelyDuplicates
import kotlinx.coroutines.delay

@Composable
fun WelcomeScreen(onContinue: () -> Unit) {
    val sampleWords = remember {
        listOf("Read", "more.", "Move", "less.", "Every", "word", "meets", "your", "eye", "right", "here.")
    }
    var idx by remember { mutableStateOf(0) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(320L)
            idx = (idx + 1) % sampleWords.size
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        AmbientBackdrop(tone = CoverTone.Ember, strength = 0.85f, modifier = Modifier.fillMaxSize())
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 28.dp, vertical = 48.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Column {
                Text(
                    text = "Strobe",
                    fontFamily = StrobeFonts.frauncesDisplay(40f),
                    fontSize = 40.sp,
                    color = StrobeColors.TextPrimary,
                )
                Spacer(Modifier.height(6.dp))
                Text(
                    text = "Read one word at a time, with NeuTTS Mini 1, Kokoro-82M, and KOReader Sync.",
                    color = StrobeColors.TextSecondary,
                    fontSize = 15.sp,
                    lineHeight = 22.sp,
                )
            }

            WordStage(
                word = sampleWords[idx],
                wordTrigger = idx,
                fontSizeSp = 44,
                readerFont = com.abdeen.strobe.engine.ReaderFont.FRAUNCES,
                textTone = com.abdeen.strobe.engine.ReaderTextTone.BRIGHT,
                highlightColor = com.abdeen.strobe.engine.ReaderHighlightColor.RED,
                guideLineStyle = com.abdeen.strobe.engine.GuideLineStyle.TICKS,
                guideLineOpacity = 0.22,
                guideLineWidthDp = 1.5,
                wordPopEnabled = false,
                isPlaying = true,
                effectiveWpm = 190,
                wordIntervalSeconds = 0.32,
            )

            Button(
                onClick = onContinue,
                colors = ButtonDefaults.buttonColors(containerColor = StrobeColors.Accent),
                shape = RoundedCornerShape(14.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp),
            ) {
                Text("Get Started", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun LibraryScreen(
    documents: List<DocumentEntity>,
    prefs: ReaderPreferences,
    library: LibraryRepository,
    importStatus: String?,
    duplicatePairs: List<LikelyDuplicates.CandidatePair>,
    onOpenDocument: (DocumentEntity, Int?) -> Unit,
    onOpenChapters: (DocumentEntity) -> Unit,
    onImportFiles: () -> Unit,
    onAddText: () -> Unit,
    onAddArticle: () -> Unit,
    onOpenSettings: () -> Unit,
    onOpenStats: () -> Unit,
    onRename: (DocumentEntity, String) -> Unit,
    onUpdateAuthor: (DocumentEntity, String?) -> Unit,
    onDelete: (DocumentEntity) -> Unit,
    onSyncDoc: (DocumentEntity) -> Unit,
    onKeepBothDuplicate: (LikelyDuplicates.CandidatePair) -> Unit,
) {
    var searchQuery by remember { mutableStateOf("") }
    var showSearch by remember { mutableStateOf(false) }
    var showAddMenu by remember { mutableStateOf(false) }
    var menuDoc by remember { mutableStateOf<DocumentEntity?>(null) }
    var renameDoc by remember { mutableStateOf<DocumentEntity?>(null) }
    var authorDoc by remember { mutableStateOf<DocumentEntity?>(null) }
    var deleteDoc by remember { mutableStateOf<DocumentEntity?>(null) }
    var showDuplicateSheet by remember { mutableStateOf(false) }

    val filtered = remember(documents, searchQuery) {
        if (searchQuery.isBlank()) documents
        else documents.filter {
            it.title.contains(searchQuery, ignoreCase = true) ||
                (it.author?.contains(searchQuery, ignoreCase = true) == true)
        }
    }
    val upNext = remember(documents) { library.upNextDocument(documents) }
    val backdropTone = upNext?.let { CoverTone.forDocumentId(it.id) } ?: CoverTone.Ember

    Box(modifier = Modifier.fillMaxSize()) {
        AmbientBackdrop(tone = backdropTone, strength = 0.65f, modifier = Modifier.fillMaxSize())

        Scaffold(
            containerColor = Color.Transparent,
            topBar = {
                TopAppBar(
                    colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent),
                    title = {
                        Text(
                            text = "Library",
                            fontFamily = StrobeFonts.frauncesDisplay(28f),
                            fontSize = 28.sp,
                            color = StrobeColors.TextPrimary,
                        )
                    },
                    actions = {
                        IconButton(onClick = { showSearch = !showSearch; if (!showSearch) searchQuery = "" }) {
                            Icon(Icons.Default.Search, contentDescription = "Search", tint = StrobeColors.TextPrimary)
                        }
                        IconButton(onClick = onOpenStats) {
                            Icon(Icons.Default.BarChart, contentDescription = "Statistics", tint = StrobeColors.TextPrimary)
                        }
                        IconButton(onClick = onOpenSettings) {
                            Icon(Icons.Default.Settings, contentDescription = "Settings", tint = StrobeColors.TextPrimary)
                        }
                        Box {
                            IconButton(onClick = { showAddMenu = true }) {
                                Icon(Icons.Default.Add, contentDescription = "Add", tint = StrobeColors.TextPrimary)
                            }
                            DropdownMenu(expanded = showAddMenu, onDismissRequest = { showAddMenu = false }) {
                                DropdownMenuItem(
                                    text = { Text("Import Files…") },
                                    leadingIcon = { Icon(Icons.Default.Book, null) },
                                    onClick = { showAddMenu = false; onImportFiles() },
                                )
                                DropdownMenuItem(
                                    text = { Text("New Text…") },
                                    leadingIcon = { Icon(Icons.Default.TextFields, null) },
                                    onClick = { showAddMenu = false; onAddText() },
                                )
                                DropdownMenuItem(
                                    text = { Text("Add Article…") },
                                    leadingIcon = { Icon(Icons.Default.Link, null) },
                                    onClick = { showAddMenu = false; onAddArticle() },
                                )
                            }
                        }
                    },
                )
            },
        ) { padding ->
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding),
            ) {
                if (showSearch) {
                    OutlinedTextField(
                        value = searchQuery,
                        onValueChange = { searchQuery = it },
                        placeholder = { Text("Search titles or authors") },
                        singleLine = true,
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 6.dp),
                    )
                }

                if (importStatus != null) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 6.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(StrobeColors.ElevatedSurface)
                            .padding(12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(importStatus, color = StrobeColors.TextPrimary, fontSize = 13.sp, modifier = Modifier.weight(1f))
                    }
                }

                if (documents.isEmpty()) {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(32.dp)) {
                            Text(
                                text = "Your shelf is empty",
                                fontFamily = StrobeFonts.frauncesDisplay(24f),
                                fontSize = 24.sp,
                                color = StrobeColors.TextPrimary,
                            )
                            Spacer(Modifier.height(10.dp))
                            Button(
                                onClick = onImportFiles,
                                colors = ButtonDefaults.buttonColors(containerColor = StrobeColors.Accent),
                            ) {
                                Text("Import PDF, EPUB, MD, or Text", color = Color.White)
                            }
                        }
                    }
                } else {
                    LazyVerticalGrid(
                        columns = GridCells.Adaptive(minSize = 148.dp),
                        contentPadding = PaddingValues(16.dp),
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        verticalArrangement = Arrangement.spacedBy(18.dp),
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        if (searchQuery.isBlank() && upNext != null && documents.size > 1) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                ContinueReadingCard(
                                    doc = upNext,
                                    library = library,
                                    onResume = { onOpenDocument(upNext, null) },
                                    onOpenChapters = { onOpenChapters(upNext) },
                                )
                            }
                        }

                        if (searchQuery.isBlank() && duplicatePairs.isNotEmpty()) {
                            item(span = { GridItemSpan(maxLineSpan) }) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(StrobeColors.ElevatedSurface)
                                        .clickable { showDuplicateSheet = true }
                                        .padding(14.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(
                                        "${duplicatePairs.size} likely duplicate${if (duplicatePairs.size == 1) "" else "s"} found",
                                        color = StrobeColors.TextPrimary,
                                        fontSize = 14.sp,
                                        modifier = Modifier.weight(1f),
                                    )
                                    Text("Review", color = StrobeColors.Accent, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                                }
                            }
                        }

                        items(filtered, key = { it.id }) { doc ->
                            Column(
                                modifier = Modifier.combinedClickable(
                                    onClick = {
                                        val chapters = library.decodeChapters(doc)
                                        if (chapters.isNotEmpty()) onOpenChapters(doc)
                                        else onOpenDocument(doc, null)
                                    },
                                    onLongClick = { menuDoc = doc },
                                ),
                            ) {
                                Box {
                                    DocumentCoverView(
                                        documentId = doc.id,
                                        title = doc.title,
                                        coverFile = library.coverFile(doc.id),
                                        coverFingerprint = doc.coverFingerprint,
                                        showTitleOnGenerated = doc.coverFingerprint == null,
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .aspectRatio(2f / 3f),
                                    )
                                    IconButton(
                                        onClick = { menuDoc = doc },
                                        modifier = Modifier.align(Alignment.TopEnd).size(32.dp),
                                    ) {
                                        Icon(Icons.Default.MoreVert, contentDescription = "Options", tint = Color.White.copy(alpha = 0.85f))
                                    }
                                }
                                Spacer(Modifier.height(6.dp))
                                Text(
                                    text = doc.title,
                                    color = StrobeColors.TextPrimary,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.Medium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                val kind = DocumentKind.fromFileName(doc.fileName).label
                                val pct = (doc.progress * 100).toInt().coerceIn(0, 100)
                                Text(
                                    text = if (pct > 0) "$kind · $pct%" else "$kind · ${doc.wordCount} words",
                                    color = StrobeColors.TextSecondary,
                                    fontSize = 11.sp,
                                    maxLines = 1,
                                )
                                Spacer(Modifier.height(4.dp))
                                LinearProgressIndicator(
                                    progress = { doc.progress.toFloat().coerceIn(0f, 1f) },
                                    color = StrobeColors.Accent,
                                    trackColor = Color.White.copy(alpha = 0.14f),
                                    modifier = Modifier.fillMaxWidth().height(3.dp).clip(RoundedCornerShape(2.dp)),
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    menuDoc?.let { doc ->
        AlertDialog(
            onDismissRequest = { menuDoc = null },
            containerColor = StrobeColors.ElevatedSurface,
            title = { Text(doc.title, color = StrobeColors.TextPrimary, maxLines = 2) },
            text = {
                Column {
                    TextButton(onClick = { menuDoc = null; onOpenDocument(doc, null) }) { Text("Open Reader", color = StrobeColors.TextPrimary) }
                    TextButton(onClick = { menuDoc = null; renameDoc = doc }) { Text("Rename", color = StrobeColors.TextPrimary) }
                    TextButton(onClick = { menuDoc = null; authorDoc = doc }) { Text("Edit Author", color = StrobeColors.TextPrimary) }
                    if (prefs.koReaderSyncEnabled) {
                        TextButton(onClick = { menuDoc = null; onSyncDoc(doc) }) { Text("Sync Progress Now", color = StrobeColors.TextPrimary) }
                    }
                    TextButton(onClick = { menuDoc = null; deleteDoc = doc }) { Text("Delete", color = StrobeColors.Accent) }
                }
            },
            confirmButton = { TextButton(onClick = { menuDoc = null }) { Text("Close") } },
        )
    }

    renameDoc?.let { doc ->
        var txt by remember(doc.id) { mutableStateOf(doc.title) }
        AlertDialog(
            onDismissRequest = { renameDoc = null },
            containerColor = StrobeColors.ElevatedSurface,
            title = { Text("Rename Document", color = StrobeColors.TextPrimary) },
            text = { OutlinedTextField(value = txt, onValueChange = { txt = it }, singleLine = true) },
            confirmButton = {
                TextButton(onClick = { if (txt.isNotBlank()) onRename(doc, txt); renameDoc = null }) { Text("Save") }
            },
            dismissButton = { TextButton(onClick = { renameDoc = null }) { Text("Cancel") } },
        )
    }

    authorDoc?.let { doc ->
        var txt by remember(doc.id) { mutableStateOf(doc.author.orEmpty()) }
        AlertDialog(
            onDismissRequest = { authorDoc = null },
            containerColor = StrobeColors.ElevatedSurface,
            title = { Text("Edit Author", color = StrobeColors.TextPrimary) },
            text = { OutlinedTextField(value = txt, onValueChange = { txt = it }, singleLine = true) },
            confirmButton = {
                TextButton(onClick = { onUpdateAuthor(doc, txt); authorDoc = null }) { Text("Save") }
            },
            dismissButton = { TextButton(onClick = { authorDoc = null }) { Text("Cancel") } },
        )
    }

    deleteDoc?.let { doc ->
        AlertDialog(
            onDismissRequest = { deleteDoc = null },
            containerColor = StrobeColors.ElevatedSurface,
            title = { Text("Delete \"${doc.title}\"?", color = StrobeColors.TextPrimary) },
            confirmButton = {
                TextButton(onClick = { onDelete(doc); deleteDoc = null }) { Text("Delete", color = StrobeColors.Accent) }
            },
            dismissButton = { TextButton(onClick = { deleteDoc = null }) { Text("Cancel") } },
        )
    }

    if (showDuplicateSheet && duplicatePairs.isNotEmpty()) {
        val pair = duplicatePairs.first()
        val a = documents.firstOrNull { it.id == pair.firstId }
        val b = documents.firstOrNull { it.id == pair.secondId }
        if (a != null && b != null) {
            AlertDialog(
                onDismissRequest = { showDuplicateSheet = false },
                containerColor = StrobeColors.ElevatedSurface,
                title = { Text("Likely Duplicate", color = StrobeColors.TextPrimary) },
                text = {
                    Text(
                        "\"${a.title}\" (${a.wordCount} words) and \"${b.title}\" (${b.wordCount} words) look like copies.",
                        color = StrobeColors.TextSecondary,
                    )
                },
                confirmButton = {
                    TextButton(onClick = { onKeepBothDuplicate(pair); showDuplicateSheet = false }) { Text("Keep Both") }
                },
                dismissButton = {
                    TextButton(onClick = { onDelete(b); showDuplicateSheet = false }) { Text("Delete Second", color = StrobeColors.Accent) }
                },
            )
        }
    }
}

@Composable
private fun ContinueReadingCard(
    doc: DocumentEntity,
    library: LibraryRepository,
    onResume: () -> Unit,
    onOpenChapters: () -> Unit,
) {
    var preview by remember(doc.id, doc.currentWordIndex) { mutableStateOf("") }
    LaunchedEffect(doc.id, doc.currentWordIndex) {
        preview = library.resumePreview(doc)
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 4.dp)
            .clickable { onResume() },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        DocumentCoverView(
            documentId = doc.id,
            title = doc.title,
            coverFile = library.coverFile(doc.id),
            coverFingerprint = doc.coverFingerprint,
            showTitleOnGenerated = doc.coverFingerprint == null,
            modifier = Modifier
                .width(104.dp)
                .aspectRatio(2f / 3f),
        )
        Spacer(Modifier.width(16.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = ReadingStatus.of(doc.progress, doc.lastReadEpochMs).label.uppercase(),
                color = StrobeColors.Accent,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
            )
            Spacer(Modifier.height(4.dp))
            Text(
                text = doc.title,
                fontFamily = StrobeFonts.frauncesDisplay(22f),
                fontSize = 22.sp,
                color = StrobeColors.TextPrimary,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (preview.isNotBlank()) {
                Spacer(Modifier.height(6.dp))
                Text(
                    text = preview,
                    color = StrobeColors.TextSecondary,
                    fontSize = 13.sp,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Spacer(Modifier.height(8.dp))
            val remaining = (doc.wordCount - doc.currentWordIndex).coerceAtLeast(0)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Button(
                    onClick = onResume,
                    colors = ButtonDefaults.buttonColors(containerColor = StrobeColors.Accent),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 6.dp),
                    shape = RoundedCornerShape(10.dp),
                ) {
                    Icon(Icons.Default.PlayArrow, null, tint = Color.White, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("Resume", color = Color.White, fontSize = 13.sp)
                }
                Spacer(Modifier.width(10.dp))
                Text(
                    ReadingTime.formatted(remaining, doc.wordsPerMinute),
                    color = StrobeColors.TextSecondary,
                    fontSize = 12.sp,
                    modifier = Modifier.clickable { onOpenChapters() },
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChapterListScreen(
    doc: DocumentEntity,
    chapters: List<Chapter>,
    library: LibraryRepository,
    onBack: () -> Unit,
    onStartReading: (Int?) -> Unit,
) {
    val config = LocalConfiguration.current
    val isWide = config.screenWidthDp >= 600
    val tone = CoverTone.forDocumentId(doc.id)

    Box(modifier = Modifier.fillMaxSize()) {
        AmbientBackdrop(tone = tone, strength = 0.72f, modifier = Modifier.fillMaxSize())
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
                    title = {},
                )
            },
        ) { padding ->
            val header: @Composable () -> Unit = {
                Column(modifier = Modifier.padding(16.dp)) {
                    DocumentCoverView(
                        documentId = doc.id,
                        title = doc.title,
                        coverFile = library.coverFile(doc.id),
                        coverFingerprint = doc.coverFingerprint,
                        showTitleOnGenerated = doc.coverFingerprint == null,
                        modifier = Modifier.width(148.dp).aspectRatio(2f / 3f),
                    )
                    Spacer(Modifier.height(14.dp))
                    Text(
                        text = doc.title,
                        fontFamily = StrobeFonts.frauncesDisplay(28f),
                        fontSize = 28.sp,
                        color = StrobeColors.TextPrimary,
                    )
                    doc.author?.let {
                        Text(it, color = StrobeColors.TextSecondary, fontSize = 15.sp, modifier = Modifier.padding(top = 4.dp))
                    }
                    Spacer(Modifier.height(12.dp))
                    LinearProgressIndicator(
                        progress = { doc.progress.toFloat().coerceIn(0f, 1f) },
                        color = StrobeColors.Accent,
                        trackColor = Color.White.copy(alpha = 0.14f),
                        modifier = Modifier.fillMaxWidth().height(4.dp).clip(RoundedCornerShape(2.dp)),
                    )
                    Spacer(Modifier.height(12.dp))
                    val actionLabel = when {
                        doc.progress >= 1.0 -> "Read Again"
                        doc.currentWordIndex > 0 -> "Resume"
                        else -> "Start Reading"
                    }
                    Button(
                        onClick = { onStartReading(if (doc.progress >= 1.0) 0 else null) },
                        colors = ButtonDefaults.buttonColors(containerColor = StrobeColors.Accent),
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.fillMaxWidth().height(48.dp),
                    ) {
                        Text(actionLabel, color = Color.White, fontWeight = FontWeight.SemiBold)
                    }
                }
            }

            val chapterList: @Composable (Modifier) -> Unit = { listMod ->
                LazyColumn(modifier = listMod, contentPadding = PaddingValues(16.dp)) {
                    itemsIndexed(chapters) { idx, ch ->
                        val nextIdx = chapters.getOrNull(idx + 1)?.wordIndex ?: doc.wordCount
                        val len = (nextIdx - ch.wordIndex).coerceAtLeast(0)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onStartReading(ch.wordIndex) }
                                .padding(vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                ch.title,
                                color = StrobeColors.TextPrimary,
                                fontSize = 15.sp,
                                modifier = Modifier.weight(1f),
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Spacer(Modifier.width(12.dp))
                            Text(
                                ReadingTime.formatted(len, doc.wordsPerMinute),
                                color = StrobeColors.TextSecondary,
                                fontSize = 12.sp,
                            )
                        }
                    }
                }
            }

            if (isWide) {
                Row(modifier = Modifier.fillMaxSize().padding(padding)) {
                    Box(modifier = Modifier.weight(0.42f)) { header() }
                    chapterList(Modifier.weight(0.58f).fillMaxSize())
                }
            } else {
                LazyColumn(modifier = Modifier.fillMaxSize().padding(padding)) {
                    item { header() }
                    itemsIndexed(chapters) { idx, ch ->
                        val nextIdx = chapters.getOrNull(idx + 1)?.wordIndex ?: doc.wordCount
                        val len = (nextIdx - ch.wordIndex).coerceAtLeast(0)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onStartReading(ch.wordIndex) }
                                .padding(horizontal = 16.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(ch.title, color = StrobeColors.TextPrimary, fontSize = 15.sp, modifier = Modifier.weight(1f))
                            Spacer(Modifier.width(12.dp))
                            Text(ReadingTime.formatted(len, doc.wordsPerMinute), color = StrobeColors.TextSecondary, fontSize = 12.sp)
                        }
                    }
                }
            }
        }
    }
}
