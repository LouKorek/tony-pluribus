-- 0060 · National team
--
-- Which Tony players are called up to Rwanda's national teams, for what, for how long, and what they played there.
-- Three sources, one list:
--   · the presence sheets: every "NT" day (and every match missed as NT in TOTAL MATCH) becomes part of a call-up
--     window, with no typing from anyone;
--   · the "National Team" folder at the root of the Talent folder: a workbook with a Call-ups sheet and an
--     Appearances sheet, read like every other workbook; a row there completes or replaces what the sheets showed;
--   · the screen itself (Teams › National team).
-- A call-up read from the sheets has no age group; it is guessed from the player's age and marked as a guess
-- until someone confirms it. Safe to run twice.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if;
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

create table if not exists public.nt_callups (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  nt_team text,                                  -- U15 · U17 · U20 · U23 · Senior
  team_guessed boolean not null default false,   -- the age group came from the player's age, not from a person
  event text,                                    -- what he was called for: a tournament, a qualifier, a camp
  starts_on date not null,
  ends_on date,
  status text not null default 'called' check (status in ('called', 'joined', 'withdrawn', 'standby')),
  source text not null default 'manual' check (source in ('attendance', 'sheet', 'manual')),
  sessions_missed int not null default 0,        -- Tony sessions marked NT inside the window
  matches_missed int not null default 0,         -- Tony matches marked NT inside the window
  tony_team_id uuid references public.teams(id) on delete set null,
  link text,                                     -- the federation's announcement, when there is one
  notes text,
  file_id uuid references public.talent_files(id) on delete set null,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.nt_callups is 'A Tony player called up to a national team: from the NT days of the presence sheets (source attendance), from the workbook in the National Team folder (sheet), or entered on the screen (manual).';
create index if not exists nt_callups_player on public.nt_callups(player_id, starts_on);
create unique index if not exists nt_callups_derived on public.nt_callups(player_id, starts_on) where source = 'attendance';

create table if not exists public.nt_appearances (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  callup_id uuid references public.nt_callups(id) on delete set null,
  nt_team text,
  played_on date,
  opponent text,
  competition text,
  started boolean,
  minutes int,
  goals int not null default 0,
  assists int not null default 0,
  notes text,
  source text not null default 'manual' check (source in ('sheet', 'manual')),
  file_id uuid references public.talent_files(id) on delete set null,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
comment on table public.nt_appearances is 'A match a Tony player played for a national team.';
create index if not exists nt_appearances_player on public.nt_appearances(player_id, played_on);

alter table public.nt_callups enable row level security;
alter table public.nt_appearances enable row level security;
drop policy if exists nt_callups_read on public.nt_callups;
create policy nt_callups_read on public.nt_callups for select to authenticated using (project_id = (select public.my_project()) and (select public.is_staff()));
drop policy if exists nt_callups_write on public.nt_callups;
create policy nt_callups_write on public.nt_callups for all to authenticated
  using (project_id = (select public.my_project()) and (select public.can('squads', 2)))
  with check (project_id = (select public.my_project()) and (select public.can('squads', 2)));
drop policy if exists nt_appearances_read on public.nt_appearances;
create policy nt_appearances_read on public.nt_appearances for select to authenticated using (project_id = (select public.my_project()) and (select public.is_staff()));
drop policy if exists nt_appearances_write on public.nt_appearances;
create policy nt_appearances_write on public.nt_appearances for all to authenticated
  using (project_id = (select public.my_project()) and (select public.can('squads', 2)))
  with check (project_id = (select public.my_project()) and (select public.can('squads', 2)));
grant select, insert, update, delete on public.nt_callups, public.nt_appearances to authenticated;

-- a change made by a person makes the row his: the sheets no longer rewrite it
create or replace function public.nt_callups_touch() returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  if coalesce(current_setting('pluribus.system', true), '') <> 'on' then
    if new.source = 'attendance' and (new.nt_team is distinct from old.nt_team or new.event is distinct from old.event or new.starts_on is distinct from old.starts_on
        or new.ends_on is distinct from old.ends_on or new.status is distinct from old.status or new.notes is distinct from old.notes or new.link is distinct from old.link) then
      new.source := 'manual';
    end if;
    if new.nt_team is distinct from old.nt_team then new.team_guessed := false; end if;
  end if;
  return new;
end $$;
drop trigger if exists nt_callups_touch on public.nt_callups;
create trigger nt_callups_touch before update on public.nt_callups for each row execute function public.nt_callups_touch();

-- the national team a player of that age belongs to in a given year
create or replace function public.nt_team_for(p_birth_year int, p_day date) returns text language sql immutable as $$
  select case when p_birth_year is null or p_day is null then null
              when extract(year from p_day)::int - p_birth_year <= 15 then 'U15'
              when extract(year from p_day)::int - p_birth_year <= 17 then 'U17'
              when extract(year from p_day)::int - p_birth_year <= 20 then 'U20'
              when extract(year from p_day)::int - p_birth_year <= 23 then 'U23' else 'Senior' end
$$;

-- "u-17", "Rwanda U17", "amavubi", "senior" → the label kept
create or replace function public.nt_team_label(p text) returns text language sql immutable as $$
  select case when coalesce(trim(p), '') = '' then null
              when p ~* 'u\s*-?\s*(\d\d)' then 'U' || substring(p from '(?i)u\s*-?\s*(\d\d)')
              when p ~* '(senior|amavubi|\ma\s*team|first team)' then 'Senior'
              else initcap(trim(p)) end
$$;

-- names in the workbook that fit no squad player
create table if not exists public.nt_unmatched (
  project_id uuid not null references public.projects(id) on delete cascade,
  raw text not null,
  file_id uuid references public.talent_files(id) on delete cascade,
  first_seen timestamptz not null default now(), last_seen timestamptz not null default now(),
  primary key (project_id, raw)
);
alter table public.nt_unmatched enable row level security;
comment on table public.nt_unmatched is 'A player name in the National Team workbook that fits no player of the Tony squads. Review asks who it is.';

-- a name written in the national team workbook → a player who is or was in a Tony squad
create or replace function public.nt_find_player(p_project uuid, p_raw text) returns uuid
language plpgsql stable security definer set search_path = public as $$
declare v_key text; v_ids uuid[];
begin
  v_key := public.talent_norm((public.talent_parse_name(p_raw)).o_name);
  if coalesce(v_key, '') = '' then return null; end if;
  select array_agg(distinct p.id) into v_ids from public.players p
   where p.project_id = p_project and p.merged_into is null
     and exists (select 1 from public.team_players tp where tp.player_id = p.id)
     and v_key = any(public.talent_player_keys(p.id));
  if cardinality(v_ids) = 1 then return v_ids[1]; end if;
  if cardinality(v_ids) > 1 then return null; end if;
  select array_agg(distinct p.id) into v_ids from public.players p
   where p.project_id = p_project and p.merged_into is null
     and exists (select 1 from public.team_players tp where tp.player_id = p.id)
     and public.talent_names_related(string_to_array(v_key, ' '), string_to_array(p.name_key, ' '));
  if cardinality(v_ids) = 1 then return v_ids[1]; end if;
  return null;
end $$;
revoke execute on function public.nt_find_player(uuid, text) from public, anon;

-- ───────── from the presence sheets ─────────
-- NT days no more than six days apart are one call-up.
create or replace function public.nt_derive(p_project uuid) returns int
language plpgsql security definer set search_path = public as $$
declare v_was text := coalesce(current_setting('pluribus.system', true), ''); n int := 0;
begin
  perform set_config('pluribus.system', 'on', true);
  create temp table if not exists _nt (player_id uuid, starts_on date, ends_on date, sessions int, matches int, team_id uuid) on commit drop;
  truncate _nt;
  insert into _nt
  with marks as (
    select a.player_id, d.day, d.team_id, 1 s, 0 m
      from public.attendance a join public.team_days d on d.id = a.day_id join public.teams t on t.id = d.team_id
     where t.project_id = p_project and coalesce(a.minutes, 0) = 0 and public.attendance_code_key(a.code) = 'NT'
    union all
    select tp.player_id, s.day, s.team_id, 0, 1
      from public.team_match_sheets s join public.teams t on t.id = s.team_id
     cross join lateral jsonb_array_elements(s.rows) r
      join public.team_players tp on tp.team_id = s.team_id
      join public.players p on p.id = tp.player_id
     where t.project_id = p_project and s.day is not null and upper(r->>'s') = 'NT'
       and public.talent_norm((public.talent_parse_name(r->>'n')).o_name) = any(public.talent_player_keys(p.id))
  ), g as (
    select m.*, sum(case when m.day - m.prev > 6 or m.prev is null then 1 else 0 end) over (partition by m.player_id order by m.day, m.s desc) grp
      from (select marks.*, lag(day) over (partition by player_id order by day, s desc) prev from marks) m
  )
  select player_id, min(day), max(day), sum(s)::int, sum(m)::int, (array_agg(team_id order by day desc))[1] from g group by player_id, grp;

  -- a window a person or the workbook already describes is theirs
  delete from _nt w where exists (select 1 from public.nt_callups c where c.player_id = w.player_id and c.source <> 'attendance'
                                    and c.starts_on <= w.ends_on + 3 and coalesce(c.ends_on, c.starts_on) >= w.starts_on - 3);
  -- ... and takes the count of what was missed from the sheets
  update public.nt_callups c set sessions_missed = x.s, matches_missed = x.m, tony_team_id = coalesce(c.tony_team_id, x.team_id)
    from (select c2.id, coalesce(sum(case when a.kind = 's' then 1 end), 0)::int s, coalesce(sum(case when a.kind = 'm' then 1 end), 0)::int m, (array_agg(a.team_id))[1] team_id
            from public.nt_callups c2
            join lateral (
              select 's' kind, d.team_id from public.attendance a2 join public.team_days d on d.id = a2.day_id
               where a2.player_id = c2.player_id and coalesce(a2.minutes, 0) = 0 and public.attendance_code_key(a2.code) = 'NT'
                 and d.day between c2.starts_on - 3 and coalesce(c2.ends_on, c2.starts_on) + 3
            ) a on true
           where c2.project_id = p_project and c2.source <> 'attendance' group by c2.id) x
   where c.id = x.id and (c.sessions_missed, c.matches_missed) is distinct from (x.s, x.m);

  delete from public.nt_callups c where c.project_id = p_project and c.source = 'attendance'
     and not exists (select 1 from _nt w where w.player_id = c.player_id and w.starts_on = c.starts_on);
  insert into public.nt_callups(project_id, player_id, nt_team, team_guessed, starts_on, ends_on, status, source, sessions_missed, matches_missed, tony_team_id, created_by)
  select p_project, w.player_id, public.nt_team_for(p.birth_year, w.starts_on), true, w.starts_on, w.ends_on, 'joined', 'attendance', w.sessions, w.matches, w.team_id, null
    from _nt w join public.players p on p.id = w.player_id
  on conflict (player_id, starts_on) where source = 'attendance'
  do update set ends_on = excluded.ends_on, sessions_missed = excluded.sessions_missed, matches_missed = excluded.matches_missed, tony_team_id = excluded.tony_team_id
   where (public.nt_callups.ends_on, public.nt_callups.sessions_missed, public.nt_callups.matches_missed) is distinct from (excluded.ends_on, excluded.sessions_missed, excluded.matches_missed);
  get diagnostics n = row_count;
  perform set_config('pluribus.system', v_was, true);
  return n;
end $$;
revoke execute on function public.nt_derive(uuid) from public, anon, authenticated;

-- ───────── from the workbook in the National Team folder ─────────
-- p = { callups: [{player, nt_team, event, from, to, status, notes, link}], appearances: [{player, date, nt_team, opponent, competition, started, minutes, goals, assists, notes}] }
create or replace function public.talent_apply_national(p_project uuid, p_file uuid, p jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare r jsonb; pid uuid; n int := 0; v_missing text[] := '{}'; v_was text := coalesce(current_setting('pluribus.system', true), ''); v_status text; v_date date;
  v_iso constant text := '^\d{4}-\d{2}-\d{2}$';
begin
  perform set_config('pluribus.system', 'on', true);
  delete from public.nt_appearances where file_id = p_file and source = 'sheet';
  delete from public.nt_callups where file_id = p_file and source = 'sheet';
  for r in select * from jsonb_array_elements(coalesce(p->'callups', '[]'::jsonb)) loop
    if coalesce(r->>'from', '') !~ v_iso then continue; end if;
    pid := public.nt_find_player(p_project, r->>'player');
    if pid is null then v_missing := v_missing || (r->>'player'); continue; end if;
    v_status := case when r->>'status' ~* '(withdr|declin|refus|injur|did not)' then 'withdrawn' when r->>'status' ~* '(stand|reserve|wait)' then 'standby'
                     when r->>'status' ~* '(join|attend|present|played|went)' then 'joined' else 'called' end;
    insert into public.nt_callups(project_id, player_id, nt_team, team_guessed, event, starts_on, ends_on, status, source, link, notes, file_id, created_by)
    select p_project, pid, coalesce(public.nt_team_label(r->>'nt_team'), public.nt_team_for(pl.birth_year, (r->>'from')::date)), public.nt_team_label(r->>'nt_team') is null,
           nullif(left(trim(r->>'event'), 160), ''), (r->>'from')::date, case when r->>'to' ~ v_iso and (r->>'to')::date >= (r->>'from')::date then (r->>'to')::date end,
           v_status, 'sheet', nullif(left(trim(r->>'link'), 400), ''), nullif(left(trim(r->>'notes'), 400), ''), p_file, null
      from public.players pl where pl.id = pid;
    n := n + 1;
  end loop;
  for r in select * from jsonb_array_elements(coalesce(p->'appearances', '[]'::jsonb)) loop
    pid := public.nt_find_player(p_project, r->>'player');
    if pid is null then v_missing := v_missing || (r->>'player'); continue; end if;
    v_date := case when r->>'date' ~ v_iso then (r->>'date')::date end;
    insert into public.nt_appearances(project_id, player_id, callup_id, nt_team, played_on, opponent, competition, started, minutes, goals, assists, notes, source, file_id, created_by)
    select p_project, pid,
           (select c.id from public.nt_callups c where c.player_id = pid and v_date between c.starts_on - 2 and coalesce(c.ends_on, c.starts_on) + 2 order by (c.source = 'sheet') desc, c.starts_on desc limit 1),
           coalesce(public.nt_team_label(r->>'nt_team'), public.nt_team_for(pl.birth_year, v_date)), v_date,
           nullif(left(trim(r->>'opponent'), 120), ''), nullif(left(trim(r->>'competition'), 160), ''),
           case when r->>'started' ~* '^(y|yes|x|1|true|start|xi)' then true when r->>'started' ~* '^(n|no|0|false|sub|bench)' then false end,
           case when r->>'minutes' ~ '^\d{1,3}$' then (r->>'minutes')::int end,
           case when r->>'goals' ~ '^\d{1,2}$' then (r->>'goals')::int else 0 end, case when r->>'assists' ~ '^\d{1,2}$' then (r->>'assists')::int else 0 end,
           nullif(left(trim(r->>'notes'), 400), ''), 'sheet', p_file, null
      from public.players pl where pl.id = pid;
    n := n + 1;
  end loop;
  -- names that fit no squad player wait in Review
  delete from public.nt_unmatched where file_id = p_file;
  insert into public.nt_unmatched(project_id, raw, file_id)
  select p_project, trim(x.m), p_file from (select distinct unnest(v_missing) m) x where coalesce(trim(x.m), '') <> ''
  on conflict (project_id, raw) do update set last_seen = now(), file_id = excluded.file_id;
  perform set_config('pluribus.system', v_was, true);
  perform public.nt_derive(p_project);
  return n;
end $$;
revoke execute on function public.talent_apply_national(uuid, uuid, jsonb) from public, anon, authenticated;

select pg_temp.patch_fn('public.talent_content_kind(text,text)',
  $o$    else null end$o$,
  $n$    when p_path ~* '^National Teams?/' and p_path !~ '/~\$' then 'national'
    else null end$n$);
select pg_temp.patch_fn('public.talent_apply(uuid,text,jsonb)',
  $o$    when 'weekreport' then public.talent_apply_weekreport(f.project_id, p_file, p)$o$,
  $n$    when 'weekreport' then public.talent_apply_weekreport(f.project_id, p_file, p)
    when 'national' then public.talent_apply_national(f.project_id, p_file, p)$n$);

-- the call-ups follow the presence sheets: every Review run (hourly) and every read of a presence workbook
select pg_temp.patch_fn('public.review_run(uuid)',
  $o$  v := public.review_scan(p_project);$o$,
  $n$  perform public.nt_derive(p_project);
  v := public.review_scan(p_project);$n$);

-- Review: a name in the workbook that fits no one
create or replace function public.review_scan_nt(p_project uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into _found(kind, key, area, severity, title, why, advice, data, fingerprint)
  select 'nt_unmatched_name', u.raw, 'squads', 2,
         '"' || u.raw || '" in the National Team workbook fits no squad player',
         'The row is not counted for anyone until the system knows who it is. It looks for the name among the players who are or were in a Tony squad.',
         case when y.n > 0 then 'Pick who it is; the name is remembered and the workbook is read again.' else 'Write the name as it is in the squad list, or pick the player.' end,
         jsonb_build_object('raw', u.raw, 'candidates', coalesce(y.list, '[]'::jsonb)), ''
    from public.nt_unmatched u
    left join lateral (
      select count(*) n, jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name) order by q.name) list
        from (select distinct p.id, public.review_pname(p) name
                from public.players p
               where p.project_id = p_project and p.merged_into is null
                 and exists (select 1 from public.team_players tp where tp.player_id = p.id)
                 and string_to_array(p.name_key, ' ') && string_to_array(public.talent_norm((public.talent_parse_name(u.raw)).o_name), ' ')
               limit 12) q) y on true
   where u.project_id = p_project;
end $$;
revoke execute on function public.review_scan_nt(uuid) from public, anon, authenticated;
select pg_temp.patch_fn('public.review_scan_more(uuid,uuid,date)',
  $o$  if v_season is null then return; end if;$o$,
  $n$  perform public.review_scan_nt(p_project);
  if v_season is null then return; end if;$n$);
select pg_temp.patch_fn('public.review_decide(uuid,text,jsonb)',
  $o$  elsif p_action = 'left_reason' then$o$,
  $n$  elsif p_action = 'nt_link_name' then -- a name in the National Team workbook is this player
    v_other := (p_payload->>'player')::uuid;
    if not exists (select 1 from public.players where id = v_other and project_id = i.project_id and merged_into is null) then raise exception 'Player not found'; end if;
    insert into public.player_aliases(project_id, name_key, player_id, source)
    values (i.project_id, public.talent_norm((public.talent_parse_name(i.data->>'raw')).o_name), v_other, 'staff') on conflict do nothing;
    delete from public.nt_unmatched where project_id = i.project_id and raw = i.data->>'raw';
    update public.talent_content c set parsed_modified_at = null from public.talent_files f
     where f.id = c.file_id and f.project_id = i.project_id and c.kind = 'national';

  elsif p_action = 'left_reason' then$n$);

-- ───────── what the screen shows ─────────
create or replace function public.nt_overview() returns jsonb
language sql stable set search_path = public as $$
  with c as (
    select c.*, p.first_name, p.last_name, p.birth_year, p.photo_file_id, t.name tony_team, s.label tony_season,
           (select count(*) from public.nt_appearances a where a.callup_id = c.id) caps
      from public.nt_callups c join public.players p on p.id = c.player_id
      left join public.teams t on t.id = c.tony_team_id left join public.seasons s on s.id = t.season_id
     where c.project_id = public.my_project() and p.merged_into is null
  ), a as (
    select a.*, p.first_name, p.last_name from public.nt_appearances a join public.players p on p.id = a.player_id
     where a.project_id = public.my_project() and p.merged_into is null
  )
  select jsonb_build_object(
    'callups', coalesce((select jsonb_agg(to_jsonb(c) - 'project_id' - 'created_by' order by c.starts_on desc, c.last_name) from c), '[]'::jsonb),
    'appearances', coalesce((select jsonb_agg(to_jsonb(a) - 'project_id' - 'created_by' order by a.played_on desc nulls last) from a), '[]'::jsonb),
    'files', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name, 'path', f.path, 'modified_at', f.modified_at, 'ext', f.ext) order by f.modified_at desc)
                         from public.talent_files f where f.project_id = public.my_project() and not f.is_folder and f.path ~* '^National Teams?/'), '[]'::jsonb),
    'folder', exists (select 1 from public.talent_files f where f.project_id = public.my_project() and f.path ~* '^National Teams?(/|$)'),
    'workbook', (select jsonb_build_object('path', f.path, 'read_at', tc.parsed_at, 'rows', tc.rows, 'error', tc.error)
                   from public.talent_files f left join public.talent_content tc on tc.file_id = f.id
                  where f.project_id = public.my_project() and public.talent_content_kind(f.path, f.ext) = 'national' order by f.modified_at desc limit 1))
