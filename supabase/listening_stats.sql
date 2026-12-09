-- Hutred: учёт прослушиваний для «Итогов года».
-- Выполни целиком в Supabase → SQL Editor → New query → Run.
-- Каждое устройство хранит свой счёт за год одной строкой; на экране
-- итогов строки всех устройств пользователя складываются.

create table if not exists public.listening_stats (
  user_id    uuid        not null references auth.users (id) on delete cascade,
  device_id  text        not null check (char_length(device_id) <= 64),
  year       int         not null check (year between 2020 and 2100),
  data       jsonb       not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, device_id, year),
  -- Счёт за год — максимум несколько сотен КБ; больше — явно мусор.
  constraint listening_stats_data_size check (pg_column_size(data) <= 4 * 1024 * 1024)
);

-- Каждый видит и меняет только свой счёт.
alter table public.listening_stats enable row level security;

drop policy if exists "own stats: read" on public.listening_stats;
create policy "own stats: read" on public.listening_stats
  for select using (auth.uid() = user_id);

drop policy if exists "own stats: insert" on public.listening_stats;
create policy "own stats: insert" on public.listening_stats
  for insert with check (auth.uid() = user_id);

drop policy if exists "own stats: update" on public.listening_stats;
create policy "own stats: update" on public.listening_stats
  for update using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "own stats: delete" on public.listening_stats;
create policy "own stats: delete" on public.listening_stats
  for delete using (auth.uid() = user_id);
