"""Dauerhafter Speicher: Render Key Value (Redis) wenn REDIS_URL gesetzt ist, sonst Dateien.

Auf dem Render-Gratis-Plan wird die Festplatte bei jedem Neustart gelöscht. Im Key Value überleben
Aufzeichnungen, Gelerntes, Einstellungen, Smart-Money-Wallets und der Telegram-Chat jeden Neustart.
"""
import asyncio
import logging
import os

log = logging.getLogger("store")
PREFIX = "sniper:"


class FileStore:
    name = "Datei"
    durable = False          # auf Render-Gratis: weg nach Neustart

    def __init__(self, folder):
        self.folder = folder

    def _path(self, key):
        return os.path.join(self.folder, key.replace(":", "_").replace("/", "_"))

    async def get(self, key):
        try:
            with open(self._path(key), "rb") as fh:
                return fh.read()
        except OSError:
            return None

    async def set(self, key, data: bytes):
        path = self._path(key)
        tmp = path + ".tmp"
        with open(tmp, "wb") as fh:
            fh.write(data)
        os.replace(tmp, path)


class RedisStore:
    name = "Render Key Value"
    durable = True

    def __init__(self, url):
        import redis.asyncio as aioredis
        self.r = aioredis.from_url(url, socket_timeout=20, socket_connect_timeout=10, health_check_interval=30)

    async def get(self, key):
        return await self.r.get(PREFIX + key)

    async def set(self, key, data: bytes):
        await self.r.set(PREFIX + key, data)


class MemoryStore:
    """Für Tests."""
    name = "Speicher (Test)"
    durable = True

    def __init__(self):
        self.d = {}

    async def get(self, key):
        return self.d.get(key)

    async def set(self, key, data):
        self.d[key] = bytes(data)


async def open_store(url, folder):
    """Key Value testen; wenn nicht erreichbar → Datei (der Bot läuft trotzdem)."""
    if url:
        try:
            st = RedisStore(url)
            await asyncio.wait_for(st.r.ping(), 15)
            log.info("Speicher: Render Key Value verbunden – Daten überleben Neustarts")
            return st
        except Exception as e:  # noqa: BLE001
            log.warning("Speicher: Key Value nicht erreichbar (%s) – nutze Datei", e)
    return FileStore(folder)
