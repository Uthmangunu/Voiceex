# MUSA

MUSA is a private, local-first voice typing assistant for macOS. Hold **Fn** or either mouse side button, speak naturally, and release: MUSA transcribes, intelligently formats, inserts the result at your cursor, and saves the transcript. Double-tap **Fn** for hands-free listening, then tap **Fn** once to finish.

## What MUSA does

- Types into standard macOS text fields without taking focus.
- Supports hold-to-talk with common mouse back/forward side buttons.
- Shows a bottom-center, audio-reactive listening pill.
- Rejects empty and silent recordings.
- Transcribes locally with the open-source Whisper engine.
- Refines locally with the open-source Llama 3.2 model through Ollama.
- Uses nearby text to choose capitalization, punctuation, tone, and continuity.
- Supports personal vocabulary, slang, names, acronyms, and preferred spellings.
- Learns small corrections you make shortly after insertion.
- Saves transcripts, notes, prompts, contexts, and vocabulary locally.
- Can launch automatically when you sign in.

## Install

Open `outputs/MUSA-Install` and double-click **Install MUSA.command**.

The installer:

1. Copies MUSA to `~/Applications/MUSA.app`.
2. Installs `whisper-cpp` and Ollama with Homebrew if needed.
3. Downloads Whisper `small.en` and Llama 3.2 once.
4. Starts Ollama as a user service.
5. Resets only MUSA's stale Accessibility record after an update.
6. Opens MUSA.

Approve these macOS permissions:

- **Microphone:** required to record dictation.
- **Accessibility:** required to detect Fn globally, inspect the focused text field, and type the result.

Because this development build is ad-hoc signed, each newly compiled version has a different code hash. After an update, approve the newly installed MUSA under **System Settings → Privacy & Security → Accessibility**. Do not repeatedly reinstall an already working build.

## Using MUSA

### Standard dictation

1. Click a text field in any app.
2. Hold **Fn** and speak. The bottom-center status shows Listening, Transcribing, Refining, Inserting, and Done.
3. Release **Fn**.
4. MUSA transcribes, refines, inserts, and saves the text.

### Hands-free dictation

1. Double-tap **Fn**.
2. Speak while the listening pill remains visible.
3. Tap **Fn** once to finish.

Double-tapping Fn is treated exactly like continuing to hold Fn: recording remains active after both keys are released until the next Fn press. The double-tap window is 460 milliseconds.

### Mouse side-button dictation

1. Put the cursor in a text field.
2. Hold either mouse side button while speaking.
3. Release it to transcribe and insert the result.

MUSA captures the two common side buttons (macOS button numbers 4 and 5), so they do not also trigger browser back/forward navigation while MUSA is running. Regular left click, right click, and scroll-wheel click are unchanged.

### Personal vocabulary

Open **Vocabulary**, press `+`, and add:

- Names: `Bola Tinubu`, `Uthman`.
- Slang: `no wahala`, `cooked`, `rizz`.
- Acronyms and products: `API`, `OpenAI`, `FigJam`.
- Preferred spellings and short examples.

Vocabulary is supplied to Whisper and the local editor on every dictation.

### Personal context

Open **Contexts** and describe recurring background such as your work, projects, contacts, writing preferences, or subject matter. Context is used to disambiguate speech; it is not inserted into the output.

## Smart formatting

After Whisper produces raw text of four words or more, MUSA asks local Llama 3.2 to:

- Remove filler words and clear false starts.
- Handle phrases such as “scratch that” and “I mean”.
- Format paragraphs, lists, capitalization, and punctuation.
- Correct an obvious transcription spelling error when the sentence, vocabulary, or nearby text strongly supports it.
- Preserve slang, personality, names, numbers, and intent.
- Continue naturally from text near the cursor.
- Keep chats casual and longer documents structured.

If Ollama or Llama is unavailable, MUSA immediately falls back to rule-based cleanup and still inserts the Whisper transcript.

Short dictations skip the Llama pass to keep insertion fast. Longer requests use Ollama's non-streaming local API with a five-second timeout; on timeout, MUSA inserts the Whisper result instead. Transcript history is never placed into the editor prompt, preventing an earlier dictation from being repeated. MUSA does not train or fine-tune model weights on private conversations.

## Context awareness and privacy

When dictation starts in another app, MUSA reads:

- The active app name.
- At most roughly 500 characters before and after the cursor.
- The current selection range.

That bounded context is processed locally by Llama. It is not sent to MUSA servers—there are no MUSA servers. Avoid granting Accessibility access if you do not want MUSA to inspect focused text fields.

MUSA never targets secure password fields intentionally, but macOS and individual apps ultimately control which Accessibility attributes are exposed.

## Automatic learning

MUSA remembers the inserted text and checks the same text field after ten seconds. If it detects a small, localized edit, it stores that correction in:

`~/Library/Application Support/Musa/learned-corrections.json`

Learned replacements are used in future dictations and added to the personal transcription context. Large or ambiguous document changes are ignored.

## Local data

- Library: `~/Library/Application Support/Musa/library.json`
- Learned corrections: `~/Library/Application Support/Musa/learned-corrections.json`
- Whisper model: `~/Library/Application Support/Musa/models/ggml-small.en.bin`
- Llama model: managed locally by Ollama
- Temporary recording: the macOS temporary directory, overwritten by the next recording

