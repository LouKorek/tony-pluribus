-- 0056 · Appearances: who started, who came on, how many minutes
--
-- "Matches" on Squads and on the player card counted the rows of match_players, and a row existed only for a player
-- who scored, assisted or was booked. A boy who played every match and never scored showed 0 matches.
-- The presence workbook has a sheet the system skipped, TOTAL MATCH: for every match, every player's status
-- (S starter, B bench, NS not selected, I injured, NT national team, OUT…) and his minutes, including guests from
-- another age group ("EGIDE (U20)"). It is read now, kept as it was written, and laid over the matches by date.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if;
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

-- the sheet as written: one row per match column
create table if not exists public.team_match_sheets (
  team_id uuid not null references public.teams(id) on delete cascade,
  day date not null,
  day_alt date,              -- the other reading of a date Excel may have turned round (05.10 ↔ 10 May)
  label text,                -- "4-2 vs VOLCANO FC (H) 13H30"
  rows jsonb not null,       -- [{ n: name as written, s: status, min: minutes }]
  read_at timestamptz not null default now(),
  primary key (team_id, day)
);
comment on table public.team_match_sheets is 'The TOTAL MATCH sheet of a team''s presence workbook as it was read: per match day, every player''s status and minutes. talent_align_appearances lays it over match_players.';
alter table public.team_match_sheets enable row level security;
drop policy if exists team_match_sheets_read on public.team_match_sheets;
create policy team_match_sheets_read on public.team_match_sheets for select to authenticated
  using ((select public.is_staff()) and exists (select 1 from public.teams t where t.id = team_id and t.project_id = (select public.my_project())));
grant select on public.team_match_sheets to authenticated;

alter table public.match_players add column if not exists sheet_status text; -- S | B as the TOTAL MATCH sheet says; empty when the row comes from the stats sheet only
comment on column public.match_players.sheet_status is 'S = started, B = on the bench (minutes > 0 means he came on). Empty for a row known only from goals, assists or cards.';

create or replace function public.talent_align_appearances(p_project uuid, p_team uuid) returns int
language plpgsql security definer set search_path = public as $$
declare sh record; r jsonb; v_match uuid; v_cnt int; pid uuid; n int := 0; v_opp text; keep uuid[]; v_was text := coalesce(current_setting('pluribus.system', true), ''); v_keys text := coalesce(current_setting('pluribus.file_keys', true), '');
        names jsonb := '{}'::jsonb;
begin
  if p_team is null or not exists (select 1 from public.team_match_sheets where team_id = p_team) then return 0; end if;
  perform set_config('pluribus.system', 'on', true);
  perform set_config('pluribus.file_keys', '', true);
  for sh in select * from public.team_match_sheets where team_id = p_team order by day loop
    -- the match of that day; of two the same day, the one whose opponent the label names
    v_opp := nullif(trim(substring(coalesce(sh.label, '') from '(?i)(?:vs\.?\s+|^\s*\d+\s*-\s*\d+\s+)([^()]+?)\s*(?:\(|\d{1,2}H|$)')), '');
    select count(*) into v_cnt from public.matches m where m.team_id = p_team and m.played_on = sh.day;
    if v_cnt = 0 and sh.day_alt is not null then
      select count(*) into v_cnt from public.matches m where m.team_id = p_team and m.played_on = sh.day_alt;
      if v_cnt > 0 then sh.day := sh.day_alt; end if;
    end if;
    if v_cnt = 0 then continue; end if;
    select m.id into v_match from public.matches m where m.team_id = p_team and m.played_on = sh.day
     order by (v_opp is not null and public.talent_same_opponent(m.opponent, v_opp)) desc, m.created_at limit 1;
    if v_cnt > 1 and not exists (select 1 from public.matches m where m.id = v_match and v_opp is not null and public.talent_same_opponent(m.opponent, v_opp)) then continue; end if;
    keep := '{}';
    for r in select * from jsonb_array_elements(sh.rows) loop
      if (r->>'s') not in ('S', 'B') and coalesce((r->>'min')::int, 0) = 0 then continue; end if; -- not in the match-day squad
      if names ? (r->>'n') then pid := nullif(names->>(r->>'n'), '')::uuid;
      else pid := public.talent_match_player(p_project, r->>'n', p_team); names := names || jsonb_build_object(r->>'n', coalesce(pid::text, ''));
      end if;
      if pid is null then continue; end if;
      insert into public.match_players(match_id, player_id, minutes, started, sheet_status)
      values (v_match, pid, coalesce((r->>'min')::int, 0), (r->>'s') = 'S', case when (r->>'s') in ('S', 'B') then r->>'s' else 'B' end)
      on conflict (match_id, player_id) do update set minutes = excluded.minutes, started = excluded.started, sheet_status = excluded.sheet_status;
      keep := array_append(keep, pid); n := n + 1;
    end loop;
    -- a player the sheet no longer lists for this match: his sheet row goes, his goals stay
    delete from public.match_players mp where mp.match_id = v_match and mp.sheet_status is not null and not (mp.player_id = any(keep))
       and mp.goals = 0 and mp.assists = 0 and mp.yellow = 0 and mp.red = 0;
    update public.match_players mp set sheet_status = null, minutes = null, started = null
     where mp.match_id = v_match and mp.sheet_status is not null and not (mp.player_id = any(keep));
  end loop;
  perform set_config('pluribus.file_keys', v_keys, true);
  perform set_config('pluribus.system', v_was, true);
  return n;
