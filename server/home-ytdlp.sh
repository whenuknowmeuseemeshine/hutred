#!/usr/bin/env bash
# Hutred: YouTube на сервере — yt-dlp + PO-токены (bgutil) + выход через VLESS.
#
#   curl -fsSL https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server/home-ytdlp.sh -o home-ytdlp.sh
#   sudo bash home-ytdlp.sh
#
# Посредник получает адрес /yt?id=<видео>: сервер сам скачивает звук,
# кладёт в кэш на HDD (/srv/hutred/cache/yt, до 50 ГБ) и отдаёт с перемоткой.
# Cookies запасного Google-аккаунта (необязательно): /etc/hutred/yt-cookies.txt
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
CONF=/etc/hutred
DIR=/opt/hutred
VENV=$DIR/venv
CACHE=/srv/hutred/cache/yt
REPO="https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server"
POT_IMAGE=brainicism/bgutil-ytdlp-pot-provider
TEST_ID=jNQXAC9IVRw   # «Me at the zoo», 19 секунд

step() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mXX  %s\033[0m\n' "$*"; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Запусти через sudo"
[ -f /etc/systemd/system/hutred-relay.service ] || die "Сначала посредник: sudo bash home-relay.sh"
systemctl is-active -q xray || warn "VLESS не запущен — YouTube пойдёт с домашнего IP (медленно из-за замедления)"
PROXY=""; systemctl is-active -q xray && PROXY=http://127.0.0.1:10809

# ---------------------------------------------------------------- 1. Python и Deno
step "1/5 Python-окружение, yt-dlp и Deno (нужен yt-dlp для YouTube)"
apt-get install -y -q python3-venv python3-pip unzip ffmpeg >/dev/null
id hutred >/dev/null 2>&1 || useradd --system --home "$DIR" --shell /usr/sbin/nologin hutred
[ -x "$VENV/bin/python" ] || python3 -m venv "$VENV"
PIPX=()
[ -n "$PROXY" ] && PIPX=(--proxy "$PROXY")
"$VENV/bin/pip" install -q "${PIPX[@]}" -U pip
"$VENV/bin/pip" install -q "${PIPX[@]}" -U aiohttp "yt-dlp[default]" bgutil-ytdlp-pot-provider
echo "yt-dlp $("$VENV/bin/python" -m yt_dlp --version)"
if ! command -v deno >/dev/null; then
  curl -fsSL ${PROXY:+-x $PROXY} -o /tmp/deno.zip \
    https://github.com/denoland/deno/releases/latest/download/deno-x86_64-unknown-linux-gnu.zip
  unzip -o -q /tmp/deno.zip -d /usr/local/bin && chmod +x /usr/local/bin/deno
fi
echo "$(deno --version | head -1)"
mkdir -p "$CACHE"
chown -R hutred:hutred "$CACHE"
chmod 600 "$CONF"/*.url "$CONF"/*.txt 2>/dev/null || true
[ -f "$CONF/yt-cookies.txt" ] && { chown hutred:hutred "$CONF/yt-cookies.txt"; chmod 600 "$CONF/yt-cookies.txt"; echo "Найдены cookies запасного аккаунта ✓"; }
chmod 711 "$CONF"

# ---------------------------------------------------------------- 2. PO-токены
step "2/5 Генератор PO-токенов (bgutil, Docker)"
docker pull -q "$POT_IMAGE" >/dev/null
docker rm -f bgutil-pot >/dev/null 2>&1 || true
# Сеть хоста: генератор слушает 127.0.0.1:4416 (снаружи закрыто ufw) и сам
# ходит к Google через тот же VLESS-прокси, что передаёт ему yt-dlp.
docker run -d --name bgutil-pot --restart unless-stopped --network host "$POT_IMAGE" >/dev/null
for _ in $(seq 1 20); do curl -fs -m 2 http://127.0.0.1:4416/ping >/dev/null 2>&1 && break; sleep 1; done
curl -fs -m 2 http://127.0.0.1:4416/ping >/dev/null && echo "Генератор отвечает ✓" || warn "Генератор не отвечает (docker logs bgutil-pot)"

# ---------------------------------------------------------------- 3. Проверка yt-dlp
step "3/5 Пробное скачивание с YouTube"
rm -rf /tmp/yt-test && mkdir -p /tmp/yt-test && chown hutred:hutred /tmp/yt-test
COOK=""; [ -f "$CONF/yt-cookies.txt" ] && COOK="--cookies $CONF/yt-cookies.txt"
if sudo -u hutred env PATH=/usr/local/bin:/usr/bin:/bin "$VENV/bin/python" -m yt_dlp -q --no-warnings \
     ${PROXY:+--proxy $PROXY} $COOK --no-cache-dir \
     --extractor-args "youtubepot-bgutilhttp:base_url=http://127.0.0.1:4416" \
     -f "bestaudio[ext=m4a]/bestaudio" -o "/tmp/yt-test/%(id)s.%(ext)s" \
     "https://www.youtube.com/watch?v=$TEST_ID" 2>/tmp/yt-test.err; then
  echo "YouTube скачивается ✓ ($(du -h /tmp/yt-test/* | cut -f1))"
  YT_OK=1
else
  warn "Не скачалось:"; tail -4 /tmp/yt-test.err | cut -c1-250
  grep -qi "sign in\|bot" /tmp/yt-test.err && warn "YouTube просит вход — понадобятся cookies запасного аккаунта."
  YT_OK=""
fi
rm -rf /tmp/yt-test

# ---------------------------------------------------------------- 4. Посредник
step "4/5 Посредник с /yt"
curl -fsSL "$REPO/relay.py" -o /tmp/relay.py
"$VENV/bin/python" -c "import ast;ast.parse(open('/tmp/relay.py').read())"
install -m 644 /tmp/relay.py "$DIR/relay.py"
# Юнит пересобирает home-relay.sh — он сам увидит venv и пользователя hutred.
UNIT=/etc/systemd/system/hutred-relay.service
sed -i -e "s#^ExecStart=.*#ExecStart=$VENV/bin/python $DIR/relay.py#" \
       -e "s#^DynamicUser=yes#User=hutred\nGroup=hutred#" "$UNIT"
grep -q '^Environment=NO_PROXY=' "$UNIT" || sed -i "/^ExecStart=/i Environment=NO_PROXY=127.0.0.1,localhost,::1" "$UNIT"
grep -q '^Environment=YT_CACHE=' "$UNIT" || sed -i "/^ExecStart=/i Environment=YT_CACHE=$CACHE" "$UNIT"
grep -q '^Environment=PATH=' "$UNIT" || sed -i "/^ExecStart=/i Environment=PATH=/usr/local/bin:/usr/bin:/bin" "$UNIT"
systemctl daemon-reload
systemctl restart hutred-relay
sleep 2
curl -fs -m 5 http://127.0.0.1:8080/health >/dev/null && echo "Посредник работает ✓" \
  || { journalctl -u hutred-relay -n 15 --no-pager; die "Посредник не запустился"; }
CODE=$(curl -s -o /dev/null -w '%{http_code}' -m 5 "http://127.0.0.1:8080/yt?id=$TEST_ID")
[ "$CODE" = "401" ] && echo "/yt на месте и пускает только вошедших ✓" || warn "/yt ответил $CODE"
curl -fsSL "$REPO/tools/write-caddy.sh" -o "$DIR/write-caddy.sh" && bash "$DIR/write-caddy.sh"

# ---------------------------------------------------------------- 5. Обновления
step "5/5 Еженедельное обновление yt-dlp и генератора (YouTube часто всё ломает)"
cat > /etc/cron.weekly/hutred-ytdlp <<CRON
#!/bin/sh
$VENV/bin/pip install -q ${PROXY:+--proxy $PROXY} -U "yt-dlp[default]" bgutil-ytdlp-pot-provider
docker pull -q $POT_IMAGE >/dev/null && docker rm -f bgutil-pot >/dev/null 2>&1; \\
  docker run -d --name bgutil-pot --restart unless-stopped --network host $POT_IMAGE >/dev/null
systemctl restart hutred-relay
CRON
chmod +x /etc/cron.weekly/hutred-ytdlp

step "Готово!"
[ -n "$YT_OK" ] && echo "  YouTube на сервере работает." || echo "  YouTube на сервере пока не скачивает — пришли вывод шага 3."
echo "  Кэш: $CACHE (до 50 ГБ)"
