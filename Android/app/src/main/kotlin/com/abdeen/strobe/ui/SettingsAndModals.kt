package com.abdeen.strobe.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.abdeen.strobe.data.ReaderPreferences
import com.abdeen.strobe.data.SettingsRepository
import com.abdeen.strobe.design.StrobeColors
import com.abdeen.strobe.design.StrobeFonts
import com.abdeen.strobe.engine.ContextWordsSides
import com.abdeen.strobe.engine.GuideLineStyle
import com.abdeen.strobe.engine.ReaderFont
import com.abdeen.strobe.engine.ReaderHighlightColor
import com.abdeen.strobe.engine.ReaderLimits
import com.abdeen.strobe.engine.ReaderTextTone
import com.abdeen.strobe.engine.TextCleaningLevel
import com.abdeen.strobe.engine.TtsEngineKind
import com.abdeen.strobe.speech.ModelInstallState
import com.abdeen.strobe.speech.SpeechCatalog
import com.abdeen.strobe.speech.TtsModelManager
import com.abdeen.strobe.sync.KoReaderCredentials
import com.abdeen.strobe.sync.KoReaderSyncClient
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SettingsScreen(
    prefs: ReaderPreferences,
    settingsRepo: SettingsRepository,
    ttsModels: TtsModelManager,
    koReaderSync: KoReaderSyncClient,
    onExportBackup: () -> Unit,
    onImportBackup: () -> Unit,
    onImportNeuTtsFile: (String) -> Unit,
    onSyncAllNow: () -> Unit,
    onBack: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val neuTtsState by ttsModels.neuTtsState.collectAsState()
    val kokoroState by ttsModels.kokoroState.collectAsState()
    var koPasswordInput by remember { mutableStateOf("") }
    var syncStatusMsg by remember { mutableStateOf<String?>(null) }

    Scaffold(
        containerColor = StrobeColors.Background,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(containerColor = StrobeColors.Background),
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = StrobeColors.TextPrimary)
                    }
                },
                title = {
                    Text("Settings", fontFamily = StrobeFonts.frauncesDisplay(24f), fontSize = 24.sp, color = StrobeColors.TextPrimary)
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            // Live word preview
            WordStage(
                word = "Reading",
                wordTrigger = null,
                fontSizeSp = prefs.fontSizeSp.coerceAtMost(48),
                readerFont = prefs.readerFont,
                textTone = prefs.readerTextTone,
                highlightColor = prefs.readerHighlightColor,
                guideLineStyle = prefs.guideLineStyle,
                guideLineOpacity = prefs.guideLineOpacity,
                guideLineWidthDp = prefs.guideLineWidthDp,
                wordPopEnabled = false,
                isPlaying = false,
                effectiveWpm = prefs.defaultWpm,
                wordIntervalSeconds = null,
                modifier = Modifier
                    .clip(RoundedCornerShape(14.dp))
                    .background(if (prefs.trueBlackBackground) Color.Black else StrobeColors.Surface),
            )

            // Appearance
            SectionCard("Appearance") {
                Text("Font", color = StrobeColors.TextSecondary, fontSize = 12.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    ReaderFont.entries.forEach { f ->
                        FilterChip(
                            selected = prefs.readerFont == f,
                            onClick = { scope.launch { settingsRepo.update { it.copy(readerFont = f) } } },
                            label = { Text(f.displayName) },
                        )
                    }
                }
                Text("Font Size (${prefs.fontSizeSp} sp)", color = StrobeColors.TextSecondary, fontSize = 12.sp)
                Slider(
                    value = prefs.fontSizeSp.toFloat(),
                    onValueChange = { v -> scope.launch { settingsRepo.update { it.copy(fontSizeSp = v.toInt()) } } },
                    valueRange = ReaderLimits.MIN_FONT_SIZE_SP.toFloat()..ReaderLimits.MAX_FONT_SIZE_SP.toFloat(),
                )
                Text("Text Tone", color = StrobeColors.TextSecondary, fontSize = 12.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    ReaderTextTone.entries.forEach { t ->
                        FilterChip(
                            selected = prefs.readerTextTone == t,
                            onClick = { scope.launch { settingsRepo.update { it.copy(readerTextTone = t) } } },
                            label = { Text(t.displayName) },
                        )
                    }
                }
                Text("Highlight Color", color = StrobeColors.TextSecondary, fontSize = 12.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    ReaderHighlightColor.entries.forEach { c ->
                        FilterChip(
                            selected = prefs.readerHighlightColor == c,
                            onClick = { scope.launch { settingsRepo.update { it.copy(readerHighlightColor = c) } } },
                            label = { Text(c.displayName) },
                        )
                    }
                }
                ToggleRow("True Black OLED Background", prefs.trueBlackBackground) { v ->
                    scope.launch { settingsRepo.update { it.copy(trueBlackBackground = v) } }
                }
            }

            // Read Aloud — UI-selectable NeuTTS Mini 1 vs Kokoro-82M
            SectionCard("Read Aloud (On-Device TTS)") {
                ToggleRow("Enable Read Aloud", prefs.readAloudEnabled) { v ->
                    scope.launch { settingsRepo.update { it.copy(readAloudEnabled = v) } }
                }
                Text("Speech Engine", color = StrobeColors.TextSecondary, fontSize = 12.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TtsEngineKind.entries.forEach { kind ->
                        FilterChip(
                            selected = prefs.ttsEngine == kind,
                            onClick = { scope.launch { settingsRepo.update { it.copy(ttsEngine = kind) } } },
                            label = { Text(kind.displayName) },
                        )
                    }
                }

                // Engine-specific download & voice selector
                val selectedEngine = prefs.ttsEngine
                val voices = SpeechCatalog.voicesFor(selectedEngine)
                val selectedVoiceId = if (selectedEngine == TtsEngineKind.NEUTTS_MINI_1) prefs.neuTtsVoiceId else prefs.kokoroVoiceId
                Text("Voice (${voices.size} available)", color = StrobeColors.TextSecondary, fontSize = 12.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    voices.forEach { v ->
                        FilterChip(
                            selected = v.id == selectedVoiceId,
                            onClick = {
                                scope.launch {
                                    settingsRepo.update {
                                        if (selectedEngine == TtsEngineKind.NEUTTS_MINI_1) it.copy(neuTtsVoiceId = v.id)
                                        else it.copy(kokoroVoiceId = v.id)
                                    }
                                }
                            },
                            label = { Text("${v.displayName} (${v.language})") },
                        )
                    }
                }

                HorizontalDivider(color = StrobeColors.Hairline)

                if (selectedEngine == TtsEngineKind.NEUTTS_MINI_1) {
                    Text("NeuTTS Mini 1 (80 MB, 9 languages, exact word timings)", color = StrobeColors.TextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    Text(statusText(neuTtsState), color = StrobeColors.TextSecondary, fontSize = 12.sp)
                    if (neuTtsState is ModelInstallState.Downloading) {
                        LinearProgressIndicator(progress = { (neuTtsState as ModelInstallState.Downloading).progress }, modifier = Modifier.fillMaxWidth())
                    }
                    OutlinedTextField(
                        value = prefs.huggingFaceToken,
                        onValueChange = { tok -> scope.launch { settingsRepo.update { it.copy(huggingFaceToken = tok) } } },
                        label = { Text("Hugging Face Token (never bundled)") },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(
                            onClick = { scope.launch { ttsModels.downloadNeuTts(prefs.huggingFaceToken, prefs.neuTtsVoiceId) } },
                            colors = ButtonDefaults.buttonColors(containerColor = StrobeColors.VoicedBlue),
                        ) { Text("Download", color = Color.White) }
                        OutlinedButton(onClick = { onImportNeuTtsFile(TtsModelManager.NEUTTS_BACKBONE) }) {
                            Text("Import Backbone")
                        }
                        OutlinedButton(onClick = { onImportNeuTtsFile(TtsModelManager.NEUTTS_DECODER) }) {
                            Text("Import Decoder")
                        }
                        if (neuTtsState is ModelInstallState.Installed) {
                            TextButton(onClick = { ttsModels.removeModel(TtsEngineKind.NEUTTS_MINI_1) }) {
                                Text("Remove", color = StrobeColors.Accent)
                            }
                        }
                    }
                } else {
                    Text("Kokoro-82M INT8 (132 MB, Apache-2.0, English)", color = StrobeColors.TextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    Text(statusText(kokoroState), color = StrobeColors.TextSecondary, fontSize = 12.sp)
                    if (kokoroState is ModelInstallState.Downloading) {
                        LinearProgressIndicator(progress = { (kokoroState as ModelInstallState.Downloading).progress }, modifier = Modifier.fillMaxWidth())
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(
                            onClick = { ttsModels.startKokoroDownload() },
                            colors = ButtonDefaults.buttonColors(containerColor = StrobeColors.VoicedBlue),
                        ) { Text("Download Kokoro-82M", color = Color.White) }
                        if (kokoroState is ModelInstallState.Installed) {
                            TextButton(onClick = { ttsModels.removeModel(TtsEngineKind.KOKORO_82M) }) {
                                Text("Remove", color = StrobeColors.Accent)
                            }
                        }
                    }
                }
            }

            // While Reading
            SectionCard("While Reading") {
                ToggleRow("Pop Words In", prefs.wordPopEnabled) { v ->
                    scope.launch { settingsRepo.update { it.copy(wordPopEnabled = v) } }
                }
                ToggleRow("Context Words", prefs.contextWordsEnabled) { v ->
                    scope.launch { settingsRepo.update { it.copy(contextWordsEnabled = v) } }
                }
                if (prefs.contextWordsEnabled) {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        ContextWordsSides.entries.forEach { s ->
                            FilterChip(
                                selected = prefs.contextWordsSides == s,
                                onClick = { scope.launch { settingsRepo.update { it.copy(contextWordsSides = s) } } },
                                label = { Text(s.displayName) },
                            )
                        }
                    }
                }
                ToggleRow("Enclosing Quotes & Parentheses", prefs.enclosingMarksEnabled) { v ->
                    scope.launch { settingsRepo.update { it.copy(enclosingMarksEnabled = v) } }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    GuideLineStyle.entries.forEach { st ->
                        FilterChip(
                            selected = prefs.guideLineStyle == st,
                            onClick = { scope.launch { settingsRepo.update { it.copy(guideLineStyle = st) } } },
                            label = { Text(st.displayName) },
                        )
                    }
                }
            }

            // Timing & Controls
            SectionCard("Timing & Controls") {
                ToggleRow("Smart Word-Length Timing", prefs.timing.smartTimingEnabled) { v ->
                    scope.launch { settingsRepo.update { it.copy(timing = it.timing.copy(smartTimingEnabled = v)) } }
                }
                ToggleRow("Punctuation Pauses", prefs.timing.sentencePauseEnabled) { v ->
                    scope.launch { settingsRepo.update { it.copy(timing = it.timing.copy(sentencePauseEnabled = v)) } }
                }
                ToggleRow("Complexity Timing", prefs.timing.complexityTimingEnabled) { v ->
                    scope.launch { settingsRepo.update { it.copy(timing = it.timing.copy(complexityTimingEnabled = v)) } }
                }
                ToggleRow("Sentence Breaks (blank interval)", prefs.timing.sentenceBreakEnabled) { v ->
                    scope.launch { settingsRepo.update { it.copy(timing = it.timing.copy(sentenceBreakEnabled = v)) } }
                }
                ToggleRow("Speed Ramp", prefs.speedRamp.isEnabled) { v ->
                    scope.launch { settingsRepo.update { it.copy(speedRamp = it.speedRamp.copy(isEnabled = v)) } }
                }
                ToggleRow("Hold to Read", prefs.holdToRead) { v ->
                    scope.launch { settingsRepo.update { it.copy(holdToRead = v) } }
                }
                ToggleRow("Hold Vertical Speed Drag", prefs.holdSpeedAdjust) { v ->
                    scope.launch { settingsRepo.update { it.copy(holdSpeedAdjust = v) } }
                }
                ToggleRow("Keep Screen Awake", prefs.keepScreenAwake) { v ->
                    scope.launch { settingsRepo.update { it.copy(keepScreenAwake = v) } }
                }
                Text("Import Text Cleaning", color = StrobeColors.TextSecondary, fontSize = 12.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    TextCleaningLevel.entries.forEach { lvl ->
                        FilterChip(
                            selected = prefs.textCleaningLevel == lvl,
                            onClick = { scope.launch { settingsRepo.update { it.copy(textCleaningLevel = lvl) } } },
                            label = { Text(lvl.displayName) },
                        )
                    }
                }
            }

            // KOReader Sync + Backup
            SectionCard("KOReader Sync & Backup") {
                ToggleRow("Enable KOReader Sync", prefs.koReaderSyncEnabled) { v ->
                    scope.launch { settingsRepo.update { it.copy(koReaderSyncEnabled = v) } }
                }
                OutlinedTextField(
                    value = prefs.koReaderServerUrl,
                    onValueChange = { u -> scope.launch { settingsRepo.update { it.copy(koReaderServerUrl = u) } } },
                    label = { Text("Server URL") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = prefs.koReaderUsername,
                    onValueChange = { u -> scope.launch { settingsRepo.update { it.copy(koReaderUsername = u) } } },
                    label = { Text("Username") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = koPasswordInput,
                    onValueChange = { pw ->
                        koPasswordInput = pw
                        scope.launch {
                            settingsRepo.update { it.copy(koReaderPasswordMd5 = KoReaderSyncClient.md5Hex(pw)) }
                        }
                    },
                    label = { Text("Password (stored as MD5 hash)") },
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    modifier = Modifier.fillMaxWidth(),
                )
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = {
                        scope.launch {
                            val res = koReaderSync.verifyAuth(
                                KoReaderCredentials(prefs.koReaderServerUrl, prefs.koReaderUsername, prefs.koReaderPasswordMd5)
                            )
                            syncStatusMsg = if (res.isSuccess) "Connected" else res.exceptionOrNull()?.message
                        }
                    }) { Text("Test Auth") }
                    Button(
                        onClick = onSyncAllNow,
                        colors = ButtonDefaults.buttonColors(containerColor = StrobeColors.Accent),
                    ) { Text("Sync Now", color = Color.White) }
                }
                syncStatusMsg?.let { Text(it, color = StrobeColors.TextSecondary, fontSize = 12.sp) }
                HorizontalDivider(color = StrobeColors.Hairline)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = onExportBackup) { Text("Export JSON Backup") }
                    OutlinedButton(onClick = onImportBackup) { Text("Restore Progress") }
                }
            }

            // Acknowledgements
            SectionCard("About & Acknowledgements") {
                Text("Strobe Android (GNU AGPL-3.0)", color = StrobeColors.TextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                Text(
                    "Port of abdeen-labs/rapid-serial-visual-presentation.\n" +
                        "Fonts: Fraunces, Inter, JetBrains Mono, Space Grotesk, PT Sans/Serif (SIL OFL 1.1); PT Mono (ParaType Free Font License).\n" +
                        "TTS: NeuTTS Mini 1 (NeuTTS Open License v1.1, telemetry disabled); Kokoro-82M via sherpa-onnx (Apache-2.0, espeak-ng-data excluded).",
                    color = StrobeColors.TextSecondary,
                    fontSize = 12.sp,
                    lineHeight = 18.sp,
                )
            }
            Spacer(Modifier.height(24.dp))
        }
    }
}

