-- 0061 · The assistant reads like an analyst
--
-- 1. assistant_sql(): the assistant asks its questions in SQL. The query runs AS THE SIGNED-IN USER, so the same
--    access rules apply as on the screens, and inside a read-only transaction, so nothing it runs can change
--    anything, whatever the query calls. One SELECT at a time, a row cap, no system schemas, no secrets.
-- 2. assistant_threads: a person's conversations, kept so they can be reopened on any device.
-- 3. assistant_log: one line per question (how long, how many steps, the model), for the owner to see use and cost.
-- 4. A national team call-up written by a person or the workbook also counts the Tony matches missed in its days.
-- Safe to run twice.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if;
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

-- ───────── 1 · read-only SQL as the user ─────────
create or replace function public.assistant_sql(p_query text, p_limit int default 200) returns jsonb
language plpgsql stable security invoker set search_path = public as $$
declare q text := trim(coalesce(p_query, '')); v_rows jsonb; v_n int; v_cap int := greatest(1, least(coalesce(p_limit, 200), 5000)); v_low text;
begin
  if not public.can('assistant', 1) then raise exception 'The assistant is not open for your account'; end if;
  q := trim(regexp_replace(q, ';\s*$', ''));
  v_low := lower(q);
  if q = '' then raise exception 'Empty query'; end if;
  if v_low !~ '^(select|with)\M' then raise exception 'Only SELECT queries are allowed'; end if;
  if position(';' in q) > 0 then raise exception 'One statement at a time'; end if;
  if q ~ '(--|/\*)' then raise exception 'Comments are not allowed in the query'; end if;
  -- nothing outside the programme's own data
  if v_low ~ '\m(auth|vault|net|cron|pgsodium|storage|realtime|extensions|graphql|supabase_functions|supabase_migrations|pg_catalog|information_schema)\s*\.' then
    raise exception 'That schema is not part of the programme''s data'; end if;
  if v_low ~ '\m(sync_state|push_subscriptions|notification_outbox|client_mutations|invites?|invite_tokens|tmp_\w+|assistant_log|assistant_threads|audit_log)\M' then
    raise exception 'That table is not open to the assistant'; end if;
  if v_low ~ '\m(invite_token|cron_token|token|p256dh|endpoint)\M' then raise exception 'Access links and keys are not open to the assistant'; end if;
  if v_low ~ '\m(pg_\w+|set_config|current_setting|dblink\w*|lo_\w+|nextval|setval)\s*\(' then
    raise exception 'That function is not open to the assistant'; end if;
  if v_low ~ '\m(insert\s+into|update\s+\w+\s+set|delete\s+from|truncate|drop\s+(table|function|schema|view)|alter\s+(table|function|role)|create\s+(table|function|view|role)|grant\s|revoke\s)' then
    raise exception 'Only reading is allowed'; end if;
  -- whatever the query calls, nothing can be written from here on in this request
  perform set_config('transaction_read_only', 'on', true);
  execute format('select coalesce(jsonb_agg(to_jsonb(t) - array[''invite_token'', ''cron_token'', ''token'', ''p256dh'', ''endpoint'']), ''[]''::jsonb), count(*) from (select * from (%s) q limit %s) t', q, v_cap + 1) into v_rows, v_n;
  if v_n > v_cap then v_rows := v_rows - v_cap; end if;
  return jsonb_build_object('rows', v_rows, 'count', least(v_n, v_cap), 'more', v_n > v_cap);
end $$;
revoke execute on function public.assistant_sql(text, int) from public, anon;
grant execute on function public.assistant_sql(text, int) to authenticated;
comment on function public.assistant_sql(text, int) is 'Runs one SELECT for the AI assistant as the signed-in user (row-level security applies) in a read-only transaction, with a row cap.';

