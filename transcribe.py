from faster_whisper import WhisperModel
from config import WHISPER_MODEL


class Transcriber:
    def __init__(self):
        print(f"Loading Whisper model '{WHISPER_MODEL}'...")
        self.model = WhisperModel(WHISPER_MODEL, device="cpu", compute_type="int8")
        print("Whisper ready.")

    def transcribe(self, audio_float32):
        segments, _ = self.model.transcribe(
            audio_float32,
            language="en",
            beam_size=5,
            vad_filter=True,
        )
        return " ".join(s.text for s in segments).strip()