private fun statusText(state: ModelInstallState): String = when (state) {
    ModelInstallState.Installed -> "Installed offline"
    ModelInstallState.NotInstalled -> "Not downloaded"
    is ModelInstallState.Downloading -> state.status
    is ModelInstallState.RuntimeMissing -> state.detail
    is ModelInstallState.Error -> state.message
}

@Composable
private fun SectionCard(title: String, content: @Composable () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(StrobeColors.ElevatedSurface)
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(title, fontFamily = StrobeFonts.frauncesDisplay(18f), fontSize = 18.sp, color = StrobeColors.TextPrimary)
        content()
    }
}

@Composable
private fun ToggleRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable { onChange(!checked) }
            .padding(vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, color = StrobeColors.TextPrimary, fontSize = 14.sp, modifier = Modifier.weight(1f))
        Switch(checked = checked, onCheckedChange = onChange)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TextInputScreen(
    onSave: (title: String?, body: String) -> Unit,
    onBack: () -> Unit,
) {
    var title by remember { mutableStateOf("") }
    var body by remember { mutableStateOf("") }
    val wordCount = remember(body) { body.trim().split(Regex("""\s+""")).count { it.isNotEmpty() } }

    Scaffold(
        containerColor = StrobeColors.Background,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(containerColor = StrobeColors.Background),
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = StrobeColors.TextPrimary)
                    }
                },
                title = { Text("New Text", fontFamily = StrobeFonts.frauncesDisplay(20f), color = StrobeColors.TextPrimary) },
                actions = {
                    TextButton(
                        enabled = wordCount > 0,
                        onClick = { onSave(title.takeIf { it.isNotBlank() }, body) },
                    ) { Text("Add", color = if (wordCount > 0) StrobeColors.Accent else StrobeColors.TextSecondary) }
                },
            )
        },
    ) { padding ->
        Column(modifier = Modifier.fillMaxSize().padding(padding).padding(16.dp)) {
            OutlinedTextField(
                value = title,
                onValueChange = { title = it },
                label = { Text("Title (optional)") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(10.dp))
            OutlinedTextField(
                value = body,
                onValueChange = { body = it },
                label = { Text("Paste or write text ($wordCount words)") },
                modifier = Modifier.fillMaxWidth().weight(1f),
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddArticleScreen(
    onAddUrl: (String) -> Unit,
    status: String?,
    onBack: () -> Unit,
) {
    var url by remember { mutableStateOf("") }
    Scaffold(
        containerColor = StrobeColors.Background,
        topBar = {
            TopAppBar(
                colors = TopAppBarDefaults.topAppBarColors(containerColor = StrobeColors.Background),
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = StrobeColors.TextPrimary)
                    }
                },
                title = { Text("Add Article", fontFamily = StrobeFonts.frauncesDisplay(20f), color = StrobeColors.TextPrimary) },
            )
        },
    ) { padding ->
        Column(modifier = Modifier.fillMaxSize().padding(padding).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedTextField(
                value = url,
                onValueChange = { url = it },
                label = { Text("Web article URL") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
            Button(
                enabled = url.isNotBlank(),
                onClick = { onAddUrl(url) },
                colors = ButtonDefaults.buttonColors(containerColor = StrobeColors.Accent),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text("Fetch & Add", color = Color.White)
            }
            status?.let { Text(it, color = StrobeColors.TextSecondary, fontSize = 13.sp) }
        }
    }
}