$$;
grant execute on function public.nt_overview() to authenticated;

-- a player's national team record, for his card
create or replace function public.player_national(p_player uuid) returns jsonb
language sql stable set search_path = public as $$
  select jsonb_build_object(
    'callups', (select count(*) from public.nt_callups where player_id = p_player and status <> 'withdrawn'),
    'teams', (select coalesce(jsonb_agg(distinct nt_team) filter (where nt_team is not null), '[]'::jsonb) from public.nt_callups where player_id = p_player and status <> 'withdrawn'),
    'days', (select coalesce(sum(coalesce(ends_on, starts_on) - starts_on + 1), 0) from public.nt_callups where player_id = p_player and status <> 'withdrawn'),
    'sessions_missed', (select coalesce(sum(sessions_missed), 0) from public.nt_callups where player_id = p_player),
    'caps', (select count(*) from public.nt_appearances where player_id = p_player),
    'minutes', (select coalesce(sum(minutes), 0) from public.nt_appearances where player_id = p_player),
    'goals', (select coalesce(sum(goals), 0) from public.nt_appearances where player_id = p_player),
    'last', (select jsonb_build_object('nt_team', nt_team, 'event', event, 'starts_on', starts_on, 'ends_on', ends_on, 'guessed', team_guessed)
               from public.nt_callups where player_id = p_player and status <> 'withdrawn' order by starts_on desc limit 1))
