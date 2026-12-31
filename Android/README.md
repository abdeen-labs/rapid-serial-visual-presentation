# Strobe for Android

Native Kotlin + Jetpack Compose port of **Strobe** (`abdeen-labs/rapid-serial-visual-presentation`), structured under `Android/` so it merges cleanly back into the upstream repository without touching any iOS/macOS targets.

## Architecture

- **`core-engine`** (pure Kotlin/JVM): `RSVPEngine` (monotonic `nanoTime()` deadline anchoring + `rampElapsed` slider pull-in fix), `Tokenizer` (dash splitting, suspended hyphens, number/era/meridiem units, ICU CJK segmentation), `PunctuationPause`, `CompoundWord`, `Acronym`, `SentenceBreak`, `BlockEnds` (byte-compatible LEB128 varint storage), `ChapterHeading`, `EnclosingMarks`, `SpeedRamp`, `WordComplexityAnalyzer` (pure-Kotlin frequency scorer), `WordOrp` (**Arabic + Hebrew + full RTL**), `ReadingPace`, `ReadingSessionTracker`, `ReadingStatistics`.
- **`core-design`**: Strobe dark-only tokens, `ReaderTextTone` & OKLab-tuned `ReaderHighlightColor`, deterministic FNV-1a `CoverTone` matching iOS, `DocumentCoverView`, `AmbientBackdrop`, and all 7 OFL/ParaType `.ttf` fonts linked directly from `../Strobe/Fonts` at build time (zero binary duplication in git).
- **`core-data`**: Room database (`documents`, `reading_sessions`), `DocumentBlobStore` (`words.utf8` with range reads, `complexity.f32`, `block_ends.varint`, `cover.jpg`), and Jetpack DataStore preferences.
- **`core-import`**: PDF (`PdfBox-Android` + `PdfRenderer` covers, Y-gap heuristic `blockEnds`, running heads removed, multi-outline-per-page retention — no OCR), EPUB (DRM check, Gutenberg boilerplate stripping, cover extraction), Markdown (`commonmark-java` + GFM extensions, front matter, wiki links), DOCX, RTF, HTML (`Jsoup`), web article fetching, and `LikelyDuplicates`. Reuses `../Strobe/Import/ArticleExtractor.js` at build time.
- **`core-speech`**: Dual **UI-selectable** on-device neural TTS engines behind `WordPacer` + `ReadAloudService` (`foregroundServiceType="mediaPlayback"`):
  - **NeuTTS Mini 1** (`neuphonic/neutts-mini-1`, 80 MB, 9 languages, 20 built-in voices, exact UTF-8 byte-span word timings, telemetry unconditionally disabled via `opts.telemetry = 0`).
  - **Kokoro-82M INT8** (`sherpa-onnx` v2.0.4, 132 MB, Apache-2.0, English, uses `lexicon` — GPL `espeak-ng-data` skipped/excluded). `KokoroPronunciations` works out the document's words the lexicon lacks, which sherpa-onnx would otherwise skip in silence.
- **`core-sync`**: **KOReader Sync** REST client (`GET /users/auth`, `PUT/GET /syncs/progress`) matching upstream Issue `#12`, plus local JSON metadata/progress backup & restore.
- **`app`**: Compose UI (Welcome, Library + Continue Reading + Duplicates, Book Page with wide/foldable two-pane layout, Reader with fixed fixation line + single-run `TextMeasurer` ORP + gestures + compact landscape + keyboard shortcuts + Read Aloud quick-switcher, searchable Full-Text Passage view, Statistics bar chart, Settings, New Text, Add Article, `ACTION_SEND`/`ACTION_VIEW`, `strobe://` deep links, `shortcuts.xml`, and Jetpack Glance Continue Reading widget).

## Setup & Build

1. Ensure JDK 21 and Android SDK `android-35` are installed (`local.properties` sets `sdk.dir`).
2. Download `sherpa-onnx-2.0.4.aar` into `core-speech/libs/` (gitignored):
   ```sh
   mkdir -p core-speech/libs
   curl -sL -o core-speech/libs/sherpa-onnx-2.0.4.aar \
     https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.4/sherpa-onnx-2.0.4.aar
   ```
3. *(Optional, to enable native NeuTTS Mini 1 runtime)* Build `neutts.aar` using `neuphonic/neutts/runtime/scripts/build_android.sh` (with telemetry disabled), place it at `core-speech/libs/neutts.aar`, and pass `-Pstrobe.enableNeuTtsNative=true` (it is on in `gradle.properties`, and does nothing without the AAR). Needs NDK `28.2.13676358` and CMake `3.22.1`; build the AAR with `NEUTTS_TELEMETRY_URL= NEUTTS_TELEMETRY_DEFAULT=-1 build_android.sh --abi arm64-v8a,x86_64`.
   - NeuTTS Mini 1 weights (`neutts-backbone-q8_0.gguf`, `neutts-decoder-q8_0.gguf`) are **never in the repository or a shared build**; enter your own Hugging Face token in **Settings ▸ Read Aloud** after accepting terms on `neuphonic/neutts-mini-1`, or import the files locally.
   - **Personal build with a cloned voice:** put the two weight files in `personal-assets/neutts-bundled/` (gitignored), and `<name>.mtv` with `<name>.txt` (exactly what its clip says) in `voices/` there. The app then reads with that voice from the first launch, with no token or download. Don't share such an APK: it holds the person's voice and the gated weights.
4. Build & test:
   ```sh
   ./gradlew :core-engine:test testDebugUnitTest assembleDebug
   ```

## License

GNU Affero General Public License v3.0 (matching upstream Strobe). Bundled fonts keep SIL OFL 1.1 / ParaType licenses; Kokoro-82M keeps Apache-2.0; NeuTTS Mini 1 weights use NeuTTS Open License v1.1 (downloaded separately by the user).
