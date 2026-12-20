"""Hutred relay: посредник для друзей, у которых сервисы заблокированы.

Принимает запрос вида  GET /r?u=<адрес>  от приложения Hutred, проверяет,
что это вошедший пользователь Hutred (через Supabase), и сам скачивает
адрес — только с музыкальных сервисов из списка ниже. Ответ отдаётся
потоком, с поддержкой перемотки (Range).
"""
import asyncio
import glob
import hashlib
import hmac
import json
import os
import re
import shutil
import tempfile
import time
from urllib.parse import urlsplit

from aiohttp import ClientSession, ClientTimeout, TCPConnector, web

SUPABASE_URL = os.environ["SUPABASE_URL"].rstrip("/")

# Только эти сервисы — из сервера не сделать прокси «для всего интернета».
ALLOWED = (
    "youtube.com", "youtu.be", "googlevideo.com", "ytimg.com", "googleapis.com",
    "soundcloud.com", "sndcdn.com", "soundcloud.cloud",
    "spotify.com", "scdn.co", "spotifycdn.com",
    "genius.com", "groq.com", "lrclib.net",
    "itunes.apple.com", "mzstatic.com",
    "music.yandex.ru", "api.music.yandex.net",
)
# Эти заголовки не пересылаем ни туда, ни обратно.
HOP = {
    "host", "connection", "keep-alive", "proxy-authorization", "te", "trailer",
    "transfer-encoding", "upgrade", "content-length", "apikey", "x-hutred-user",
    "x-spotify-auth", "x-forwarded-for", "x-forwarded-proto", "x-forwarded-host",
    "via", "x-real-ip",
}
PASS_BACK = (
    "content-type", "content-length", "content-range", "accept-ranges",
    "content-encoding", "cache-control", "etag", "last-modified", "location",
)

_auth_cache: dict[str, float] = {}
stats = {"started": time.time(), "requests": 0, "bytes": 0, "denied": 0, "users": set()}


def allowed(url: str) -> bool:
    try:
        p = urlsplit(url)
    except ValueError:
        return False
    if p.scheme not in ("http", "https") or not p.hostname:
        return False
    h = p.hostname.lower()
    return any(h == d or h.endswith("." + d) for d in ALLOWED)


async def check_user(app: web.Application, token: str | None, key: str | None) -> bool:
    """Пускаем только вошедших в Hutred: токен проверяет сам Supabase."""
    if not token or not key:
        return False
    h = hashlib.sha256(token.encode()).hexdigest()
    exp = _auth_cache.get(h)
    if exp and exp > time.time():
        return True
    try:
        async with app["session"].get(
            f"{SUPABASE_URL}/auth/v1/user",
            headers={"apikey": key, "Authorization": f"Bearer {token}"},
            timeout=ClientTimeout(total=8),
        ) as r:
            if r.status != 200:
                return False
            data = await r.json()
            stats["users"].add(data.get("id"))
    except Exception:
        return False
    _auth_cache[h] = time.time() + 15 * 60
    if len(_auth_cache) > 5000:
        now = time.time()
        for k in [k for k, v in _auth_cache.items() if v < now]:
            _auth_cache.pop(k, None)
    return True


async def relay(req: web.Request) -> web.StreamResponse:
    target = req.query.get("u", "")
    if not allowed(target):
        stats["denied"] += 1
        return web.Response(status=403, text="host not allowed")
    token = req.headers.get("x-hutred-user") or req.query.get("t")
    key = req.headers.get("apikey") or req.query.get("k")
    if not await check_user(req.app, token, key):
        stats["denied"] += 1
        return web.Response(status=401, text="sign in to Hutred")

    headers = {k: v for k, v in req.headers.items() if k.lower() not in HOP}
    spotify_auth = req.headers.get("x-spotify-auth")
    if spotify_auth:
        headers["Authorization"] = spotify_auth
    body = await req.read() if req.can_read_body else None
    stats["requests"] += 1
    try:
        upstream = await req.app["session"].request(
            req.method, target, headers=headers, data=body or None,
            allow_redirects=True, timeout=ClientTimeout(total=None, sock_connect=15, sock_read=60),
        )
    except Exception as e:
        return web.Response(status=502, text=f"upstream error: {e}")
    async with upstream:
        resp = web.StreamResponse(status=upstream.status)
        for name in PASS_BACK:
            v = upstream.headers.get(name)
            if v is not None:
                resp.headers[name] = v
        await resp.prepare(req)
        async for chunk in upstream.content.iter_chunked(64 * 1024):
            stats["bytes"] += len(chunk)
            await resp.write(chunk)
        await resp.write_eof()
        return resp


