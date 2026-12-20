#!/usr/bin/env python3
"""Превращает ссылку vless://... в конфиг Xray с локальным входом.

Вход: HTTP-прокси на 127.0.0.1:10809 (посредник Hutred) и :10810 (контейнеры Docker).
Выход: VLESS-сервер из ссылки. Запуск: vless2xray.py <файл со ссылкой> <config.json>
"""
import json
import sys
from urllib.parse import parse_qs, unquote, urlsplit


def build(link: str) -> dict:
    u = urlsplit(link.strip())
    if u.scheme != "vless" or not u.username or not u.hostname:
        raise SystemExit("Это не vless://-ссылка")
    q = {k: v[0] for k, v in parse_qs(u.query).items()}
    net = q.get("type", "tcp")
    sec = q.get("security", "none")

    user = {"id": unquote(u.username), "encryption": q.get("encryption", "none")}
    if q.get("flow"):
        user["flow"] = q["flow"]

    stream: dict = {"network": net, "security": sec}
    sni = q.get("sni") or q.get("host") or u.hostname
    fp = q.get("fp", "chrome")
    if sec == "reality":
        stream["realitySettings"] = {
            "serverName": sni, "fingerprint": fp,
            "publicKey": q.get("pbk", ""), "shortId": q.get("sid", ""),
            "spiderX": unquote(q.get("spx", "")),
        }
    elif sec == "tls":
        tls = {"serverName": sni, "fingerprint": fp}
        if q.get("alpn"):
            tls["alpn"] = unquote(q["alpn"]).split(",")
        stream["tlsSettings"] = tls

    path = unquote(q.get("path", "/"))
    host = q.get("host", "")
    if net == "ws":
        stream["wsSettings"] = {"path": path, "headers": {"Host": host} if host else {}}
    elif net == "grpc":
        stream["grpcSettings"] = {"serviceName": unquote(q.get("serviceName", "")),
                                  "multiMode": q.get("mode") == "multi"}
    elif net in ("xhttp", "splithttp"):
        stream["network"] = "xhttp"
        stream["xhttpSettings"] = {"path": path, "host": host, "mode": q.get("mode", "auto")}
    elif net == "httpupgrade":
        stream["httpupgradeSettings"] = {"path": path, "host": host}
    elif net == "tcp" and q.get("headerType") == "http":
        stream["tcpSettings"] = {"header": {"type": "http", "request": {
            "path": [path], "headers": {"Host": [host]} if host else {}}}}

    return {
        "log": {"loglevel": "warning"},
        "inbounds": [
            {"tag": "hutred", "listen": "127.0.0.1", "port": 10809,
             "protocol": "http", "settings": {}},
            # Для контейнеров (функции Supabase). Снаружи порт закрыт ufw,
            # открыт только для сетей Docker (172.16.0.0/12).
            {"tag": "docker", "listen": "0.0.0.0", "port": 10810,
             "protocol": "http", "settings": {}},
        ],
        "outbounds": [
            {"tag": "vless", "protocol": "vless", "streamSettings": stream,
             "settings": {"vnext": [{"address": u.hostname, "port": u.port or 443,
                                     "users": [user]}]}},
            {"tag": "direct", "protocol": "freedom"},
        ],
    }


if __name__ == "__main__":
    cfg = build(open(sys.argv[1], encoding="utf-8").read())
    with open(sys.argv[2], "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2, ensure_ascii=False)
    out = cfg["outbounds"][0]
    print(f"VLESS: {out['settings']['vnext'][0]['address']}:{out['settings']['vnext'][0]['port']}, "
          f"{out['streamSettings']['network']}/{out['streamSettings']['security']}")
