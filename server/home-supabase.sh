#!/usr/bin/env bash
# Hutred: свой Supabase на домашнем сервере (этап 3).
#
#   curl -fsSL https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server/home-supabase.sh -o home-supabase.sh
#   sudo bash home-supabase.sh
#
# Ставит официальный self-hosted Supabase в /opt/hutred/supabase (база — на SSD,
# файлы Storage — на HDD в /srv/hutred/storage), функции hutred и spotify,
# открывает его по тому же адресу, что и посредник, и включает ночные бэкапы.
# Повторный запуск безопасен: обновляет функции и настройки, данные не трогает.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

CONF=/etc/hutred
BASE=/opt/hutred
SB=$BASE/supabase
SRC=$BASE/src
STORAGE=/srv/hutred/storage
BACKUPS=/srv/hutred/backups

step() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mXX  %s\033[0m\n' "$*"; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Запусти через sudo: sudo bash home-supabase.sh"
[ -s "$CONF/domain" ] || die "Сначала этап 2: sudo bash home-relay.sh"
mountpoint -q /srv/hutred || die "HDD не подключён в /srv/hutred — сначала home-setup.sh"
DOMAIN=$(cat "$CONF/domain")
mkdir -p "$BASE" "$STORAGE" "$BACKUPS"

setenv() {  # setenv KEY VALUE — заменить строку KEY= в .env
  local k=$1 v=$2
  if grep -q "^$k=" "$SB/.env"; then
    python3 - "$SB/.env" "$k" "$v" <<'PY'
import sys
p, k, v = sys.argv[1:]
lines = open(p).read().split("\n")
lines = [f"{k}={v}" if l.startswith(k + "=") else l for l in lines]
open(p, "w").write("\n".join(lines))
PY
  else
    printf '%s=%s\n' "$k" "$v" >> "$SB/.env"
  fi
}
getenv() { grep "^$1=" "$SB/.env" | head -n1 | cut -d= -f2-; }

# ---------------------------------------------------------------- 1. Docker
step "1/6 Docker"
if ! docker compose version >/dev/null 2>&1; then
  apt-get update -q
  apt-get install -y -q docker-compose-v2 || apt-get install -y -q docker-compose-plugin \
    || die "Не получилось поставить docker compose"
fi
apt-get install -y -q git openssl jq >/dev/null
# Образы Supabase лежат на Docker Hub и ghcr.io — из России они открываются
# через раз, поэтому Docker качает их через VLESS (если он настроен).
if systemctl is-active -q xray; then
  mkdir -p /etc/systemd/system/docker.service.d
  cat > /etc/systemd/system/docker.service.d/hutred-proxy.conf <<'EOF'
[Service]
Environment=HTTP_PROXY=http://127.0.0.1:10809
Environment=HTTPS_PROXY=http://127.0.0.1:10809
Environment=NO_PROXY=localhost,127.0.0.1,::1
EOF
  systemctl daemon-reload
  systemctl restart docker
  echo "Docker качает образы через VLESS ✓"
else
  warn "VLESS не настроен — образы качаются напрямую (может быть медленно)"
fi

# ---------------------------------------------------------------- 2. Supabase
step "2/6 Supabase (официальная сборка для своего сервера)"
if [ -f "$SB/.env" ]; then
  echo "Уже установлен в $SB — обновляю настройки"
else
  curl -fsSL https://raw.githubusercontent.com/supabase/supabase/master/docker/setup.sh -o /tmp/sb-setup.sh
  ( cd "$BASE" && sh /tmp/sb-setup.sh -y --skip-deps --project-dir supabase ) \
    > /tmp/sb-setup.log 2>&1 || { tail -20 /tmp/sb-setup.log; die "Установка Supabase не удалась"; }
  rm -f /tmp/sb-setup.log   # там сгенерированные пароли — они уже в .env
  chmod 600 "$SB/.env"
fi
[ -f "$SB/docker-compose.yml" ] || die "Не найден $SB/docker-compose.yml"

# Файлы Storage — на большой диск.
if [ ! -L "$SB/volumes/storage" ]; then
  if [ -d "$SB/volumes/storage" ] && [ -n "$(ls -A "$SB/volumes/storage" 2>/dev/null)" ]; then
    cp -a "$SB/volumes/storage/." "$STORAGE/"
  fi
  rm -rf "$SB/volumes/storage"
  ln -s "$STORAGE" "$SB/volumes/storage"
fi

setenv SUPABASE_PUBLIC_URL "https://$DOMAIN"
setenv API_EXTERNAL_URL "https://$DOMAIN/auth/v1"
setenv SITE_URL "https://$DOMAIN"
setenv ADDITIONAL_REDIRECT_URLS "hutred://**,http://127.0.0.1:43821/**"
# Почты пока нет — новые аккаунты подтверждаются сразу.
setenv ENABLE_EMAIL_AUTOCONFIRM true
# Шлюз API — только для Caddy на этом же сервере, не для всей сети.
setenv API_GW_HTTP_PORT "127.0.0.1:8000"
setenv KONG_HTTP_PORT "127.0.0.1:8000"
setenv STUDIO_DEFAULT_ORGANIZATION "Hutred"
setenv STUDIO_DEFAULT_PROJECT "Hutred"

# ---------------------------------------------------------------- 3. Функции
step "3/6 Функции hutred и spotify"
if [ -d "$SRC/.git" ]; then
  git -C "$SRC" pull -q --ff-only
else
  rm -rf "$SRC"
  git clone -q --depth 1 --filter=blob:none --sparse https://github.com/whenuknowmeuseemeshine/hutred "$SRC"
  git -C "$SRC" sparse-checkout set supabase server
fi
for f in "$SRC"/supabase/functions/*/; do
  name=$(basename "$f")
  rm -rf "$SB/volumes/functions/$name"
  cp -r "$f" "$SB/volumes/functions/$name"
  echo "  функция $name"
done

# ---------------------------------------------------------------- 4. Запуск
step "4/6 Запуск (первый раз качает ~3 ГБ образов, 5–15 минут)"
cd "$SB"
docker compose pull -q || warn "Часть образов не скачалась — пробую запустить с тем, что есть"
docker compose up -d --wait --remove-orphans || {
  docker compose ps
  die "Не все службы запустились. Пришли вывод выше."
}
docker compose restart functions >/dev/null 2>&1 || true
docker compose ps --format 'table {{.Service}}\t{{.Status}}'

# ---------------------------------------------------------------- 5. Адрес
step "5/6 HTTPS: https://$DOMAIN (Supabase + посредник)"
echo "http://127.0.0.1:8000" > "$CONF/supabase_url"
cat > /etc/caddy/Caddyfile <<CADDY
$DOMAIN {
	handle /r {
		reverse_proxy 127.0.0.1:8080 {
			flush_interval -1
		}
	}
	handle /health {
		reverse_proxy 127.0.0.1:8080
	}
	handle {
		reverse_proxy 127.0.0.1:8000
	}
}
CADDY
caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 || die "Ошибка в Caddyfile"
systemctl reload caddy || systemctl restart caddy
# Посредник проверяет вход пользователей уже в своём Supabase.
if [ -f /etc/systemd/system/hutred-relay.service ]; then
  sed -i "s#^Environment=SUPABASE_URL=.*#Environment=SUPABASE_URL=http://127.0.0.1:8000#" /etc/systemd/system/hutred-relay.service
  systemctl daemon-reload
  systemctl restart hutred-relay
fi

ANON=$(getenv ANON_KEY)
sleep 3
CODE=$(curl -s -o /dev/null -w '%{http_code}' -m 10 --resolve "$DOMAIN:443:127.0.0.1" \
  -H "apikey: $ANON" "https://$DOMAIN/auth/v1/health" || true)
[ "$CODE" = "200" ] && echo "Supabase отвечает по https://$DOMAIN ✓" \
  || warn "Supabase по адресу пока не отвечает (код ${CODE:-нет}). Подожди минуту и проверь снова."

# ---------------------------------------------------------------- 6. Бэкапы
step "6/6 Ночные бэкапы базы в $BACKUPS (хранятся 14 дней)"
cat > /etc/cron.d/hutred-backup <<CRON
30 4 * * * root docker exec supabase-db pg_dumpall -U supabase_admin --clean --if-exists | gzip > $BACKUPS/db-\$(date +\%F).sql.gz && find $BACKUPS -name 'db-*.sql.gz' -mtime +14 -delete
CRON
chmod 644 /etc/cron.d/hutred-backup

cat > "$CONF/supabase-keys.txt" <<KEYS
Адрес (SUPABASE_URL):           https://$DOMAIN
Публичный ключ (SUPABASE_KEY):  $ANON
Секретный ключ (SUPABASE_SERVICE_KEY, НИКОМУ НЕ ПОКАЗЫВАТЬ):
$(getenv SERVICE_ROLE_KEY)
Панель Supabase:                https://$DOMAIN
  логин:  $(getenv DASHBOARD_USERNAME)
  пароль: $(getenv DASHBOARD_PASSWORD)
KEYS
chmod 600 "$CONF/supabase-keys.txt"

step "Готово!"
echo "  Адрес:            https://$DOMAIN"
echo "  Публичный ключ:   $ANON"
echo
echo "  Все ключи и пароль от панели:  sudo cat $CONF/supabase-keys.txt"
echo "  Дальше — перенос базы:          sudo bash supabase-migrate.sh"
