#!/usr/bin/env bash
# Hutred: админ — только один человек.
#
#   curl -fsSL https://raw.githubusercontent.com/whenuknowmeuseemeshine/hutred/main/server/home-admin.sh -o home-admin.sh
#   sudo bash home-admin.sh ИМЯ_В_HUTRED
#
# 1) запрещает менять роль из приложения (это правило могло потеряться
#    при переезде базы); 2) оставляет админом одного, остальным — user.
# Можно запускать сколько угодно раз.
set -euo pipefail
SB=/opt/hutred/supabase
die() { printf '\033[1;31mXX  %s\033[0m\n' "$*"; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Запусти через sudo"
NAME="${1:-}"; NAME="${NAME#@}"
[ -n "$NAME" ] || die "Напиши имя: sudo bash home-admin.sh ИМЯ"
[ -f "$SB/.env" ] || die "Не нашёл $SB/.env"
PW=$(grep '^POSTGRES_PASSWORD=' "$SB/.env" | cut -d= -f2-)
export PGPASSWORD="$PW"
docker exec -i -e PGPASSWORD supabase-db \
  psql -h localhost -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -v name="$NAME" -q <<'SQL' || die "Ничего не поменял, см. ошибку выше"
begin;
revoke update on public.profiles from authenticated, anon;
grant update (username, avatar_url, updated_at, library_public) on public.profiles to authenticated;
-- Нет такого имени (или их два) — деление на ноль, и всё откатывается: без админа не останемся.
select 1 / (count(*) = 1)::int as found from public.profiles where lower(username) = lower(:'name') \gset
update public.profiles set role = case when lower(username) = lower(:'name') then 'admin' else 'user' end
  where role is distinct from case when lower(username) = lower(:'name') then 'admin' else 'user' end;
commit;
\echo
\echo 'Кто есть кто:'
select username as "имя", role as "роль" from public.profiles order by role, username;
select case when has_column_privilege('authenticated', 'public.profiles', 'role', 'update')
  then 'ПЛОХО: роль можно поменять из приложения' else 'Хорошо: роль из приложения не поменять' end as "защита";
SQL
