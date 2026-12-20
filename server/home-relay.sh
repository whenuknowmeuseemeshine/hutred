#!/usr/bin/env bash
# Hutred: домашний сервер, этап 2 — посредник с HTTPS и выходом через VLESS.
#
#   curl -fsSL https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server/home-relay.sh -o home-relay.sh
#   sudo bash home-relay.sh
#
# Можно запускать повторно: обновит посредника, сменит адрес или VLESS-ключ.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

REPO="https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server"
# Свой Supabase (этап 3) — если уже стоит, иначе облачный.
SUPABASE_URL=$(cat /etc/hutred/supabase_url 2>/dev/null || echo "https://izkllkqilyspwxthssdc.supabase.co")
DIR=/opt/hutred
CONF=/etc/hutred

step() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mXX  %s\033[0m\n' "$*"; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Запусти через sudo: sudo bash home-relay.sh"

mkdir -p "$DIR" "$CONF"
chmod 700 "$CONF"

# ---------------------------------------------------------------- 1. Пакеты
step "1/5 Пакеты (Caddy для HTTPS, Python для посредника)"
apt-get update -q
apt-get install -y -q python3-aiohttp curl jq unzip
if ! command -v caddy >/dev/null; then
  apt-get install -y -q caddy || {
    warn "В Ubuntu нет caddy — ставлю из официального репозитория"
    apt-get install -y -q gpg debian-keyring debian-archive-keyring apt-transport-https
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
    apt-get update -q && apt-get install -y -q caddy
  }
fi

# ---------------------------------------------------------------- 2. Адрес
step "2/5 Адрес сервера"
OLD_DOMAIN=$(cat "$CONF/domain" 2>/dev/null || echo "hutred.netcraze.link")
read -r -p "Адрес (Enter — $OLD_DOMAIN): " DOMAIN </dev/tty || true
DOMAIN=$(printf '%s' "${DOMAIN:-$OLD_DOMAIN}" | tr -d '\r\n\t ' | sed -E 's#^https?://##; s#/.*$##')
[ -n "$DOMAIN" ] || die "Пустой адрес"
echo "$DOMAIN" > "$CONF/domain"
echo "Адрес: https://$DOMAIN"

# ---------------------------------------------------------------- 3. VLESS
step "3/5 Выход в интернет через VLESS"
PROXY_ENV=""
ASK="Вставь VLESS-ссылку (vless://...) и нажми Enter."
[ -s "$CONF/vless.url" ] && ASK="VLESS-ключ уже сохранён. Enter — оставить, или вставь новый."
echo "$ASK Пустой Enter без ключа — ходить напрямую."
echo "(Ссылка на экране не покажется — это нормально.)"
read -r -s -p "> " LINK </dev/tty || true
echo
LINK=$(printf '%s' "$LINK" | tr -d '\r\n\t ')
if [ -n "$LINK" ]; then
  case "$LINK" in vless://*) ;; *) die "Это не vless://-ссылка — ничего не поменял";; esac
  umask 077; printf '%s\n' "$LINK" > "$CONF/vless.url"; umask 022
  echo "Ключ получен: сервер ${LINK#*@}" | sed -E 's/\?.*$//'
elif [ -s "$CONF/vless.url" ]; then
  echo "Оставляю сохранённый ключ: сервер $(sed -E 's/^[^@]*@//; s/\?.*$//' "$CONF/vless.url")"
fi

if [ -s "$CONF/vless.url" ]; then
  if ! command -v xray >/dev/null; then
    echo "Ставлю Xray…"
    bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
  fi
  curl -fsSL "$REPO/tools/vless2xray.py" -o "$DIR/vless2xray.py"
  python3 "$DIR/vless2xray.py" "$CONF/vless.url" /usr/local/etc/xray/config.json
  chmod 644 /usr/local/etc/xray/config.json
  systemctl enable -q xray
  systemctl restart xray
  sleep 2
  CODE=$(curl -s -o /dev/null -w '%{http_code}' -m 15 -x http://127.0.0.1:10809 https://www.youtube.com/generate_204 || true)
  if [ "$CODE" = "204" ] || [ "$CODE" = "200" ]; then
    echo "YouTube через VLESS открывается ✓"
    PROXY_ENV="Environment=HTTPS_PROXY=http://127.0.0.1:10809
Environment=HTTP_PROXY=http://127.0.0.1:10809"
  else
    warn "Через VLESS YouTube не открылся (код ${CODE:-нет ответа}). Посредник пока пойдёт напрямую."
    warn "Проверь ключ (в другой программе он работает?) и запусти скрипт ещё раз."
    journalctl -u xray -n 5 --no-pager || true
  fi
else
  systemctl disable --now -q xray 2>/dev/null || true
  echo "Без VLESS — посредник ходит в интернет напрямую."
fi

# ---------------------------------------------------------------- 4. Посредник
step "4/5 Посредник Hutred"
curl -fsSL "$REPO/relay.py" -o /tmp/relay.py
python3 -c "import ast;ast.parse(open('/tmp/relay.py').read())"
install -m 644 /tmp/relay.py "$DIR/relay.py"

# Ключ подписи ссылок для фоновых загрузок на телефоне.
[ -s "$CONF/relay-secret" ] || { umask 077; openssl rand -hex 32 > "$CONF/relay-secret"; umask 022; }
SECRET=$(cat "$CONF/relay-secret")
# Если поставлен yt-dlp (home-ytdlp.sh) — запускаем из его venv от пользователя hutred.
if [ -x $DIR/venv/bin/python ] && id hutred >/dev/null 2>&1; then
  PY=$DIR/venv/bin/python; RUNAS="User=hutred
Group=hutred"
else
  PY=/usr/bin/python3; RUNAS="DynamicUser=yes"
fi
cat > /etc/systemd/system/hutred-relay.service <<UNIT
[Unit]
Description=Hutred relay
After=network-online.target xray.service
Wants=network-online.target

[Service]
Environment=SUPABASE_URL=$SUPABASE_URL
$PROXY_ENV
Environment=NO_PROXY=127.0.0.1,localhost,::1
Environment=RELAY_SECRET=$SECRET
Environment=YT_CACHE=/srv/hutred/cache/yt
ExecStart=$PY $DIR/relay.py
Restart=always
RestartSec=3
$RUNAS

[Install]
WantedBy=multi-user.target
UNIT

# Раз в сутки — свежая версия посредника из репозитория.
cat > /etc/cron.daily/hutred-relay-update <<CRON
#!/bin/sh
curl -fsSL $REPO/relay.py -o /tmp/relay.py && \\
  python3 -c "import ast;ast.parse(open('/tmp/relay.py').read())" && \\
  ! cmp -s /tmp/relay.py $DIR/relay.py && cp /tmp/relay.py $DIR/relay.py && systemctl restart hutred-relay
exit 0
CRON
chmod +x /etc/cron.daily/hutred-relay-update

systemctl daemon-reload
systemctl enable -q hutred-relay
systemctl restart hutred-relay
sleep 2
curl -fs -m 5 http://127.0.0.1:8080/health >/dev/null && echo "Посредник работает ✓" \
  || { journalctl -u hutred-relay -n 15 --no-pager; die "Посредник не запустился"; }

# ---------------------------------------------------------------- 5. HTTPS
step "5/5 HTTPS (сертификат Let's Encrypt)"
curl -fsSL "$REPO/tools/write-caddy.sh" -o "$DIR/write-caddy.sh"
bash "$DIR/write-caddy.sh" || die "Ошибка в Caddyfile"
systemctl enable -q caddy

echo "Получаю сертификат (до 2 минут)…"
OK=""
for _ in $(seq 1 24); do
  if curl -fs -m 5 --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/health" >/dev/null 2>&1; then OK=1; break; fi
  sleep 5
done

echo
if [ -n "$OK" ]; then
  step "Готово!"
  echo "  Адрес посредника:  https://$DOMAIN"
  echo "  Проверка:          https://$DOMAIN/health  (открой с телефона на мобильном интернете)"
  [ -n "$PROXY_ENV" ] && echo "  Выход в интернет:  через VLESS" || echo "  Выход в интернет:  напрямую"
else
  warn "Сертификат пока не получен. Чаще всего причина — на роутере не проброшены порты 80 и 443"
  warn "на этот сервер. Последние строки Caddy:"
  journalctl -u caddy -n 8 --no-pager | cut -c1-220
fi
