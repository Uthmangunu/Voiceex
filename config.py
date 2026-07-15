from pynput import keyboard

# Hold this key to record, release to transcribe and inject
HOTKEY = keyboard.Key.alt_r  # Right Option (⌥) — change to any pynput key

# Print every raw key event pynput sees. Turn on temporarily if the hotkey
# seems dead — it lets you confirm what key object your hardware actually sends.
DEBUG_KEYS = False

# Safety valve: force-stop and process a recording that's been open this long,
# in case a key-release event ever gets dropped by the OS and the hotkey
# would otherwise look "stuck" forever.
MAX_RECORDING_SECONDS = 60

# Whisper model: "tiny", "base", "small", "medium", "large-v3"
# "small" is meaningfully more accurate than "base" while staying fast on CPU.
WHISPER_MODEL = "small"

# Ollama
OLLAMA_HOST = "http://localhost:11434"
OLLAMA_MODEL = "llama3.2"

# Audio
SAMPLE_RATE = 16000  # Hz — whisper expects 16kHz

# Dictation modes: each has its own cleanup behavior.
DEFAULT_MODE = "Work"
MODES = {
    "Work": {
        "icon": "💼",
        "prompt": """\
Clean up this voice transcript for a professional context. Rules:
- Remove filler words (um, uh, like, you know, so)
- Fix punctuation and capitalization
- Fix self-corrections: keep only the final intended version ("5pm no actually 6pm" → "6pm")
- Prefer complete sentences and standard grammar suitable for professional writing
- Do not add, remove, or change any actual content or meaning
- Output only the cleaned text, nothing else

Transcript: {text}""",
    },
    "Chat": {
        "icon": "💬",
        "prompt": """\
Clean up this voice transcript for a casual chat message. Rules:
- Remove filler words (um, uh, like, you know, so)
- Fix punctuation and capitalization
- Fix self-corrections: keep only the final intended version ("5pm no actually 6pm" → "6pm")
- Keep contractions, casual phrasing, and an informal tone — do not formalize it
- Do not add, remove, or change any actual content or meaning
- Output only the cleaned text, nothing else

Transcript: {text}""",
    },
}
