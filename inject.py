import time
import pyperclip
from pynput.keyboard import Controller, Key

_kb = Controller()


def inject_text(text):
    prev = pyperclip.paste()
    pyperclip.copy(text)
    time.sleep(0.05)  # let clipboard settle
    with _kb.pressed(Key.cmd):
        _kb.tap("v")
    time.sleep(0.1)
    pyperclip.copy(prev)  # restore previous clipboard
