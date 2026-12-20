#!/usr/bin/env bash
# Hutred: перенос базы из облачного Supabase в свой (на этом сервере).
#
#   1) sudo nano /etc/hutred/old-db.url   ← строка подключения старого проекта
#   2) curl -fsSL https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server/supabase-migrate.sh -o supabase-migrate.sh
#      sudo bash supabase-migrate.sh
#
# Переносит: таблицы, функции и правила доступа (public), аккаунты с паролями
# (auth.users, auth.identities), бакеты и правила Storage (без файлов),
# список таблиц для Realtime. Сессии не переносятся — все войдут заново.
set -uo pipefail

CONF=/etc/hutred
SB=/opt/hutred/supabase
WORK=/srv/hutred/backups/migrate-$(date +%F-%H%M)

step() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mXX  %s\033[0m\n' "$*"; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Запусти через sudo"
[ -f "$SB/.env" ] || die "Сначала поставь свой Supabase: sudo bash home-supabase.sh"
docker ps --format '{{.Names}}' | grep -qx supabase-db || die "Свой Supabase не запущен (cd $SB && docker compose up -d)"
[ -s "$CONF/old-db.url" ] || die "Нет строки подключения: sudo nano $CONF/old-db.url"

OLD=$(tr -d '\r\n\t ' < "$CONF/old-db.url")
case "$OLD" in postgres://*|postgresql://*) ;; *) die "В $CONF/old-db.url должна быть строка postgresql://..." ;; esac
case "$OLD" in *YOUR-PASSWORD*|*'['*']'*) die "В строке остался [YOUR-PASSWORD] — впиши вместо него пароль базы (без скобок)" ;; esac
PW=$(grep '^POSTGRES_PASSWORD=' "$SB/.env" | cut -d= -f2-)
mkdir -p "$WORK"; chmod 700 "$WORK"

old()   { docker exec -e PGCONNECT_TIMEOUT=20 supabase-db "$@"; }
new()   { docker exec -i -e PGPASSWORD="$PW" supabase-db psql -h localhost -U supabase_admin -d postgres -v ON_ERROR_STOP=0 -q "$@"; }
newq()  { docker exec -i -e PGPASSWORD="$PW" supabase-db psql -h localhost -U supabase_admin -d postgres -tA -c "$1"; }
oldq()  { old psql "$OLD" -tA -c "$1"; }

# ---------------------------------------------------------------- 1. Связь
step "1/5 Подключаюсь к старой базе"
if ! V=$(oldq "select current_setting('server_version')" 2>"$WORK/err.txt"); then
  sed 's/postgres[^ ]*@/***@/g' "$WORK/err.txt" | tail -5
  die "Старая база не открывается. Если выше 'password authentication failed' — неверный пароль;
    если 'restricted'/'402'/'Tenant' — Supabase держит проект заблокированным, тогда ждём снятия."
fi
echo "Старая база открылась (PostgreSQL $V) ✓"
USERS_OLD=$(oldq "select count(*) from auth.users")
echo "Аккаунтов в старой базе: $USERS_OLD"

TABLES_NEW=$(newq "select count(*) from pg_tables where schemaname='public'")
if [ "$TABLES_NEW" != "0" ]; then
  warn "В своей базе уже есть таблицы ($TABLES_NEW). Перенос перезапишет их и аккаунты."
  read -r -p "Перезаписать? Впиши yes: " A </dev/tty; A=$(printf '%s' "$A" | tr -d '\r\n\t ')
  [ "$A" = "yes" ] || die "Отменено — ничего не тронуто"
  new <<'SQL'
drop schema public cascade;
create schema public;
alter schema public owner to pg_database_owner;
grant usage on schema public to postgres, anon, authenticated, service_role;
grant all on schema public to postgres, service_role;
truncate auth.users cascade;
delete from storage.buckets;
SQL
fi

# ---------------------------------------------------------------- 2. Выгрузка
step "2/5 Выгружаю (копия остаётся в $WORK)"
old pg_dump "$OLD" --schema-only --schema=public --no-owner > "$WORK/1-schema.sql" || die "Не выгрузилась схема"
old pg_dump "$OLD" --data-only --schema=public > "$WORK/3-public-data.sql" || die "Не выгрузились данные"
old pg_dump "$OLD" --data-only --table=auth.users --table=auth.identities > "$WORK/2-auth-data.sql" || die "Не выгрузились аккаунты"
oldq "select format('create extension if not exists %I with schema extensions;', extname)
      from pg_extension where extname not in ('plpgsql')" > "$WORK/0-extensions.sql"
oldq "select format('insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values (%L, %L, %L, %s, %s) on conflict (id) do nothing;',
        id, name, public, coalesce(file_size_limit::text, 'null'),
        coalesce(quote_literal(allowed_mime_types::text) || '::text[]', 'null'))
      from storage.buckets" > "$WORK/4-buckets.sql"
oldq "select format('drop policy if exists %I on storage.objects; create policy %I on storage.objects as %s for %s to %s%s%s;',
        policyname, policyname, permissive, cmd, array_to_string(roles, ', '),
        coalesce(' using (' || qual || ')', ''), coalesce(' with check (' || with_check || ')', ''))
      from pg_policies where schemaname = 'storage' and tablename = 'objects'" > "$WORK/5-storage-policies.sql"
oldq "select format('alter publication supabase_realtime add table %I.%I;', schemaname, tablename)
      from pg_publication_tables where pubname = 'supabase_realtime'" > "$WORK/6-realtime.sql"
ls -la "$WORK" | awk 'NR>1 {print "  " $5 "\t" $9}'

# ---------------------------------------------------------------- 3. Загрузка
step "3/5 Загружаю в свою базу"
LOG="$WORK/restore.log"
{
  new < "$WORK/0-extensions.sql"
  new < "$WORK/1-schema.sql"
  { echo "set session_replication_role = replica;"; cat "$WORK/2-auth-data.sql"; } | new
  { echo "set session_replication_role = replica;"; cat "$WORK/3-public-data.sql"; } | new
  new < "$WORK/4-buckets.sql"
  new < "$WORK/5-storage-policies.sql"
  new < "$WORK/6-realtime.sql"
  new -c "notify pgrst, 'reload schema';"
} > "$LOG" 2>&1
ERRS=$(grep -c "ERROR" "$LOG" || true)

# ---------------------------------------------------------------- 4. Проверка
step "4/5 Проверка"
USERS_NEW=$(newq "select count(*) from auth.users")
echo "Аккаунтов: было $USERS_OLD, стало $USERS_NEW"
echo "Таблицы (строк было → стало):"
for t in $(newq "select tablename from pg_tables where schemaname='public' order by 1"); do
  a=$(oldq "select count(*) from public.\"$t\"" 2>/dev/null || echo "?")
  b=$(newq "select count(*) from public.\"$t\"")
  mark="✓"; [ "$a" = "$b" ] || mark="≠"
  printf '  %-28s %8s → %-8s %s\n' "$t" "$a" "$b" "$mark"
done

# ---------------------------------------------------------------- 5. Итог
step "5/5 Итог"
if [ "$ERRS" != "0" ]; then
  warn "Ошибок при загрузке: $ERRS (часть обычно безвредна — «уже существует»). Первые:"
  grep "ERROR" "$LOG" | sort | uniq -c | sort -rn | head -12 | cut -c1-200
fi
[ "$USERS_OLD" = "$USERS_NEW" ] && echo "Аккаунты перенесены ✓" || warn "Аккаунты перенесены не все — пришли этот вывод"
echo
echo "Строку подключения к старой базе можно удалить: sudo rm $CONF/old-db.url"