# ---------------------------------------------------------------- YouTube
# GET /yt?id=<11 символов> — сервер сам достаёт звук через yt-dlp (с PO-токенами
# от bgutil и выходом через VLESS), кладёт в кэш на HDD и отдаёт файлом
# с перемоткой (Range). Для тех, у кого YouTube в приложении не отдаёт видео.
YT_CACHE = os.environ.get("YT_CACHE", "/srv/hutred/cache/yt")
YT_CACHE_GB = float(os.environ.get("YT_CACHE_GB", "50"))
POT_URL = os.environ.get("POT_URL", "http://127.0.0.1:4416")
YT_COOKIES = os.environ.get("YT_COOKIES", "/etc/hutred/yt-cookies.txt")
YT_ID = re.compile(r"^[A-Za-z0-9_-]{11}$")
_yt_locks: dict[str, asyncio.Lock] = {}
_yt_slots = asyncio.Semaphore(int(os.environ.get("YT_PARALLEL", "3")))
TYPES = {"m4a": "audio/mp4", "mp4": "audio/mp4", "webm": "audio/webm", "opus": "audio/ogg",
         "mp3": "audio/mpeg"}


def _yt_cached(key: str) -> str | None:
    for p in glob.glob(os.path.join(YT_CACHE, f"{key}.*")):
        if not p.endswith((".part", ".ytdl", ".tmp")):
            return p
    return None


def _yt_download(key: str, url: str, fmt: str) -> str:
    import yt_dlp  # только в venv домашнего сервера

    os.makedirs(YT_CACHE, exist_ok=True)
    opts = {
        "format": fmt,
        "outtmpl": os.path.join(YT_CACHE, f"{key}.%(ext)s"),
        "quiet": True, "no_warnings": True, "noplaylist": True, "noprogress": True,
        "retries": 3, "socket_timeout": 20,
        "extractor_args": {"youtubepot-bgutilhttp": {"base_url": [POT_URL]}},
    }
    proxy = os.environ.get("HTTPS_PROXY")
    if proxy:
        opts["proxy"] = proxy
    cookies = None
    if url.startswith("https://www.youtube.com/") and os.path.exists(YT_COOKIES):
        # yt-dlp дописывает cookies в файл — работаем с копией.
        fd, cookies = tempfile.mkstemp(suffix=".txt")
        os.close(fd)
        shutil.copyfile(YT_COOKIES, cookies)
        opts["cookiefile"] = cookies
    try:
        with yt_dlp.YoutubeDL(opts) as y:
            y.extract_info(url, download=True)
    finally:
        if cookies:
            os.unlink(cookies)
    path = _yt_cached(key)
    if not path:
        raise RuntimeError("yt-dlp ничего не скачал")
    _yt_trim()
    return path


def _yt_trim() -> None:
    """Кэш больше лимита — удаляем давно не слушанное."""
    files = [(os.stat(p), p) for p in glob.glob(os.path.join(YT_CACHE, "*")) if os.path.isfile(p)]
    total = sum(st.st_size for st, _ in files)
    limit = YT_CACHE_GB * 1e9
    for st, p in sorted(files, key=lambda f: f[0].st_mtime):
        if total <= limit:
            break
        try:
            os.unlink(p)
            total -= st.st_size
        except OSError:
            pass


SC_ID = re.compile(r"^[0-9]{1,15}$")


# Подписанные ссылки для фоновых загрузок на телефоне: системный загрузчик
# качает без токена входа (тот живёт час), а подпись — сутки.
RELAY_SECRET = os.environ.get("RELAY_SECRET", "").encode()
SIGN_TTL = 24 * 3600


def _sig(kind: str, vid: str, exp: int) -> str:
    return hmac.new(RELAY_SECRET, f"{kind}:{vid}:{exp}".encode(), hashlib.sha256).hexdigest()[:32]


def _target(kind: str, vid: str):
    """(ключ кэша, адрес, формат) или None, если id кривой."""
    if kind == "sc":
        if not SC_ID.match(vid):
            return None
        # AAC/MP3 — их играет и iPhone (Opus — нет).
        return (f"sc_{vid}", f"https://api.soundcloud.com/tracks/{vid}",
                "bestaudio[acodec^=mp4a]/bestaudio[ext=mp3]/bestaudio[ext=m4a]/bestaudio")
    if not YT_ID.match(vid):
        return None
    return (vid, f"https://www.youtube.com/watch?v={vid}",
            "bestaudio[ext=m4a]/bestaudio[acodec^=mp4a]/bestaudio")


async def _ensure(kind: str, vid: str) -> str:
    """Файл в кэше: есть — сразу, нет — скачиваем (один раз на id)."""
    key, url, fmt = _target(kind, vid)
    path = _yt_cached(key)
    if path:
        stats["cache_hits"] = stats.get("cache_hits", 0) + 1
        return path
    lock = _yt_locks.setdefault(key, asyncio.Lock())
    async with lock:
        path = _yt_cached(key)
        if path:
            return path
        try:
            async with _yt_slots:
                return await asyncio.wait_for(asyncio.to_thread(_yt_download, key, url, fmt), 180)
        except Exception as e:
            stats[f"{kind}_failed"] = stats.get(f"{kind}_failed", 0) + 1
            msg = str(e).replace("\n", " ")[-300:] or type(e).__name__
            stats["last_error"] = f"{kind} {vid}: {msg[-160:]}"
            raise RuntimeError(msg) from e
        finally:
            _yt_locks.pop(key, None)


