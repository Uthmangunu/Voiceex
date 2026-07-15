import rumps
from config import MODES, DEFAULT_MODE

_ICONS = {"idle": "🎙️", "recording": "🔴", "processing": "⏳"}


class VoiceexApp(rumps.App):
    def __init__(self, on_mode_change=None):
        super().__init__("Voiceex", title=_ICONS["idle"], quit_button="Quit Voiceex")
        self.mode = DEFAULT_MODE
        self._on_mode_change = on_mode_change

        self._mode_items = {}
        for name, info in MODES.items():
            item = rumps.MenuItem(f"{info['icon']} {name} Mode", callback=self._select_mode)
            item.state = name == self.mode
            self._mode_items[item.title] = name
            self.menu.add(item)

        self.menu.add(rumps.separator)
        self._last_item = rumps.MenuItem("Last: —")
        self._last_item.set_callback(None)
        self.menu.add(self._last_item)

    def _select_mode(self, sender):
        for item in self.menu.values():
            if item.title in self._mode_items:
                item.state = item.title == sender.title
        self.mode = self._mode_items[sender.title]
        if self._on_mode_change:
            self._on_mode_change(self.mode)

    def set_status(self, status):
        self.title = _ICONS.get(status, _ICONS["idle"])

    def set_last_transcript(self, text):
        preview = text if len(text) <= 48 else text[:48] + "…"
        self._last_item.title = f"Last: {preview}"
