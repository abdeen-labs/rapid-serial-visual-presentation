package com.abdeen.strobe.ui

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.view.WindowManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Article
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.VolumeOff
import androidx.compose.material.icons.filled.VolumeUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.abdeen.strobe.data.DocumentEntity
import com.abdeen.strobe.data.LibraryRepository
import com.abdeen.strobe.data.ReaderPreferences
import com.abdeen.strobe.data.SettingsRepository
import com.abdeen.strobe.design.AmbientBackdrop
import com.abdeen.strobe.design.CoverTone
import com.abdeen.strobe.design.ReaderBackdrop
import com.abdeen.strobe.design.StrobeColors
import com.abdeen.strobe.design.StrobeFonts
import com.abdeen.strobe.design.composeAnchorColor
import com.abdeen.strobe.engine.Chapter
import com.abdeen.strobe.engine.ContextWords
import com.abdeen.strobe.engine.EnclosingMarks
import com.abdeen.strobe.engine.RSVPEngine
import com.abdeen.strobe.engine.ReaderLimits
import com.abdeen.strobe.engine.ReadingPace
import com.abdeen.strobe.engine.ReadingSessionTracker
import com.abdeen.strobe.engine.ReadingTime
import com.abdeen.strobe.engine.TtsEngineKind
import com.abdeen.strobe.engine.UnicodeScript
import com.abdeen.strobe.speech.ModelInstallState
import com.abdeen.strobe.speech.ReadAloudPacer
import com.abdeen.strobe.speech.ReadAloudService
import com.abdeen.strobe.speech.SpeechCatalog
import com.abdeen.strobe.speech.TtsModelManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.abs

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReaderScreen(
    doc: DocumentEntity,
    initialWordIndex: Int?,
    prefs: ReaderPreferences,
    library: LibraryRepository,
    settingsRepo: SettingsRepository,
    ttsModels: TtsModelManager,
    saveScope: CoroutineScope,
    onClose: () -> Unit,
    onOpenSettings: () -> Unit,
    onOpenPassage: (List<String>, Int, Boolean, (Int) -> Unit) -> Unit,
    onPersistKoReader: (DocumentEntity, Int) -> Unit,
) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    val config = LocalConfiguration.current
    val isCompactHeight = config.screenHeightDp < 500
    val focusRequester = remember { FocusRequester() }

    val engine = remember(doc.id) { RSVPEngine(scope = scope) }
    val engineState by engine.state.collectAsState()
    var words by remember(doc.id) { mutableStateOf<List<String>>(emptyList()) }
    var chapters by remember(doc.id) { mutableStateOf<List<Chapter>>(emptyList()) }
    var enclosingMarks by remember(doc.id) { mutableStateOf(EnclosingMarks.EMPTY) }
    var isRtlDoc by remember(doc.id) { mutableStateOf(false) }
    var isLoading by remember(doc.id) { mutableStateOf(true) }
    var isHandsFree by remember { mutableStateOf(false) }
    var handsFreeHintVisible by remember { mutableStateOf(false) }
    var showReadAloudSheet by remember { mutableStateOf(false) }
    var readAloudError by remember { mutableStateOf<String?>(null) }
    var showChapterSheet by remember { mutableStateOf(false) }

    val tracker = remember(doc.id) { ReadingSessionTracker(doc.id) }
    var currentWpm by remember(doc.id) { mutableStateOf(doc.wordsPerMinute.coerceIn(ReaderLimits.MIN_WPM, ReaderLimits.MAX_WPM)) }
    val neuTtsState by ttsModels.neuTtsState.collectAsState()
    val kokoroState by ttsModels.kokoroState.collectAsState()

    val voiceReady = when (prefs.ttsEngine) {
        TtsEngineKind.NEUTTS_MINI_1 -> neuTtsState is ModelInstallState.Installed
        TtsEngineKind.KOKORO_82M -> kokoroState is ModelInstallState.Installed
    }
    val isVoiced = prefs.readAloudEnabled && voiceReady
    val currentPrefs by rememberUpdatedState(prefs)

    val pacer = remember(doc.id) {
        ReadAloudPacer(
            context = context.applicationContext,
            modelManager = ttsModels,
            scope = scope,
            engineProvider = { currentPrefs.ttsEngine },
            voiceIdProvider = { kind ->
                if (kind == TtsEngineKind.NEUTTS_MINI_1) currentPrefs.neuTtsVoiceId else currentPrefs.kokoroVoiceId
            },
            onFailureUi = { msg -> readAloudError = msg },
        )
    }

    // Load document blobs asynchronously off main thread
    LaunchedEffect(doc.id) {
        val loaded = library.loadReadingData(doc)
        val marks = withContext(Dispatchers.Default) { EnclosingMarks.build(loaded.words, loaded.chapters) }
        val rtl = withContext(Dispatchers.Default) { UnicodeScript.isRtlDominant(loaded.words) }
        val factor = withContext(Dispatchers.Default) {
            ReadingPace.factor(loaded.words, loaded.complexityScores, loaded.blockEnds, loaded.chapters, prefs.timing)
        }
        words = loaded.words
        chapters = loaded.chapters
        enclosingMarks = marks
        isRtlDoc = rtl
        engine.wordsPerMinute = currentWpm
        engine.timing = prefs.timing
        engine.speedRamp = prefs.speedRamp
        engine.paceFactor = factor
        engine.load(
            words = loaded.words,
            currentIndex = initialWordIndex ?: doc.currentWordIndex,
            complexityScores = loaded.complexityScores,
            chapters = loaded.chapters,
            blockEnds = loaded.blockEnds,
            languageHint = doc.languageHint,
        )
        isLoading = false
        runCatching { focusRequester.requestFocus() }
    }

    // Keep engine settings synchronized
    LaunchedEffect(prefs.timing, prefs.speedRamp, currentWpm, isVoiced) {
        engine.timing = prefs.timing
        engine.speedRamp = prefs.speedRamp
        engine.wordsPerMinute = currentWpm
        if (isVoiced) {
            engine.pacer = pacer
            engine.speedCap = ReaderLimits.READ_ALOUD_MAX_WPM
        } else {
            engine.pacer = null
            engine.speedCap = null
        }
    }

    // Android 13+ hides the playback notification until it's allowed
    val notificationPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    LaunchedEffect(isVoiced) {
        if (isVoiced && Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    // Without a voice, nothing reads on unseen
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) {
        if (engine.isPlaying && engine.pacer == null) engine.pause()
    }

    // Track sessions & foreground mediaPlayback service when reading aloud. Collected from the
    // engine, since a voice also starts and stops with the screen off, when nothing recomposes.
    LaunchedEffect(doc.id) {
        engine.state.map { it.isPlaying }.distinctUntilChanged().collectLatest { isPlaying ->
        val now = System.currentTimeMillis()
        if (isPlaying) {
            tracker.play(now, engine.playedWordTotal, isVoiced = engine.pacer != null)?.let { ended ->
                scope.launch { library.upsertSession(ended) }
            }
            if (engine.pacer != null) {
                runCatching {
                    context.startForegroundService(
                        Intent(context, ReadAloudService::class.java)
                            .putExtra(ReadAloudService.EXTRA_TITLE, doc.title)
                            .putExtra(ReadAloudService.EXTRA_ENGINE, currentPrefs.ttsEngine.displayName)
                    )
                }
            }
            // The system can end the app in the background without a word
            while (true) {
                delay(60_000L)
                val idx = engine.currentIndex
                library.recordPosition(doc.id, idx, maxOf(doc.furthestWordIndex, engine.furthestPlayedIndex, idx), currentWpm, touchLastRead = true)
            }
        } else {
            tracker.pause(now, engine.playedWordTotal)
            runCatching { context.stopService(Intent(context, ReadAloudService::class.java)) }
            if (!isLoading && words.isNotEmpty()) {
                val idx = engine.currentIndex
                val furthest = maxOf(doc.furthestWordIndex, engine.furthestPlayedIndex, idx)
                library.recordPosition(doc.id, idx, furthest, currentWpm, touchLastRead = engine.playedWordTotal > 0)
                tracker.current(now, engine.playedWordTotal)?.let { library.upsertSession(it) }
                onPersistKoReader(doc, idx)
            }
        }
        }
    }

    // Hold screen awake only while playing
    DisposableEffect(engineState.isPlaying, prefs.keepScreenAwake) {
        val window = (context as? Activity)?.window
        if (engineState.isPlaying && prefs.keepScreenAwake) {
            window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        onDispose {
            window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    // Persist on leave and clean up pacer/service
    DisposableEffect(doc.id) {
        onDispose {
            val idx = engine.currentIndex
            val furthest = maxOf(doc.furthestWordIndex, engine.furthestPlayedIndex, idx)
            val played = engine.playedWordTotal
            engine.pause()
            pacer.release()
            runCatching { context.stopService(Intent(context, ReadAloudService::class.java)) }
            val now = System.currentTimeMillis()
            val finishedSession = tracker.finish(now, played)
            val wpm = currentWpm
            val isLoaded = words.isNotEmpty()
            saveScope.launch {
                if (isLoaded) {
                    library.recordPosition(doc.id, idx, furthest, wpm, touchLastRead = played > 0)
                }
                finishedSession?.let { library.upsertSession(it) }
            }
        }
    }

    LaunchedEffect(handsFreeHintVisible) {
        if (handsFreeHintVisible) {
            delay(2000L)
            handsFreeHintVisible = false
        }
    }

    val anchorColor = prefs.readerTextTone.composeAnchorColor(prefs.readerHighlightColor)
    val holdActive = prefs.holdToRead && !isVoiced

    Box(
        modifier = Modifier
            .fillMaxSize()
            .focusRequester(focusRequester)
            .focusable()
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when {
                    event.key == Key.Spacebar -> {
                        if (engine.isPlaying) { isHandsFree = false; engine.pause() } else engine.play()
                        true
                    }
                    event.key == Key.DirectionLeft && event.isAltPressed -> {
                        engine.rereadSentence()
                        true
                    }
                    event.key == Key.DirectionLeft -> {
                        engine.scrubBy(-1)
                        true
                    }
                    event.key == Key.DirectionRight -> {
                        engine.scrubBy(1)
                        true
                    }
                    event.key == Key.Escape -> {
                        onClose()
                        true
                    }
                    else -> false
                }
            },
    ) {
        ReaderBackdrop(trueBlack = prefs.trueBlackBackground, modifier = Modifier.fillMaxSize())
        if (engineState.isAtEnd && !engineState.isPlaying && !isLoading) {
            AmbientBackdrop(tone = CoverTone.forDocumentId(doc.id), strength = 0.5f, modifier = Modifier.fillMaxSize())
        }

        // Gesture layer (Hold-to-Read, vertical speed drag, horizontal scrub, 2-finger hands-free)
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(holdActive, prefs.holdSpeedAdjust, currentWpm, isHandsFree) {
                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val downPos = down.position
                        var maxPointers = 1
                        var movedX = 0f
                        var movedY = 0f
                        var startedByHold = false
                        var scrubbing = false
                        var adjustingSpeed = false
                        val baseWpm = currentWpm
                        var lastScrubStep = 0
                        val scrubStepPx = with(density) { 26.dp.toPx() }
                        val moveSlopPx = with(density) { 12.dp.toPx() }
                        val startedAtPlaying = engine.isPlaying

                        val holdJob = if (holdActive && !startedAtPlaying) {
                            scope.launch {
                                delay(120L)
                                if (!scrubbing && maxPointers == 1) {
                                    startedByHold = true
                                    engine.play()
                                }
                            }
                        } else null

                        try {
                            while (true) {
                                val ev = awaitPointerEvent()
                                val active = ev.changes.filter { it.pressed }
                                if (active.size > maxPointers) maxPointers = active.size
                                if (maxPointers >= 2 && holdActive) {
                                    holdJob?.cancel()
                                    if (!isHandsFree) {
                                        isHandsFree = true
                                        handsFreeHintVisible = true
                                        if (!engine.isPlaying) engine.play()
                                    } else {
                                        isHandsFree = false
                                        engine.pause()
                                    }
                                    // Drain remaining pointers
                                    while (awaitPointerEvent().changes.any { it.pressed }) Unit
                                    break
                                }
                                if (active.isEmpty()) break
                                val pos = active.first().position
                                movedX = pos.x - downPos.x
                                movedY = pos.y - downPos.y

                                if (!adjustingSpeed && abs(movedX) > moveSlopPx && abs(movedX) > abs(movedY) * 1.3f && !startedByHold) {
                                    scrubbing = true
                                    holdJob?.cancel()
                                    val step = (movedX / scrubStepPx).toInt()
                                    if (step != lastScrubStep) {
                                        engine.scrubBy(step - lastScrubStep)
                                        lastScrubStep = step
                                    }
                                } else if (prefs.holdSpeedAdjust && !scrubbing && abs(movedY) > moveSlopPx && (startedByHold || engine.isPlaying)) {
                                    adjustingSpeed = true
                                    val dyDp = with(density) { movedY.toDp().value }
                                    engine.wpmOverride = RSVPEngine.holdSpeedWpm(baseWpm, dyDp)
                                }
                            }
                        } finally {
                            holdJob?.cancel()
                            if (adjustingSpeed) {
                                engine.wpmOverride = null
                            }
                            if (startedByHold && !isHandsFree) {
                                engine.pause()
                            } else if (!scrubbing && maxPointers == 1 && !startedByHold) {
                                if (startedAtPlaying) {
                                    isHandsFree = false
                                    engine.pause()
                                } else if (!holdActive) {
                                    engine.play()
                                }
                            }
                            if (scrubbing && startedAtPlaying) {
                                engine.play()
                            }
                        }
                    }
                },
        ) {
            if (!isLoading) {
                val showWord = !engineState.isInSentenceBreak && !engineState.isChapterTitleVisible &&
                    engineState.chapterAnnouncement == null
                val curIdx = engineState.currentIndex

                // Fixed fixation-line word stage (never shifts when top/bottom chrome fades)
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .align(Alignment.TopCenter)
                        .padding(top = (config.screenHeightDp * (if (isCompactHeight) 0.25f else 0.34f)).dp),
                    contentAlignment = Alignment.Center,
                ) {
                    if (engineState.chapterAnnouncement != null) {
                        AnimatedVisibility(visible = engineState.isChapterTitleVisible, enter = fadeIn(), exit = fadeOut()) {
                            Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(horizontal = 32.dp)) {
                                Box(modifier = Modifier.width(36.dp).height(2.dp).background(anchorColor))
                                Spacer(Modifier.height(12.dp))
                                Text(
                                    text = engineState.chapterAnnouncement!!.title,
                                    fontFamily = StrobeFonts.frauncesDisplay(26f),
                                    fontSize = 26.sp,
                                    color = Color(0xFF000000L or (prefs.readerTextTone.textRgb.toLong() and 0xFFFFFFL)),
                                    maxLines = 3,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    } else if (!engineState.isAtEnd || engineState.isPlaying) {
                        WordStage(
                            word = if (showWord) engineState.currentWord else "",
                            wordTrigger = if (showWord) curIdx else null,
                            fontSizeSp = prefs.fontSizeSp,
                            readerFont = prefs.readerFont,
                            textTone = prefs.readerTextTone,
                            highlightColor = prefs.readerHighlightColor,
                            guideLineStyle = prefs.guideLineStyle,
                            guideLineOpacity = prefs.guideLineOpacity,
                            guideLineWidthDp = prefs.guideLineWidthDp,
                            wordPopEnabled = prefs.wordPopEnabled,
                            isPlaying = engineState.isPlaying,
                            effectiveWpm = engineState.effectiveWordsPerMinute,
                            wordIntervalSeconds = engineState.currentWordIntervalSeconds,
                            contextNeighbors = if (prefs.contextWordsEnabled && showWord) {
                                ContextWords.neighbors(curIdx, words, prefs.contextWordsSides)
                            } else null,
                            contextIsRtl = isRtlDoc,
                            contextOpacityLevel = prefs.contextWordsOpacity,
                            enclosingMarks = if (prefs.enclosingMarksEnabled && showWord) {
                                enclosingMarks.stackAt(curIdx).marks
                            } else "",
                            enclosingMarksSize = prefs.enclosingMarksSize,
                            enclosingMarksOpacity = prefs.enclosingMarksOpacity,
                        )
                    } else {
                        // Finished card
                        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(32.dp)) {
                            Text(
                                text = "Finished",
                                fontFamily = StrobeFonts.frauncesDisplay(32f),
                                fontSize = 32.sp,
                                color = StrobeColors.TextPrimary,
                            )
                            Spacer(Modifier.height(8.dp))
                            Text(doc.title, color = StrobeColors.TextSecondary, fontSize = 15.sp, maxLines = 2)
                            Spacer(Modifier.height(18.dp))
                            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Button(
                                    onClick = { engine.restart() },
                                    colors = ButtonDefaults.buttonColors(containerColor = StrobeColors.Accent),
                                ) {
                                    Text("Read Again", color = Color.White)
                                }
                                TextButton(onClick = onClose) {
                                    Text("Library", color = StrobeColors.TextPrimary)
                                }
                            }
                        }
                    }
                }

                // Live speed badge during hold vertical drag
                if (engineState.wpmOverride != null) {
                    Text(
                        text = "${engineState.wpmOverride} WPM",
                        color = StrobeColors.TextPrimary,
                        fontSize = 16.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier
                            .align(Alignment.Center)
                            .padding(top = 130.dp)
                            .clip(RoundedCornerShape(20.dp))
                            .background(StrobeColors.ElevatedSurface.copy(alpha = 0.9f))
                            .padding(horizontal = 16.dp, vertical = 8.dp),
                    )
                }

                if (handsFreeHintVisible) {
                    Text(
                        text = "Hands-free · tap to stop",
                        color = StrobeColors.TextSecondary,
                        fontSize = 13.sp,
                        modifier = Modifier
                            .align(Alignment.Center)
                            .padding(top = 175.dp),
                    )
                }
            }
        }

        // Top bar chrome (fades out while playing)
        AnimatedVisibility(
            visible = !engineState.isPlaying,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.align(Alignment.TopCenter),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                    .padding(horizontal = 8.dp, vertical = if (isCompactHeight) 4.dp else 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = onClose) {
                    Icon(Icons.Default.Close, contentDescription = "Close", tint = StrobeColors.TextPrimary)
                }
                Text(
                    text = doc.title,
                    fontFamily = StrobeFonts.frauncesDisplay(18f),
                    fontSize = 18.sp,
                    color = StrobeColors.TextPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f).padding(horizontal = 8.dp),
                )
                IconButton(onClick = { showReadAloudSheet = true }) {
                    Icon(
                        if (prefs.readAloudEnabled) Icons.Default.VolumeUp else Icons.Default.VolumeOff,
                        contentDescription = "Read Aloud",
                        tint = if (prefs.readAloudEnabled) StrobeColors.VoicedBlue else StrobeColors.TextPrimary,
                    )
                }
                IconButton(onClick = {
                    onOpenPassage(words, engine.currentIndex, isRtlDoc) { selected ->
                        engine.seekTo(selected)
                    }
                }) {
                    Icon(Icons.AutoMirrored.Filled.Article, contentDescription = "Full Text", tint = StrobeColors.TextPrimary)
                }
                IconButton(onClick = onOpenSettings) {
                    Icon(Icons.Default.Settings, contentDescription = "Settings", tint = StrobeColors.TextPrimary)
                }
            }
        }

        // Bottom bar chrome (fades out while playing)
        AnimatedVisibility(
            visible = !engineState.isPlaying && !isLoading,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.align(Alignment.BottomCenter),
        ) {
            val maxSpeed = if (isVoiced) ReaderLimits.READ_ALOUD_MAX_WPM else ReaderLimits.MAX_WPM
            val remainingWords = (words.size - engineState.currentIndex).coerceAtLeast(0)
            val pct = (engineState.progress * 100.0).toInt().coerceIn(0, 100)

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom + WindowInsetsSides.Horizontal))
                    .padding(horizontal = 20.dp, vertical = if (isCompactHeight) 6.dp else 18.dp),
            ) {
                if (isCompactHeight) {
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        Text("${currentWpm.coerceAtMost(maxSpeed)} WPM", color = StrobeColors.TextPrimary, fontSize = 13.sp, modifier = Modifier.width(78.dp))
                        Slider(
                            value = currentWpm.coerceAtMost(maxSpeed).toFloat(),
                            onValueChange = { currentWpm = (it / 10f).toInt() * 10 },
                            valueRange = ReaderLimits.MIN_WPM.toFloat()..maxSpeed.toFloat(),
                            colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White),
                            modifier = Modifier.weight(1f),
                        )
                    }
                } else {
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("${currentWpm.coerceAtMost(maxSpeed)} WPM", color = StrobeColors.TextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                        Text(ReadingTime.formatted(remainingWords, currentWpm), color = StrobeColors.TextSecondary, fontSize = 12.sp)
                    }
                    Slider(
                        value = currentWpm.coerceAtMost(maxSpeed).toFloat(),
                        onValueChange = { currentWpm = (it / 10f).toInt() * 10 },
                        valueRange = ReaderLimits.MIN_WPM.toFloat()..maxSpeed.toFloat(),
                        colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White),
                    )
                }

                Spacer(Modifier.height(4.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    IconButton(onClick = { engine.rereadSentence() }) {
                        Icon(Icons.Default.Replay, contentDescription = "Reread sentence", tint = StrobeColors.TextPrimary)
                    }
                    Column(modifier = Modifier.weight(1f).padding(horizontal = 8.dp)) {
                        LinearProgressIndicator(
                            progress = { engineState.progress.toFloat().coerceIn(0f, 1f) },
                            color = StrobeColors.Accent,
                            trackColor = Color.White.copy(alpha = 0.16f),
                            modifier = Modifier.fillMaxWidth().height(4.dp).clip(RoundedCornerShape(2.dp)),
                        )
                        Spacer(Modifier.height(4.dp))
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text("$pct%", color = StrobeColors.TextSecondary, fontSize = 11.sp)
                            if (chapters.isNotEmpty()) {
                                Text(
                                    "Chapters",
                                    color = StrobeColors.TextPrimary,
                                    fontSize = 11.sp,
                                    modifier = Modifier.clickable { showChapterSheet = true },
                                )
                            }
                        }
                    }
                    IconButton(
                        enabled = engineState.currentWord.any { it.isLetter() },
                        onClick = {
                            val term = engineState.currentWord.trim { !it.isLetterOrDigit() }
                            if (term.isNotEmpty()) {
                                val intent = Intent(Intent.ACTION_PROCESS_TEXT).apply {
                                    type = "text/plain"
                                    putExtra(Intent.EXTRA_PROCESS_TEXT, term)
                                    putExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, true)
                                }
                                runCatching { context.startActivity(Intent.createChooser(intent, "Look Up")) }
                            }
                        },
                    ) {
                        Icon(Icons.Default.Search, contentDescription = "Look Up", tint = StrobeColors.TextPrimary)
                    }
                }
            }
        }
    }

    // Quick Read Aloud Engine Selector Sheet (NeuTTS Mini 1 vs Kokoro-82M)
    if (showReadAloudSheet) {
        ModalBottomSheet(
            onDismissRequest = { showReadAloudSheet = false },
            containerColor = StrobeColors.ElevatedSurface,
        ) {
            Column(modifier = Modifier.padding(20.dp)) {
                Text("Read Aloud", fontFamily = StrobeFonts.frauncesDisplay(22f), fontSize = 22.sp, color = StrobeColors.TextPrimary)
                Spacer(Modifier.height(12.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    TtsEngineKind.entries.forEach { kind ->
                        FilterChip(
                            selected = prefs.ttsEngine == kind,
                            onClick = { scope.launch { settingsRepo.update { it.copy(ttsEngine = kind) } } },
                            label = { Text(kind.displayName) },
                            leadingIcon = if (prefs.ttsEngine == kind) {
                                { Icon(Icons.Default.GraphicEq, null, modifier = Modifier.size(16.dp)) }
                            } else null,
                        )
                    }
                }
                Spacer(Modifier.height(10.dp))
                val activeState = if (prefs.ttsEngine == TtsEngineKind.NEUTTS_MINI_1) neuTtsState else kokoroState
                val statusLabel = when (activeState) {
                    ModelInstallState.Installed -> "Ready offline"
                    is ModelInstallState.Downloading -> activeState.status
                    ModelInstallState.NotInstalled -> "Model not downloaded yet — open Settings ▸ Read Aloud"
                    is ModelInstallState.RuntimeMissing -> "Native neutts.aar not bundled in this build"
                    is ModelInstallState.Error -> activeState.message
                }
                Text(statusLabel, color = StrobeColors.TextSecondary, fontSize = 13.sp)
                Spacer(Modifier.height(12.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Button(
                        onClick = {
                            scope.launch { settingsRepo.update { it.copy(readAloudEnabled = !it.readAloudEnabled) } }
                        },
                        colors = ButtonDefaults.buttonColors(
                            containerColor = if (prefs.readAloudEnabled) StrobeColors.VoicedBlue else StrobeColors.Accent,
                        ),
                    ) {
                        Text(if (prefs.readAloudEnabled) "Turn Off Read Aloud" else "Enable Read Aloud", color = Color.White)
                    }
                    TextButton(onClick = { showReadAloudSheet = false; onOpenSettings() }) {
                        Text("Voices & Downloads")
                    }
                }
                Spacer(Modifier.height(20.dp))
            }
        }
    }

    if (showChapterSheet) {
        ModalBottomSheet(
            onDismissRequest = { showChapterSheet = false },
            containerColor = StrobeColors.ElevatedSurface,
        ) {
            Column(modifier = Modifier.padding(16.dp)) {
                Text("Chapters", fontFamily = StrobeFonts.frauncesDisplay(20f), fontSize = 20.sp, color = StrobeColors.TextPrimary)
                Spacer(Modifier.height(8.dp))
                LazyColumn {
                    items(chapters) { ch ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                engine.seekTo(ch.wordIndex)
                                showChapterSheet = false
                            }
                            .padding(vertical = 10.dp),
                    ) {
                        Icon(Icons.AutoMirrored.Filled.MenuBook, null, tint = StrobeColors.TextSecondary, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(10.dp))
                        Text(ch.title, color = StrobeColors.TextPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    }
                }
            }
        }
    }

    readAloudError?.let { msg ->
        AlertDialog(
            onDismissRequest = { readAloudError = null },
            containerColor = StrobeColors.ElevatedSurface,
            title = { Text("Read Aloud", color = StrobeColors.TextPrimary) },
            text = { Text(msg, color = StrobeColors.TextSecondary) },
            confirmButton = { TextButton(onClick = { readAloudError = null }) { Text("OK") } },
        )
    }
}