async def media(req: web.Request) -> web.StreamResponse:
    """/yt?id=<видео YouTube> или /sc?id=<id трека SoundCloud>."""
    kind = "sc" if req.path == "/sc" else "yt"
    vid = req.query.get("id", "")
    if _target(kind, vid) is None:
        return web.Response(status=400, text="bad id")
    exp, sig = req.query.get("exp", ""), req.query.get("sig", "")
    signed = (RELAY_SECRET and exp.isdigit() and int(exp) > time.time()
              and hmac.compare_digest(sig, _sig(kind, vid, int(exp))))
    if not signed:
        token = req.headers.get("x-hutred-user") or req.query.get("t")
        apikey = req.headers.get("apikey") or req.query.get("k")
        if not await check_user(req.app, token, apikey):
            stats["denied"] += 1
            return web.Response(status=401, text="sign in to Hutred")
    stats[kind] = stats.get(kind, 0) + 1
    try:
        path = await _ensure(kind, vid)
    except Exception as e:
        return web.Response(status=502, text=f"{kind}: {e}")
    os.utime(path)  # для очистки кэша: слушали недавно
    ext = path.rsplit(".", 1)[-1]
    return web.FileResponse(path, headers={"Content-Type": TYPES.get(ext, "application/octet-stream"),
                                           "Cache-Control": "private, max-age=86400"})


async def sign(req: web.Request) -> web.Response:
    """POST /sign {"items": [["yt", id], ["sc", id], ...]} → подписанные ссылки.
    Заодно сервер начинает качать эти треки, чтобы телефону отдать их сразу."""
    if not RELAY_SECRET:
        return web.Response(status=501, text="no RELAY_SECRET")
    token = req.headers.get("x-hutred-user")
    apikey = req.headers.get("apikey")
    if not await check_user(req.app, token, apikey):
        return web.Response(status=401, text="sign in to Hutred")
    try:
        items = (await req.json()).get("items", [])[:500]
    except Exception:
        return web.Response(status=400, text="bad json")
    exp = int(time.time()) + SIGN_TTL
    out = []
    for it in items:
        if not (isinstance(it, list) and len(it) == 2):
            out.append(None)
            continue
        kind, vid = str(it[0]), str(it[1])
        if kind not in ("yt", "sc") or _target(kind, vid) is None:
            out.append(None)
            continue
        out.append(f"/{kind}?id={vid}&exp={exp}&sig={_sig(kind, vid, exp)}")
        task = asyncio.create_task(_ensure(kind, vid))
        task.add_done_callback(lambda t: t.exception())  # ошибки — в статистике
    return web.Response(text=json.dumps({"urls": out}), content_type="application/json")


def _cache_info() -> tuple[int, float]:
    files = [p for p in glob.glob(os.path.join(YT_CACHE, "*")) if os.path.isfile(p)]
    return len(files), sum(os.path.getsize(p) for p in files) / 1e9


async def health(_: web.Request) -> web.Response:
    files, gb = await asyncio.to_thread(_cache_info)
    up = int(time.time() - stats["started"])
    return web.json_response({
        "ok": True,
        "uptime_sec": up,
        "requests": stats["requests"],
        "gb_sent": round(stats["bytes"] / 1e9, 3),
        "users_seen": len(stats["users"]),
        "denied": stats["denied"],
        "yt": stats.get("yt", 0),
        "yt_failed": stats.get("yt_failed", 0),
        "sc": stats.get("sc", 0),
        "sc_failed": stats.get("sc_failed", 0),
        "cache_hits": stats.get("cache_hits", 0),
        "cache_files": files,
        "cache_gb": round(gb, 2),
        "cache_limit_gb": YT_CACHE_GB,
        "last_error": stats.get("last_error"),
    })


async def on_start(app: web.Application) -> None:
    app["session"] = ClientSession(
        connector=TCPConnector(limit=200, ttl_dns_cache=300),
        auto_decompress=False,
        # HTTPS_PROXY из окружения — выход в интернет через VLESS (домашний сервер).
        trust_env=True,
    )


async def on_stop(app: web.Application) -> None:
    await app["session"].close()


def main() -> None:
    app = web.Application(client_max_size=8 * 1024 * 1024)
    app.on_startup.append(on_start)
    app.on_cleanup.append(on_stop)
    app.router.add_route("*", "/r", relay)
    app.router.add_get("/health", health)
    app.router.add_get("/yt", media)
    app.router.add_get("/sc", media)
    app.router.add_post("/sign", sign)
    web.run_app(app, host="127.0.0.1", port=8080, access_log=None)


if __name__ == "__main__":
    main()
