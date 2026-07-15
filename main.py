import queue
import threading
from pynput import keyboard

from config import HOTKEY, DEBUG_KEYS, MAX_RECORDING_SECONDS, DEFAULT_MODE
from audio import AudioRecorder
from transcribe import Transcriber
from clean import Cleaner
from inject import inject_text
from ui import VoiceexApp

recorder = AudioRecorder()
transcriber = Transcriber()
cleaner = Cleaner()

_recording = False
_lock = threading.Lock()
_queue = queue.Queue()
_current_mode = DEFAULT_MODE
_watchdog = None

app = VoiceexApp(on_mode_change=lambda mode: _set_mode(mode))


def _set_mode(mode):
    global _current_mode
    _current_mode = mode


def _worker():
    # Single consumer: every recording is processed strictly in order, so
    # overlapping hotkey presses can never inject text out of sequence.
    while True:
        audio, mode = _queue.get()
        app.set_status("processing")
        try:
            print("[transcribing...]")
            raw = transcriber.transcribe(audio)
            if not raw:
                print("[nothing heard]")
                continue
            print(f"[raw]     {raw}")

            cleaned = cleaner.clean(raw, mode)
            print(f"[cleaned] {cleaned}")

            inject_text(cleaned)
            app.set_last_transcript(cleaned)
        except Exception as e:
            print(f"[error] {e}")
        finally:
            if _queue.empty():
                app.set_status("idle")
            _queue.task_done()


def _stop_and_enqueue(reason=""):
    global _recording, _watchdog
    with _lock:
        if not _recording:
            return
        _recording = False
    if _watchdog:
        _watchdog.cancel()
        _watchdog = None
    audio = recorder.stop()
    if reason:
        print(f"[{reason}]")
    if audio is None or len(audio) < 1600:  # ignore < 0.1s
        print("[too short, ignored]")
        app.set_status("idle")
        return
    _queue.put((audio, _current_mode))


def on_press(key):
    global _recording, _watchdog
    if DEBUG_KEYS:
        print(f"[key down] {key!r}")
    if key != HOTKEY:
        return
    with _lock:
        if _recording:
            return
        _recording = True
    print("[recording]")
    app.set_status("recording")
    recorder.start()
    # Safety valve: if a key-release event is ever dropped by the OS, this
    # forces the recording to stop instead of leaving the hotkey stuck.
    _watchdog = threading.Timer(MAX_RECORDING_SECONDS, lambda: _stop_and_enqueue("max duration reached"))
    _watchdog.daemon = True
    _watchdog.start()


def on_release(key):
    if DEBUG_KEYS:
        print(f"[key up]   {key!r}")
    if key != HOTKEY:
        return
    _stop_and_enqueue()


def main():
    threading.Thread(target=_worker, daemon=True).start()
    listener = keyboard.Listener(on_press=on_press, on_release=on_release)
    listener.start()
    print(f"Voiceex ready. Hold {HOTKEY} to dictate. Menu bar icon shows status.\n")
    if DEBUG_KEYS:
        print("[debug] DEBUG_KEYS is on — every key event will be logged.")
    app.run()


if __name__ == "__main__":
    main()
