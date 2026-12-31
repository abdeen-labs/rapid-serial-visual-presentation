package com.abdeen.strobe

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.glance.appwidget.updateAll
import com.abdeen.strobe.data.DocumentEntity
import com.abdeen.strobe.data.ReaderPreferences
import com.abdeen.strobe.design.StrobeTheme
import com.abdeen.strobe.importing.DocumentImportPipeline
import com.abdeen.strobe.importing.LikelyDuplicates
import com.abdeen.strobe.sync.KoReaderCredentials
import com.abdeen.strobe.sync.KoReaderSyncClient
import com.abdeen.strobe.sync.LibraryBackupManager
import com.abdeen.strobe.ui.AddArticleScreen
import com.abdeen.strobe.ui.ChapterListScreen
import com.abdeen.strobe.ui.LibraryScreen
import com.abdeen.strobe.ui.PassageScreen
import com.abdeen.strobe.ui.ReaderScreen
import com.abdeen.strobe.ui.SettingsScreen
import com.abdeen.strobe.ui.StatisticsScreen
import com.abdeen.strobe.ui.TextInputScreen
import com.abdeen.strobe.ui.WelcomeScreen
import com.abdeen.strobe.widget.ContinueReadingWidget
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private sealed interface AppRoute {
    data object Library : AppRoute
    data class Chapters(val docId: String) : AppRoute
    data class Reader(val docId: String, val startIndex: Int? = null) : AppRoute
    data class Passage(
        val docId: String,
        val words: List<String>,
        val currentIndex: Int,
        val isRtl: Boolean,
        val onSelect: (Int) -> Unit,
    ) : AppRoute
    data object Settings : AppRoute
    data object Statistics : AppRoute
    data object NewText : AppRoute
    data object AddArticle : AppRoute
}

class MainActivity : ComponentActivity() {
    private var incomingIntentState = mutableStateOf<Intent?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        incomingIntentState.value = intent
        val container = (application as StrobeApplication).container