end $$;
revoke execute on function public.talent_align_appearances(uuid, uuid) from public, anon, authenticated;

-- the presence workbook brings the sheet; the stats sheet and the match reports bring the matches it is laid over
do $$ declare src text := pg_get_functiondef('public.talent_apply_presence(uuid,uuid,jsonb)'::regprocedure);
begin
  if position('team_match_sheets' in src) = 0 then
    execute replace(src, E'  perform public.team_mark_left(p_team);\n  return n;\nend',
      E'  if p ? ''appearances'' then\n' ||
      E'    delete from public.team_match_sheets where team_id = p_team;\n' ||
      E'    insert into public.team_match_sheets(team_id, day, day_alt, label, rows)\n' ||
      E'    select p_team, (a->>''date'')::date, nullif(a->>''date_alt'', '''')::date, nullif(a->>''label'', ''''), a->''rows''\n' ||
      E'      from jsonb_array_elements(p->''appearances'') a where nullif(a->>''date'', '''') is not null\n' ||
      E'    on conflict (team_id, day) do update set rows = excluded.rows, label = excluded.label, day_alt = excluded.day_alt, read_at = now();\n' ||
      E'    perform public.talent_align_appearances(p_project, p_team);\n' ||
      E'  end if;\n' ||
      E'  perform public.team_mark_left(p_team);\n  return n;\nend');
  end if;
end $$;

select pg_temp.patch_fn('public.talent_apply(uuid,text,jsonb)'::regprocedure,
  E'    else 0 end;\n',
  E'    else 0 end;\n  if p_kind in (''matchstats'', ''matchreport'') and v_team is not null then perform public.talent_align_appearances(f.project_id, v_team); end if;\n');

-- ───────── the season of a squad: appearances counted as appearances ─────────
drop function if exists public.team_summary(uuid);
create function public.team_summary(p_team uuid)
returns table(player_id uuid, sessions int, attended int, minutes int, matches int, goals int, assists int, yellow int, red int,
              sprint_10m numeric, sprint_20m numeric, weight_kg numeric, height_cm numeric, grade text,
              team_sessions int, with_team int, other_team int, at_match int, selection int, medical int, excused int, unexcused int, discipline int, not_expected int,
              first_day date, last_day date, out_since date,
              starts int, sub_on int, unused int, match_minutes int, team_matches int, has_sheet boolean)
language sql stable set search_path = public as $$
  with squad as (
    select tp.player_id from public.team_players tp where tp.team_id = p_team
  ), proj as (
    select t.project_id, t.season_id from public.teams t where t.id = p_team
  ), days as (
    select d.id, d.kind, d.day, d.seq from public.team_days d where d.team_id = p_team
  ), cells as (
    select a.player_id, d.day, d.seq, coalesce(a.minutes, 0) as minutes,
           public.attendance_class((select project_id from proj), a.code, a.minutes) as class
      from public.attendance a join days d on d.id = a.day_id
     where d.kind = 'training'
  ), att as (
    select c.player_id,
           count(*) filter (where c.class = 'present') as with_team,
           count(*) filter (where c.class = 'other_team') as other_team,
           count(*) filter (where c.class = 'match') as at_match,
           count(*) filter (where c.class = 'selection') as selection,
           count(*) filter (where c.class = 'medical') as medical,
           count(*) filter (where c.class = 'excused') as excused,
           count(*) filter (where c.class = 'unexcused') as unexcused,
           count(*) filter (where c.class = 'discipline') as discipline,
           count(*) filter (where c.class in ('not_expected', 'unknown')) as not_expected,
           min(c.day) filter (where c.class is not null) as first_day,
           max(c.day) filter (where c.class is not null and c.class <> 'not_expected') as last_day
      from cells c group by c.player_id
  ), mins as (
    select a.player_id, coalesce(sum(a.minutes), 0) as minutes
      from public.attendance a join days d on d.id = a.day_id where d.kind = 'training' group by a.player_id
  ), lastcell as (
    select distinct on (a.player_id) a.player_id, public.attendance_code_key(a.code) as code, d.day
      from public.attendance a join days d on d.id = a.day_id
     where a.code is not null or coalesce(a.minutes, 0) > 0
     order by a.player_id, d.day desc, d.seq desc
  ), outs as (
    select l.player_id,
           (select min(d2.day) from public.attendance a2 join days d2 on d2.id = a2.day_id
             where a2.player_id = l.player_id and public.attendance_code_key(a2.code) = 'OUT'
               and not exists (select 1 from public.attendance a3 join days d3 on d3.id = a3.day_id
                                where a3.player_id = l.player_id and d3.day > d2.day and public.attendance_code_key(a3.code) is distinct from 'OUT'
                                  and (a3.code is not null or coalesce(a3.minutes, 0) > 0))) as out_since
      from lastcell l where l.code = 'OUT'
  ), tm as (
    select m.id, exists (select 1 from public.match_players x where x.match_id = m.id and x.sheet_status is not null) as sheeted
      from public.matches m where m.team_id = p_team
  ), played as (
    -- an appearance: on the pitch per the sheet (started, or came on with minutes); for a match the sheet does not cover, a row with a goal, an assist or a card
    select mp.player_id,
           count(*) filter (where mp.sheet_status = 'S' or coalesce(mp.minutes, 0) > 0 or mp.goals > 0 or mp.assists > 0 or (mp.sheet_status is null and not tm.sheeted)) as matches,
           count(*) filter (where mp.sheet_status = 'S') as starts,
           count(*) filter (where mp.sheet_status = 'B' and coalesce(mp.minutes, 0) > 0) as sub_on,
           count(*) filter (where mp.sheet_status = 'B' and coalesce(mp.minutes, 0) = 0) as unused,
           coalesce(sum(mp.minutes), 0) as match_minutes,
           coalesce(sum(mp.goals), 0) as goals, coalesce(sum(mp.assists), 0) as assists,
           coalesce(sum(mp.yellow), 0) as yellow, coalesce(sum(mp.red), 0) as red
      from public.match_players mp join tm on tm.id = mp.match_id
     group by mp.player_id
  ), latest as (
    select distinct on (x.player_id, x.metric) x.player_id, x.metric, x.value
      from public.measurements x join squad s on s.player_id = x.player_id
     where x.team_id = p_team and x.metric in ('sprint_10m', 'sprint_20m', 'weight_kg', 'height_cm')
     order by x.player_id, x.metric, x.taken_on desc nulls last, x.created_at desc
  ), body as (
    select l.player_id,
           max(l.value) filter (where l.metric = 'sprint_10m') as sprint_10m,
           max(l.value) filter (where l.metric = 'sprint_20m') as sprint_20m,
           max(l.value) filter (where l.metric = 'weight_kg') as weight_kg,
           max(l.value) filter (where l.metric = 'height_cm') as height_cm
      from latest l group by l.player_id
  )
  select s.player_id,
         (coalesce(att.with_team, 0) + coalesce(att.other_team, 0) + coalesce(att.at_match, 0) + coalesce(att.medical, 0) + coalesce(att.excused, 0) + coalesce(att.unexcused, 0) + coalesce(att.discipline, 0))::int as sessions,
         (coalesce(att.with_team, 0) + coalesce(att.other_team, 0) + coalesce(att.at_match, 0))::int as attended,
         coalesce(mins.minutes, 0)::int,
         coalesce(played.matches, 0)::int, coalesce(played.goals, 0)::int, coalesce(played.assists, 0)::int,
         coalesce(played.yellow, 0)::int, coalesce(played.red, 0)::int,
         body.sprint_10m, body.sprint_20m, body.weight_kg, body.height_cm,
         e.grade,
         (select count(*) from days where kind = 'training')::int,
         coalesce(att.with_team, 0)::int, coalesce(att.other_team, 0)::int, coalesce(att.at_match, 0)::int, coalesce(att.selection, 0)::int,
         coalesce(att.medical, 0)::int, coalesce(att.excused, 0)::int, coalesce(att.unexcused, 0)::int, coalesce(att.discipline, 0)::int, coalesce(att.not_expected, 0)::int,
         att.first_day, att.last_day, outs.out_since,
         coalesce(played.starts, 0)::int, coalesce(played.sub_on, 0)::int, coalesce(played.unused, 0)::int, coalesce(played.match_minutes, 0)::int,
         (select count(*) from tm)::int, (select coalesce(bool_or(sheeted), false) from tm)
    from squad s
    left join att on att.player_id = s.player_id
    left join mins on mins.player_id = s.player_id
    left join outs on outs.player_id = s.player_id
    left join played on played.player_id = s.player_id
    left join body on body.player_id = s.player_id
    left join public.evaluations e on e.player_id = s.player_id and e.season_id = (select season_id from proj)
$$;
grant execute on function public.team_summary(uuid) to authenticated;

-- one player's matches across teams and seasons, for his card
create or replace function public.player_appearances(p_player uuid)
returns table(season text, team text, matches int, starts int, sub_on int, unused int, minutes int, goals int, assists int, yellow int, red int)
language sql stable set search_path = public as $$
  select s.label, t.name,
         count(*) filter (where mp.sheet_status = 'S' or coalesce(mp.minutes, 0) > 0 or mp.goals > 0 or mp.assists > 0 or (mp.sheet_status is null and not exists (select 1 from public.match_players x where x.match_id = m.id and x.sheet_status is not null)))::int,
         count(*) filter (where mp.sheet_status = 'S')::int,
         count(*) filter (where mp.sheet_status = 'B' and coalesce(mp.minutes, 0) > 0)::int,
         count(*) filter (where mp.sheet_status = 'B' and coalesce(mp.minutes, 0) = 0)::int,
         coalesce(sum(mp.minutes), 0)::int, coalesce(sum(mp.goals), 0)::int, coalesce(sum(mp.assists), 0)::int, coalesce(sum(mp.yellow), 0)::int, coalesce(sum(mp.red), 0)::int
    from public.match_players mp join public.matches m on m.id = mp.match_id join public.teams t on t.id = m.team_id join public.seasons s on s.id = t.season_id
   where mp.player_id = p_player
   group by s.label, t.name, t.sort
   order by s.label desc, t.sort
$$;
grant execute on function public.player_appearances(uuid) to authenticated;

-- every presence workbook and stats sheet is read again: legends, appearances, and the totals block that was read as a match
update public.talent_content set parsed_modified_at = null where kind in ('presence', 'matchstats');