## Architecture

```text
Fn event
  → AVAudioRecorder
  → silence check
  → whisper.cpp + personal prompt
  → Llama 3.2 + nearby context
  → local cleanup + learned corrections
  → Unicode keyboard events
  → transcript library
  → correction observer
```

The app is written in SwiftUI. Global Fn capture and text insertion use macOS Core Graphics and Accessibility APIs.

## AirPods and other microphones

MUSA currently records from the macOS default input. Connecting AirPods may switch the default input or Bluetooth audio profile. If recording stops:

1. Open **System Settings → Sound → Input**.
2. Select the AirPods microphone and confirm its level meter moves, or select **MacBook Microphone** while keeping AirPods as output.
3. Try dictation again.

An in-app microphone picker is planned but not included yet.

## Troubleshooting

### “Enable MUSA in Accessibility” appears while it looks enabled

The displayed entry belongs to an older ad-hoc code hash. Run the installer once, approve the newly opened MUSA, quit it, and reopen it. The installer resets only MUSA's stale record.

### Fn does nothing

- Confirm Accessibility permission.
- Check whether macOS maps Fn to Emoji or input-source switching.
- Temporarily disable keyboard-remapping tools such as Karabiner.
- Reopen MUSA.

### The orb appears but no text is inserted

- Test in Apple Notes first.
- Confirm a standard editable text field was focused before pressing Fn.
- Secure fields and some custom app controls reject Accessibility input.

### Smart formatting is unavailable

Run:

```sh
brew services start ollama
ollama pull llama3.2
ollama list
```

MUSA continues working with Whisper even when the editor is unavailable.

### The model is missing

Run **Install MUSA.command** again. It downloads only missing dependencies and models.

## Development

Requirements:

- macOS 14 or newer
- Swift 6 toolchain
- Homebrew
- `whisper-cpp`
- Ollama with `llama3.2`

Build:

```sh
swift build -c release
```

### Automatic local updates

Run this once to connect the installed app to GitHub:

```sh
./scripts/install-auto-update.zsh
```

The installer creates a clean source mirror at `~/Library/Application Support/Musa/source`. This avoids macOS privacy restrictions that prevent a background LaunchAgent from reading development folders inside Documents.

The per-user background updater:

- Watches the mirrored `Package.swift`, `Sources`, `Resources`, and `scripts`.
- Checks GitHub `main` every 60 seconds and accepts fast-forward updates.
- Builds into a staging directory before touching the installed app.
- Keeps the last working MUSA app when compilation or signing fails.
- Signs with the first available Apple Development identity so the app keeps a stable macOS permission identity.
- Installs successful builds at `~/Applications/MUSA.app` and reopens the app.

Changes made with Codex are committed and merged into GitHub `main`; the mirror then receives them automatically. If the mirrored working tree contains local edits, the updater builds those edits but does not pull over them. Logs are stored at `~/Library/Application Support/Musa/updater/update.log`.

The packaged app is assembled under `outputs/MUSA-Install/MUSA.app` and ad-hoc signed for local use.

## Python prototype (voiceex-cli)

The repo also contains a small, separate Python command-line prototype (`main.py`, `audio.py`, `transcribe.py`, `clean.py`, `inject.py`, `config.py`, `ui.py`) — an earlier, lighter-weight experiment with the same hold-to-talk → transcribe → clean → paste idea, now living as a proper macOS menu bar app.

### Setup

```sh
python3 -m venv venv
source venv/bin/activate
pip install -r requirements.txt
ollama pull llama3.2   # optional but recommended for cleanup
python main.py
```

Grant the running terminal/Python process **Accessibility** and **Input Monitoring** in System Settings → Privacy & Security the first time — without both, the global hotkey silently does nothing.

### Using it

- Hold **Right Option (⌥)** to record, release to transcribe, clean up, and paste at the cursor.
- A menu bar icon shows status: 🎙️ idle, 🔴 recording, ⏳ processing.
- Pick **Work Mode** or **Chat Mode** from the menu bar to change how the transcript gets cleaned up (professional vs. casual tone). The mode applies to the *next* recording you start.
- The menu also shows a preview of your last cleaned transcript.
- Processing is serialized: if you start a new recording while a previous one is still transcribing/cleaning/pasting, it queues and runs after, in order — so text can never get pasted out of sequence.
- If a key-release event is ever dropped by macOS, a recording auto-stops after `MAX_RECORDING_SECONDS` (default 60s) instead of leaving the hotkey stuck.
- Set `DEBUG_KEYS = True` in `config.py` to log every raw key event pynput sees — useful if the hotkey doesn't seem to fire, since it shows you exactly what key object your hardware/layout actually sends.

Config lives in `config.py`: hotkey, Whisper model size (`small` by default), Ollama host/model, and the per-mode cleanup prompts.

## Current limitations

- English Whisper model only. MUSA uses `small.en` for stronger accent and proper-noun recognition than `base.en`.
- Automatic learning handles small localized corrections, not arbitrary rewrites.
- Nearby-context quality depends on what the target app exposes through Accessibility.
- Local Llama formatting is less capable than the largest commercial cloud models.
- AirPods input selection follows the macOS system default.
- This local development build is not notarized for public distribution.