        setContent {
            StrobeTheme {
                StrobeRoot(
                    container = container,
                    incomingIntent = incomingIntentState.value,
                    onConsumeIntent = { incomingIntentState.value = null },
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        incomingIntentState.value = intent
    }
}

@Composable
private fun StrobeRoot(
    container: AppContainer,
    incomingIntent: Intent?,
    onConsumeIntent: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    // Nothing shows until both have loaded: their defaults would flash the welcome and lose a launch link
    val loadedPrefs by container.settings.preferences.collectAsState(initial = null as ReaderPreferences?)
    val loadedDocs by container.library.documents.collectAsState(initial = null as List<DocumentEntity>?)
    val prefs = loadedPrefs ?: return
    val docs = loadedDocs ?: return
    val sessions by container.library.sessions.collectAsState(initial = emptyList())
    val context = androidx.compose.ui.platform.LocalContext.current

    var route by remember { mutableStateOf<AppRoute>(AppRoute.Library) }
    var previousRouteBeforeSettings by remember { mutableStateOf<AppRoute>(AppRoute.Library) }
    var importStatus by remember { mutableStateOf<String?>(null) }
    var articleStatus by remember { mutableStateOf<String?>(null) }
    var pendingNeuTtsFileName by remember { mutableStateOf<String?>(null) }

    fun refreshWidget() {
        scope.launch {
            runCatching { ContinueReadingWidget().updateAll(context) }
        }
    }

    fun importUris(uris: List<Uri>) {
        if (uris.isEmpty()) return
        scope.launch {
            val failures = ArrayList<String>()
            var lastDoc: DocumentEntity? = null
            uris.forEachIndexed { idx, uri ->
                importStatus = "Importing ${idx + 1} of ${uris.size}…"
                runCatching {
                    val (fileName, result) = DocumentImportPipeline.importUri(context, uri, prefs.textCleaningLevel)
                    val title = DocumentImportPipeline.resolveTitle(result.title, fileName)
                    lastDoc = container.library.insertDocument(
                        title = title,
                        fileName = fileName,
                        author = result.author,
                        words = result.words,
                        complexityScores = result.complexityScores,
                        blockEnds = result.blockEnds,
                        chapters = result.chapters,
                        coverJpeg = result.coverJpeg,
                        wordsPerMinute = prefs.defaultWpm,
                        languageHint = result.languageHint,
                    )
                }.onFailure { err ->
                    failures.add(err.message ?: "Import failed")
                }
            }
            importStatus = if (failures.isNotEmpty()) failures.joinToString("\n") else null
            refreshWidget()
            if (uris.size == 1 && lastDoc != null) {
                route = AppRoute.Reader(lastDoc!!.id)
            }
        }
    }

    val openDocsLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris -> importUris(uris) }

    val exportBackupLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("application/json"),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                val json = LibraryBackupManager.exportJson(container.library)
                context.contentResolver.openOutputStream(uri)?.use { it.write(json.toByteArray(Charsets.UTF_8)) }
                importStatus = "Backup exported"
            }
        }
    }

    val importBackupLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            scope.launch {
                val raw = context.contentResolver.openInputStream(uri)?.bufferedReader()?.use { it.readText() }.orEmpty()
                val updated = runCatching { LibraryBackupManager.importProgressJson(container.library, raw) }.getOrDefault(0)
                importStatus = "Restored progress for $updated document(s)"
                refreshWidget()
            }
        }
    }

    val importNeuTtsLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        val name = pendingNeuTtsFileName
        pendingNeuTtsFileName = null
        if (uri != null && name != null) {
            scope.launch {
                runCatching { container.ttsModels.importNeuTtsFile(uri, name) }
                    .onFailure { importStatus = it.message }
            }
        }
    }

    // Handle deep links, Open With, and Share Sheet intents
    LaunchedEffect(incomingIntent, docs.size) {
        val intent = incomingIntent ?: return@LaunchedEffect
        when (intent.action) {
            Intent.ACTION_VIEW -> {
                val data = intent.data ?: return@LaunchedEffect
                when (data.scheme) {
                    "strobe" -> {
                        when (data.host) {
                            "read" -> data.getQueryParameter("document")?.let { route = AppRoute.Reader(it) }
                            "continue" -> container.library.upNextDocument(docs)?.let { route = AppRoute.Reader(it.id) }
                            "new" -> route = AppRoute.NewText
                            else -> route = AppRoute.Library
                        }
                    }
                    "content", "file" -> importUris(listOf(data))
                }
            }
            Intent.ACTION_SEND -> {
                val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
                @Suppress("DEPRECATION")
                val streamUri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                when {
                    streamUri != null -> importUris(listOf(streamUri))
                    !sharedText.isNullOrBlank() -> {
                        val maybeUrl = Regex("""^https?://\S+$""", RegexOption.IGNORE_CASE).find(sharedText.trim())?.value
                        if (maybeUrl != null) {
                            scope.launch {
                                importStatus = "Fetching shared article…"
                                runCatching {
                                    val (url, res) = DocumentImportPipeline.importArticleUrl(maybeUrl, prefs.textCleaningLevel)
                                    val inserted = container.library.insertDocument(
                                        title = DocumentImportPipeline.resolveTitle(res.title, url),
                                        fileName = url,
                                        author = res.author,
                                        words = res.words,
                                        complexityScores = res.complexityScores,
                                        blockEnds = res.blockEnds,
                                        chapters = res.chapters,
                                        wordsPerMinute = prefs.defaultWpm,
                                        languageHint = res.languageHint,
                                    )
                                    route = AppRoute.Reader(inserted.id)
                                    importStatus = null
                                }.onFailure { importStatus = it.message }
                                refreshWidget()
                            }
                        } else {
                            scope.launch {
                                val res = DocumentImportPipeline.importPlainText(sharedText, cleaningLevel = prefs.textCleaningLevel)
                                val inserted = container.library.insertDocument(
                                    title = "Shared Text",
                                    fileName = "Shared Text",
                                    words = res.words,
                                    complexityScores = res.complexityScores,
                                    blockEnds = res.blockEnds,
                                    wordsPerMinute = prefs.defaultWpm,
                                    languageHint = res.languageHint,
                                )
                                route = AppRoute.Reader(inserted.id)
                                refreshWidget()
                            }
                        }
                    }
                }
            }
        }
        onConsumeIntent()
    }

    if (!prefs.hasSeenTutorial && docs.isEmpty()) {
        WelcomeScreen(
            onContinue = {
                scope.launch { container.settings.update { it.copy(hasSeenTutorial = true) } }
            },
        )
        return
    }

    val duplicatePairs = remember(docs, prefs.keptLikelyDuplicatePairs) {
        LikelyDuplicates.find(
            docs.map { LikelyDuplicates.DocMeta(it.id, it.title, it.fileName, it.wordCount) },
            prefs.keptLikelyDuplicatePairs,
        )
    }

    fun syncDocument(doc: DocumentEntity, localIndex: Int) {
        if (!prefs.koReaderSyncEnabled || doc.koReaderDigest.isBlank()) return
        val creds = KoReaderCredentials(prefs.koReaderServerUrl, prefs.koReaderUsername, prefs.koReaderPasswordMd5)
        scope.launch {
            val remote = container.koReaderSync.pullProgress(creds, doc.koReaderDigest).getOrNull()
            val remoteIdx = remote?.let { KoReaderSyncClient.resolveWordIndex(it, doc.wordCount) } ?: -1
            if (remoteIdx > localIndex) {
                container.library.recordPosition(
                    id = doc.id,
                    currentIndex = remoteIdx,
                    furthestIndex = maxOf(doc.furthestWordIndex, remoteIdx),
                    wordsPerMinute = doc.wordsPerMinute,
                    touchLastRead = true,
                )
            } else {
                container.koReaderSync.pushProgress(creds, doc.koReaderDigest, localIndex, doc.wordCount)
            }
        }
    }

    fun goBack() {
        route = when (val r = route) {
            AppRoute.Settings -> previousRouteBeforeSettings
            is AppRoute.Passage -> AppRoute.Reader(r.docId, r.currentIndex)
            else -> AppRoute.Library
        }
        refreshWidget()
    }
    BackHandler(enabled = route != AppRoute.Library) { goBack() }

    when (val r = route) {
        AppRoute.Library -> LibraryScreen(
            documents = docs,
            prefs = prefs,
            library = container.library,
            importStatus = importStatus,
            duplicatePairs = duplicatePairs,
            onOpenDocument = { d, startIdx -> route = AppRoute.Reader(d.id, startIdx) },
            onOpenChapters = { d -> route = AppRoute.Chapters(d.id) },
            onImportFiles = {
                openDocsLauncher.launch(
                    arrayOf(
                        "application/pdf",
                        "application/epub+zip",
                        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                        "application/rtf",
                        "text/*",
                    )
                )
            },
            onAddText = { route = AppRoute.NewText },
            onAddArticle = { articleStatus = null; route = AppRoute.AddArticle },
            onOpenSettings = { previousRouteBeforeSettings = AppRoute.Library; route = AppRoute.Settings },
            onOpenStats = { route = AppRoute.Statistics },
            onRename = { d, name -> scope.launch { container.library.renameDocument(d.id, name) } },
            onUpdateAuthor = { d, author -> scope.launch { container.library.updateAuthor(d.id, author) } },
            onDelete = { d -> scope.launch { container.library.deleteDocument(d.id); refreshWidget() } },
            onSyncDoc = { d -> syncDocument(d, d.currentWordIndex) },
            onKeepBothDuplicate = { pair ->
                scope.launch {
                    container.settings.update { it.copy(keptLikelyDuplicatePairs = it.keptLikelyDuplicatePairs + pair.key) }
                }
            },
        )

        is AppRoute.Chapters -> {
            val doc = docs.firstOrNull { it.id == r.docId }
            if (doc == null) {
                route = AppRoute.Library
            } else {
                ChapterListScreen(
                    doc = doc,
                    chapters = container.library.decodeChapters(doc),
                    library = container.library,
                    onBack = { route = AppRoute.Library },
                    onStartReading = { startIdx -> route = AppRoute.Reader(doc.id, startIdx) },
                )
            }
        }

        is AppRoute.Reader -> {
            val doc = docs.firstOrNull { it.id == r.docId }
            if (doc == null) {
                // One just imported reaches the list a moment after its reader opens
                LaunchedEffect(r.docId) {
                    delay(2000L)
                    route = AppRoute.Library
                }
            } else {
                ReaderScreen(
                    doc = doc,
                    initialWordIndex = r.startIndex,
                    prefs = prefs,
                    library = container.library,
                    settingsRepo = container.settings,
                    ttsModels = container.ttsModels,
                    saveScope = container.saveScope,
                    onClose = { refreshWidget(); route = AppRoute.Library },
                    // Back at the saved place, not where this reader was opened
                    onOpenSettings = { previousRouteBeforeSettings = AppRoute.Reader(doc.id); route = AppRoute.Settings },
                    onOpenPassage = { words, curIdx, rtl, cb ->
                        route = AppRoute.Passage(doc.id, words, curIdx, rtl, cb)
                    },
                    onPersistKoReader = { d, idx -> syncDocument(d, idx) },
                )
            }
        }

        is AppRoute.Passage -> PassageScreen(
            words = r.words,
            currentWordIndex = r.currentIndex,
            isRtl = r.isRtl,
            trueBlack = prefs.trueBlackBackground,
            textTone = prefs.readerTextTone,
            highlightColor = prefs.readerHighlightColor,
            onSelectWord = { idx ->
                r.onSelect(idx)
                route = AppRoute.Reader(r.docId, idx)
            },
            onBack = { route = AppRoute.Reader(r.docId, r.currentIndex) },
        )

        AppRoute.Settings -> SettingsScreen(
            prefs = prefs,
            settingsRepo = container.settings,
            ttsModels = container.ttsModels,
            koReaderSync = container.koReaderSync,
            onExportBackup = { exportBackupLauncher.launch("strobe-backup.json") },
            onImportBackup = { importBackupLauncher.launch(arrayOf("application/json")) },
            onImportNeuTtsFile = { name ->
                pendingNeuTtsFileName = name
                importNeuTtsLauncher.launch(arrayOf("*/*"))
            },
            onSyncAllNow = {
                docs.forEach { d -> syncDocument(d, d.currentWordIndex) }
            },
            onBack = { route = previousRouteBeforeSettings },
        )

        AppRoute.Statistics -> StatisticsScreen(
            sessions = sessions,
            onBack = { route = AppRoute.Library },
        )

        AppRoute.NewText -> TextInputScreen(
            onSave = { title, body ->
                scope.launch {
                    val res = DocumentImportPipeline.importPlainText(body, title, prefs.textCleaningLevel)
                    val finalTitle = res.title ?: "Pasted Text"
                    val inserted = container.library.insertDocument(
                        title = finalTitle,
                        fileName = "Pasted Text",
                        words = res.words,
                        complexityScores = res.complexityScores,
                        blockEnds = res.blockEnds,
                        wordsPerMinute = prefs.defaultWpm,
                        languageHint = res.languageHint,
                    )
                    refreshWidget()
                    route = AppRoute.Reader(inserted.id)
                }
            },
            onBack = { route = AppRoute.Library },
        )

        AppRoute.AddArticle -> AddArticleScreen(
            status = articleStatus,
            onAddUrl = { rawUrl ->
                scope.launch {
                    articleStatus = "Fetching article…"
                    runCatching {
                        val (url, res) = DocumentImportPipeline.importArticleUrl(rawUrl, prefs.textCleaningLevel)
                        val inserted = container.library.insertDocument(
                            title = DocumentImportPipeline.resolveTitle(res.title, url),
                            fileName = url,
                            author = res.author,
                            words = res.words,
                            complexityScores = res.complexityScores,
                            blockEnds = res.blockEnds,
                            chapters = res.chapters,
                            wordsPerMinute = prefs.defaultWpm,
                            languageHint = res.languageHint,
                        )
                        refreshWidget()
                        route = AppRoute.Reader(inserted.id)
                    }.onFailure { err -> articleStatus = err.message ?: "Could not fetch article" }
                }
            },
            onBack = { route = AppRoute.Library },
        )
    }
}