$$;
grant execute on function public.player_national(uuid) to authenticated;

-- ───────── the staff hear about a new call-up, once ─────────
insert into public.notification_types (code, audience, category, label, description, default_in_app, default_push, group_window, sort) values
  ('nt.callup', '{owner,admin,staff}', 'players', 'National team call-up', 'A Tony player is with a national team: seen in the presence sheets or entered in the National Team workbook.', true, true, null, 89)
on conflict (code) do update set audience = excluded.audience, category = excluded.category, label = excluded.label, description = excluded.description,
  default_in_app = excluded.default_in_app, default_push = excluded.default_push, group_window = excluded.group_window, sort = excluded.sort;

create or replace function public.nt_notify(p_project uuid) returns int
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0; v_today date := (now() at time zone 'Africa/Kigali')::date;
begin
  for r in select coalesce(c.nt_team, 'the national team') team, min(c.starts_on) since, count(*) k,
                  string_agg(trim(p.first_name || ' ' || p.last_name), ', ' order by p.last_name) names, array_agg(c.id) ids
             from public.nt_callups c join public.players p on p.id = c.player_id
            where c.project_id = p_project and c.status <> 'withdrawn' and c.starts_on > v_today - 21
              and not exists (select 1 from public.notification_once o where o.key = 'nt:' || c.player_id || ':' || c.starts_on)
            group by 1 loop
    perform public.notify_staff('nt.callup', p_project, null,
      case when r.k = 1 then r.names || ' is with Rwanda ' || r.team else r.k || ' players are with Rwanda ' || r.team end,
      case when r.k = 1 then 'Since ' || to_char(r.since, 'DD Mon') || '. His Tony sessions in these days are not counted against him.'
           else r.names || '. Their Tony sessions in these days are not counted against them.' end,
      '/national-team', jsonb_build_object('team', r.team, 'players', r.k));
    n := n + 1;
  end loop;
  insert into public.notification_once(key)
  select 'nt:' || c.player_id || ':' || c.starts_on from public.nt_callups c where c.project_id = p_project
  on conflict do nothing;
  return n;
end $$;
revoke execute on function public.nt_notify(uuid) from public, anon, authenticated;

select pg_temp.patch_fn('public.review_tick(boolean)',
  $o$      if p_notify then perform public.review_notify(r.project_id); end if;$o$,
  $n$      if p_notify then perform public.review_notify(r.project_id); perform public.nt_notify(r.project_id); end if;$n$);

-- once: build the list from what the sheets already hold; what is there today is known, not news
do $$ declare r record; begin
  for r in select distinct project_id from public.teams loop perform public.nt_derive(r.project_id); end loop;
end $$;
insert into public.notification_once(key) select 'nt:' || player_id || ':' || starts_on from public.nt_callups on conflict do nothing;
