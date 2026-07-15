import requests
from config import OLLAMA_HOST, OLLAMA_MODEL, MODES, DEFAULT_MODE


class Cleaner:
    def clean(self, text, mode=DEFAULT_MODE):
        if not text:
            return text
        prompt_template = MODES.get(mode, MODES[DEFAULT_MODE])["prompt"]
        try:
            resp = requests.post(
                f"{OLLAMA_HOST}/api/generate",
                json={"model": OLLAMA_MODEL, "prompt": prompt_template.format(text=text), "stream": False},
                timeout=30,
            )
            resp.raise_for_status()
            return resp.json()["response"].strip()
        except Exception as e:
            print(f"[clean] Ollama unavailable ({e}), using raw transcript")
            return text
