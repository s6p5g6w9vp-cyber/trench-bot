"""Telegram: Benachrichtigungen, Befehle und Speicher (angepinnte Zustands-Nachricht + gzip-Datei)."""
import base64
import gzip
import json
import logging

import aiohttp

log = logging.getLogger("trench")


class Telegram:
    STATE_TAG = "#BOTSTATE"

    def __init__(self, session, cfg):
        self.s = session
        self.cfg = cfg
        self.base = f"https://api.telegram.org/bot{cfg.TELEGRAM_TOKEN}"
        self.offset = 0
        self.state_msg_id = None

    @property
    def enabled(self):
        return bool(self.cfg.TELEGRAM_TOKEN and self.cfg.TELEGRAM_CHAT_ID)

    async def _call(self, method, **params):
        if not self.cfg.TELEGRAM_TOKEN:
            return None
        try:
            async with self.s.post(f"{self.base}/{method}", json=params,
                                   timeout=aiohttp.ClientTimeout(total=35)) as r:
                data = await r.json(content_type=None)
                if not data.get("ok"):
                    log.warning("Telegram %s: %s", method, data.get("description"))
                return data.get("result") if data.get("ok") else None
        except Exception as e:  # noqa: BLE001
            log.warning("Telegram %s Fehler: %s", method, e)
            return None

    async def send(self, text):
        if not self.enabled:
            return None
        log.info("TG: %s", text.replace("\n", " | "))
        return await self._call("sendMessage", chat_id=self.cfg.TELEGRAM_CHAT_ID, text=text[:4000],
                                disable_web_page_preview=True)

    async def updates(self):
        res = await self._call("getUpdates", offset=self.offset, timeout=25,
                               allowed_updates=["message"])
        out = []
        for u in res or []:
            self.offset = u["update_id"] + 1
            msg = u.get("message") or {}
            if not self.cfg.TELEGRAM_CHAT_ID and (msg.get("chat") or {}).get("type") == "private":
                self.cfg.TELEGRAM_CHAT_ID = str(msg["chat"]["id"])   # erste Nachricht = dein Chat
                log.info("TELEGRAM_CHAT_ID erkannt: %s", self.cfg.TELEGRAM_CHAT_ID)
                out.append("/start")
                continue
            if str((msg.get("chat") or {}).get("id")) != str(self.cfg.TELEGRAM_CHAT_ID):
                continue   # nur dein Chat darf steuern
            if msg.get("text"):
                out.append(msg["text"].strip())
        return out

    # ---- Zustand im angepinnten Telegram-Message speichern (übersteht Render-Neustarts)
    async def load_state(self):
        chat = await self._call("getChat", chat_id=self.cfg.TELEGRAM_CHAT_ID)
        pin = (chat or {}).get("pinned_message") or {}
        text = pin.get("text") or ""
        if text.startswith(self.STATE_TAG):
            self.state_msg_id = pin.get("message_id")
            body = text[len(self.STATE_TAG):].strip()
            try:
                if body.startswith("z:"):
                    body = gzip.decompress(base64.b64decode(body[2:])).decode()
                return json.loads(body)
            except (ValueError, OSError):
                return None
        return None

    async def save_blob(self, data: bytes, name: str, old_msg_id=None):
        """Datei (z. B. gzip-Aufzeichnungen) still in den Chat legen. Rückgabe (file_id, msg_id)."""
        if not self.enabled:
            return None, None
        form = aiohttp.FormData()
        form.add_field("chat_id", str(self.cfg.TELEGRAM_CHAT_ID))
        form.add_field("disable_notification", "true")
        form.add_field("document", data, filename=name, content_type="application/gzip")
        try:
            async with self.s.post(f"{self.base}/sendDocument", data=form,
                                   timeout=aiohttp.ClientTimeout(total=60)) as r:
                res = await r.json(content_type=None)
        except Exception as e:  # noqa: BLE001
            log.warning("Telegram sendDocument: %s", e)
            return None, None
        if not res.get("ok"):
            log.warning("Telegram sendDocument: %s", res.get("description"))
            return None, None
        msg = res["result"]
        if old_msg_id:
            await self._call("deleteMessage", chat_id=self.cfg.TELEGRAM_CHAT_ID, message_id=old_msg_id)
        return msg["document"]["file_id"], msg["message_id"]

    async def load_blob(self, file_id):
        info = await self._call("getFile", file_id=file_id)
        if not info or not info.get("file_path"):
            return None
        try:
            url = f"https://api.telegram.org/file/bot{self.cfg.TELEGRAM_TOKEN}/{info['file_path']}"
            async with self.s.get(url, timeout=aiohttp.ClientTimeout(total=60)) as r:
                return await r.read() if r.status == 200 else None
        except Exception as e:  # noqa: BLE001
            log.warning("Telegram Datei laden: %s", e)
            return None

    async def save_state(self, state):
        text = f"{self.STATE_TAG} " + json.dumps(state, separators=(",", ":"))
        if len(text) > 4000:
            state = dict(state)
            for k in ("paper", "live"):
                if k in state:
                    state[k] = dict(state[k], history=[])
            text = f"{self.STATE_TAG} " + json.dumps(state, separators=(",", ":"))
        if len(text) > 4000:          # komprimiert speichern
            raw = gzip.compress(json.dumps(state, separators=(",", ":")).encode(), 9)
            text = f"{self.STATE_TAG} z:" + base64.b64encode(raw).decode()
        if len(text) > 4090:
            log.warning("Zustand zu groß (%d Zeichen)", len(text))
            return
        if self.state_msg_id:
            res = await self._call("editMessageText", chat_id=self.cfg.TELEGRAM_CHAT_ID,
                                   message_id=self.state_msg_id, text=text)
            if res:
                return
        res = await self._call("sendMessage", chat_id=self.cfg.TELEGRAM_CHAT_ID, text=text,
                               disable_notification=True)
        if res:
            self.state_msg_id = res["message_id"]
            await self._call("pinChatMessage", chat_id=self.cfg.TELEGRAM_CHAT_ID,
                             message_id=self.state_msg_id, disable_notification=True)