-- what the assistant should know before the first question: the seasons, the teams, who is asking, what waits
create or replace function public.assistant_context() returns jsonb
language sql stable security invoker set search_path = public as $$
  select jsonb_build_object(
    'user', (select jsonb_build_object('name', full_name, 'role', role) from public.profiles where id = auth.uid()),
    'project', (select name from public.projects where id = public.my_project()),
    'seasons', (select jsonb_agg(jsonb_build_object('id', s.id, 'label', s.label, 'scouting_now', s.is_current_scouting, 'squads_now', s.is_current_operational,
                    'camps', (select count(*) from public.camps c where c.season_id = s.id), 'teams', (select count(*) from public.teams t where t.season_id = s.id)) order by s.label)
                  from public.seasons s where s.project_id = public.my_project()),
    'squads_season', public.squads_season(public.my_project()),
    'teams_now', (select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'players', (select count(*) from public.team_players tp where tp.team_id = t.id and tp.status <> 'left')) order by t.sort)
                    from public.teams t where t.season_id = public.squads_season(public.my_project())),
    'review_open', (select coalesce(jsonb_object_agg(kind, n), '{}'::jsonb) from (select kind, count(*) n from public.review_items where status = 'open' group by kind) x),
    'regions', (select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name) from public.regions where project_id = public.my_project()))
$$;
grant execute on function public.assistant_context() to authenticated;

-- ───────── 2 · conversations ─────────
create table if not exists public.assistant_threads (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  project_id uuid not null default public.my_project() references public.projects(id) on delete cascade,
  title text not null default 'New conversation',
  messages jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists assistant_threads_user on public.assistant_threads(user_id, updated_at desc);
alter table public.assistant_threads enable row level security;
drop policy if exists assistant_threads_own on public.assistant_threads;
create policy assistant_threads_own on public.assistant_threads for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and project_id = (select public.my_project()));
grant select, insert, update, delete on public.assistant_threads to authenticated;
comment on table public.assistant_threads is 'A person''s conversations with the assistant. Only that person reads them.';

-- ───────── 3 · use ─────────
create table if not exists public.assistant_log (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  project_id uuid not null default public.my_project() references public.projects(id) on delete cascade,
  asked_at timestamptz not null default now(),
  question text, model text, steps int, queries int, ms int, tokens_in int, tokens_out int, ok boolean not null default true, error text
);
create index if not exists assistant_log_time on public.assistant_log(project_id, asked_at desc);
alter table public.assistant_log enable row level security;
drop policy if exists assistant_log_write on public.assistant_log;
create policy assistant_log_write on public.assistant_log for insert to authenticated with check (user_id = (select auth.uid()) and project_id = (select public.my_project()));
drop policy if exists assistant_log_read on public.assistant_log;
create policy assistant_log_read on public.assistant_log for select to authenticated using (project_id = (select public.my_project()) and (select public.is_admin()));
grant select, insert on public.assistant_log to authenticated;
comment on table public.assistant_log is 'One line per question asked of the assistant: who, how many steps and queries, how long, how many tokens. Admins read it.';

create or replace function public.assistant_usage(p_days int default 30) returns jsonb
language sql stable set search_path = public as $$
  select case when not public.is_admin() then null else jsonb_build_object(
    'questions', count(*), 'people', count(distinct user_id), 'tokens_in', coalesce(sum(tokens_in), 0), 'tokens_out', coalesce(sum(tokens_out), 0),
    'failed', count(*) filter (where not ok), 'avg_seconds', round(avg(ms) / 1000.0, 1)) end
    from public.assistant_log where project_id = public.my_project() and asked_at > now() - make_interval(days => greatest(1, p_days))
$$;
grant execute on function public.assistant_usage(int) to authenticated;

-- ───────── 4 · matches missed, for call-ups a person or the workbook describes ─────────
select pg_temp.patch_fn('public.nt_derive(uuid)',
  $o$                 and d.day between c2.starts_on - 3 and coalesce(c2.ends_on, c2.starts_on) + 3
            ) a on true$o$,
  $n$                 and d.day between c2.starts_on - 3 and coalesce(c2.ends_on, c2.starts_on) + 3
              union all
              select 'm', s.team_id from public.team_match_sheets s cross join lateral jsonb_array_elements(s.rows) r
               where s.day between c2.starts_on - 3 and coalesce(c2.ends_on, c2.starts_on) + 3 and upper(r->>'s') = 'NT'
                 and exists (select 1 from public.team_players tp where tp.team_id = s.team_id and tp.player_id = c2.player_id)
                 and public.talent_norm((public.talent_parse_name(r->>'n')).o_name) = any(public.talent_player_keys(c2.player_id))
            ) a on true$n$);
