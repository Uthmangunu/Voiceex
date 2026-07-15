import numpy as np
import sounddevice as sd
from config import SAMPLE_RATE


class AudioRecorder:
    def __init__(self):
        self.frames = []
        self._stream = None

    def start(self):
        self.frames = []
        self._stream = sd.InputStream(
            samplerate=SAMPLE_RATE,
            channels=1,
            dtype="int16",
            callback=self._callback,
        )
        self._stream.start()

    def _callback(self, indata, frames, time, status):
        self.frames.append(indata.copy())

    def stop(self):
        if self._stream is None:
            return None
        self._stream.stop()
        self._stream.close()
        self._stream = None
        if not self.frames:
            return None
        audio = np.concatenate(self.frames, axis=0).flatten()
        return audio.astype("float32") / 32768.0
