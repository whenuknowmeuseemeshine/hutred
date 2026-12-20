#!/usr/bin/env bash
# Hutred: доводка после переезда на свой Supabase. Можно запускать повторно.
#   curl -fsSL https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server/home-fixups.sh -o home-fixups.sh
#   sudo bash home-fixups.sh
#
# 1) Функции Supabase (spotify, hutred) ходят в интернет через VLESS —
#    Spotify из России напрямую не открывается.
# 2) В базе ссылки на старый облачный Supabase меняются на свой адрес.
set -euo pipefail
CONF=/etc/hutred
SB=/opt/hutred/supabase
REPO="https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server"
OLD_URL="https://izkllkqilyspwxthssdc.supabase.co"

step() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mXX  %s\033[0m\n' "$*"; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Запусти через sudo"
[ -f "$SB/.env" ] || die "Свой Supabase не установлен"
DOMAIN=$(cat "$CONF/domain")
NEW_URL="https://$DOMAIN"

step "1/3 Функции Supabase — через VLESS"
if [ -s "$CONF/vless.url" ] && command -v xray >/dev/null; then
  curl -fsSL "$REPO/tools/vless2xray.py" -o /opt/hutred/vless2xray.py
  python3 /opt/hutred/vless2xray.py "$CONF/vless.url" /usr/local/etc/xray/config.json
  systemctl restart xray
  ufw allow from 172.16.0.0/12 to any port 10810 proto tcp comment 'xray for docker' >/dev/null
  curl -fsSL "$REPO/tools/compose-override.sh" -o /opt/hutred/compose-override.sh
  bash /opt/hutred/compose-override.sh
  (cd "$SB" && docker compose up -d functions >/dev/null)
  sleep 4
  ANON=$(grep '^ANON_KEY=' "$SB/.env" | cut -d= -f2-)
  CODE=$(curl -s -o /dev/null -w '%{http_code}' -m 20 --resolve "$DOMAIN:443:127.0.0.1" -H "apikey: $ANON" -H "Authorization: Bearer $ANON" \
    "$NEW_URL/functions/v1/spotify?u=https%3A%2F%2Fopen.spotify.com%2F" || true)
  case "$CODE" in 2*|3*) echo "Spotify через функцию открывается ✓ (код $CODE)";;
    *) warn "Функция spotify ответила кодом ${CODE:-нет}. Пришли этот вывод.";; esac
else
  warn "VLESS не настроен — пропускаю (sudo bash home-relay.sh)"
fi

step "2/3 Ссылки в базе: $OLD_URL → $NEW_URL"
PW=$(grep '^POSTGRES_PASSWORD=' "$SB/.env" | cut -d= -f2-)
docker exec -i -e PGPASSWORD="$PW" supabase-db psql -h localhost -U supabase_admin -d postgres -q -v ON_ERROR_STOP=1 <<SQL
set session_replication_role = replica;
do \$\$
declare r record; n bigint; total bigint := 0;
begin
  for r in select table_name t, column_name c, data_type d from information_schema.columns
           where table_schema = 'public' and data_type in ('text', 'character varying', 'jsonb', 'json')
  loop
    if r.d in ('jsonb', 'json') then
      execute format('update public.%I set %I = replace(%I::text, %L, %L)::%s where %I::text like %L',
        r.t, r.c, r.c, '$OLD_URL', '$NEW_URL', r.d, r.c, '%$OLD_URL%');
    else
      execute format('update public.%I set %I = replace(%I, %L, %L) where %I like %L',
        r.t, r.c, r.c, '$OLD_URL', '$NEW_URL', r.c, '%$OLD_URL%');
    end if;
    get diagnostics n = row_count;
    if n > 0 then raise notice '  %.%: % строк', r.t, r.c, n; end if;
    total := total + n;
  end loop;
  raise notice 'Всего исправлено: %', total;
end \$\$;
SQL

step "3/3 Файлы до 200 МБ в хранилище"
curl -fsSL "$REPO/tools/compose-override.sh" -o /opt/hutred/compose-override.sh
bash /opt/hutred/compose-override.sh
(cd "$SB" && docker compose up -d storage >/dev/null)
docker exec -i -e PGPASSWORD="$PW" supabase-db psql -h localhost -U supabase_admin -d postgres -q \
  -c "update storage.buckets set file_size_limit = 209715200 where id = 'tracks';"
echo "Лимит загрузки: 200 МБ ✓"

# Ключ подписи ссылок для фоновых загрузок на телефоне.
UNIT=/etc/systemd/system/hutred-relay.service
[ -s "$CONF/relay-secret" ] || { umask 077; openssl rand -hex 32 > "$CONF/relay-secret"; umask 022; }
sed -i '/^Environment=RELAY_SECRET=/d' "$UNIT"
sed -i "/^ExecStart=/i Environment=RELAY_SECRET=$(cat "$CONF/relay-secret")" "$UNIT"
chmod 600 "$UNIT"
systemctl daemon-reload

# Посредник и Caddy — свежие (YouTube и SoundCloud через сервер).
curl -fsSL "$REPO/relay.py" -o /tmp/relay.py && python3 -c "import ast;ast.parse(open('/tmp/relay.py').read())" \
  && install -m 644 /tmp/relay.py /opt/hutred/relay.py && systemctl restart hutred-relay
curl -fsSL "$REPO/tools/write-caddy.sh" -o /opt/hutred/write-caddy.sh && bash /opt/hutred/write-caddy.sh
echo "Посредник обновлён ✓"

step "Готово!"
echo "Файлы из старого облака (аватарки, обложки) не переносились — их нужно загрузить заново."
