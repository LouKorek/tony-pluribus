-- 0054 · Attendance is read the way the sheets mean it
--
-- The sheets mark a session with minutes, or with a code. Until now only minutes counted as attending, and every
-- training day of the team counted as a day the player should have been there. So a U17 player who trains some days
-- with the U20 ("U20" in his U17 row) looked like he was missing, and so did a player away with the national team,
-- a player who joined in January, and a player who had left the team ("OUT").
--
-- Every code now has a meaning the system knows (the legend printed in the sheets themselves), in one of nine classes:
--   present      trained with this team, or a team activity (meeting, tests, measurements, video, gym)
--   other_team   trained with another Tony team that day ("U20", "U17"…)            → counts as attending
--   match        at a match that day ("M")                                           → counts as attending
--   selection    away with the national team or at an invited camp ("NT", "BC")      → not expected that day
--   medical      injured or sick                                                     → expected, did not attend
--   excused      school, exams, justified absence                                    → expected, did not attend
--   unexcused    absent                                                              → expected, did not attend
--   discipline   suspended, excluded, expelled                                       → expected, did not attend
--   not_expected out of the team, not eligible, not selected                         → not expected that day
-- A day with nothing written for the player is a day he was not in the team's list: not expected.
-- Attendance = (present + other_team + match) / (those + medical + excused + unexcused + discipline).

create table if not exists public.attendance_codes (
  project_id uuid not null references public.projects(id) on delete cascade,
  code text not null,
  label text not null,
  class text not null check (class in ('present','other_team','match','selection','medical','excused','unexcused','discipline','not_expected','unknown')),
  source text not null default 'legend', -- legend (read from a sheet) | staff (set by a person) | default
  sort int not null default 100,
  created_at timestamptz not null default now(),
  primary key (project_id, code)
);
comment on table public.attendance_codes is 'What each attendance code in the presence sheets means and how it counts. Seeded from the legends printed in the sheets; new codes are learned from each sheet''s legend and wait for a person when the meaning is unclear.';
alter table public.attendance_codes enable row level security;
drop policy if exists attendance_codes_read on public.attendance_codes;
create policy attendance_codes_read on public.attendance_codes for select to authenticated using (project_id = (select public.my_project()));
drop policy if exists attendance_codes_write on public.attendance_codes;
create policy attendance_codes_write on public.attendance_codes for all to authenticated
  using (project_id = (select public.my_project()) and (select public.can('attendance', 2)))
  with check (project_id = (select public.my_project()) and (select public.can('attendance', 2)));
grant select, insert, update, delete on public.attendance_codes to authenticated;

-- a code as written → the code as it is looked up: upper case, no accents, "JA1" and "*9" without their number
create or replace function public.attendance_code_key(p_code text) returns text
language sql immutable set search_path = public as $$
  select case
    when p_code is null or btrim(p_code) = '' then null
    when btrim(p_code) ~ '^\*' then '*'
    when upper(btrim(p_code)) ~ '^U-?\d\d$' then regexp_replace(upper(btrim(p_code)), '-', '')
    else regexp_replace(translate(upper(btrim(p_code)), 'ÁÀÂÃÉÈÊÍÓÔÕÚÇ', 'AAAAEEEIOOOUC'), '\d+$', '')
  end
$$;

-- the class a label read from a sheet's legend most likely means
create or replace function public.attendance_class_guess(p_code text, p_label text) returns text
language sql immutable set search_path = public as $$
  select case
    when public.attendance_code_key(p_code) ~ '^U\d\d$' then 'other_team'
    when p_label ~* 'national|selection|camp' then 'selection'
    when p_label ~* 'injur|sick|ill|medical|doctor|hospital' then 'medical'
    when p_label ~* 'school|exam|justif|permission|family|funeral|travel' then 'excused'
    when p_label ~* 'suspend|exclu|expel|disciplin' then 'discipline'
    when p_label ~* 'out of|not el[ie]g|not selected|left|released' then 'not_expected'
    when p_label ~* '^\s*absen' then 'unexcused'
    when p_label ~* 'match|game' then 'match'
    when p_label ~* 'meeting|test|measure|video|gym|analysis|recovery|session|training' then 'present'
    else 'unknown' end
$$;

-- the legend the sheets print (September 2024 to today), for every project that has teams
insert into public.attendance_codes(project_id, code, label, class, source, sort)
select p.id, v.code, v.label, v.class, 'default', v.sort
  from public.projects p
  cross join (values
    ('M',   'Match',                 'match',        10),
    ('TM',  'Team meeting',          'present',      20),
    ('PT',  'Physical tests',        'present',      21),
    ('PM',  'Physical measurements', 'present',      22),
    ('*',   'Video analysis',        'present',      23),
    ('GYM', 'Gym session',           'present',      24),
    ('NT',  'National team',         'selection',    30),
    ('BC',  'Bayern camp',           'selection',    31),
    ('I',   'Injured',               'medical',      40),
    ('SI',  'Sick',                  'medical',      41),
    ('JA',  'Justified absence',     'excused',      50),
    ('SE',  'School exam',           'excused',      51),
    ('EP',  'Exam preparation',      'excused',      52),
    ('SM',  'School match',          'excused',      53),
    ('SC',  'School competition',    'excused',      54),
    ('SEV', 'School event',          'excused',      55),
    ('A',   'Absent',                'unexcused',    60),
    ('S',   'Suspended',             'discipline',   70),
    ('X',   'Excluded',              'discipline',   71),
    ('EX',  'Expelled',              'discipline',   72),
    ('NS',  'Not selected',          'not_expected', 80),
    ('NE',  'Not eligible',          'not_expected', 81),
    ('OUT', 'Out of the team',       'not_expected', 82)
  ) v(code, label, class, sort)
 where exists (select 1 from public.teams t where t.project_id = p.id)
on conflict (project_id, code) do nothing;

-- how one cell counts
create or replace function public.attendance_class(p_project uuid, p_code text, p_minutes int) returns text
language sql stable set search_path = public as $$
  select case
    when coalesce(p_minutes, 0) > 0 then 'present'
    when public.attendance_code_key(p_code) is null then null
    when public.attendance_code_key(p_code) ~ '^U\d\d$' then 'other_team'
    else coalesce((select c.class from public.attendance_codes c where c.project_id = p_project and c.code = public.attendance_code_key(p_code)), 'unknown')
  end
$$;

-- a sheet's own legend teaches codes the system has not met; a person's choice is never overwritten
create or replace function public.attendance_codes_learn(p_project uuid, p_legend jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare r jsonb; k text; n int := 0;
begin
  for r in select * from jsonb_array_elements(coalesce(p_legend, '[]'::jsonb)) loop
    k := public.attendance_code_key(r->>'code');
    if k is null or length(k) > 5 or k ~ '^U\d\d$' or nullif(btrim(r->>'label'), '') is null then continue; end if;
    insert into public.attendance_codes(project_id, code, label, class, source, sort)
    values (p_project, k, initcap(left(btrim(r->>'label'), 1)) || substr(btrim(r->>'label'), 2), public.attendance_class_guess(k, r->>'label'), 'legend', 200)
    on conflict (project_id, code) do nothing;
    if found then n := n + 1; end if;
  end loop;
  return n;
end $$;
revoke execute on function public.attendance_codes_learn(uuid, jsonb) from public, anon, authenticated;

do $$ declare src text := pg_get_functiondef('public.talent_apply_presence(uuid,uuid,jsonb)'::regprocedure);
begin
  if position('attendance_codes_learn' in src) = 0 then
    execute replace(src, E'  perform set_config(''pluribus.system'', ''on'', true);\n  for m in select',
                         E'  perform set_config(''pluribus.system'', ''on'', true);\n  perform public.attendance_codes_learn(p_project, p->''legend'');\n  for m in select');
  end if;
end $$;

-- ───────── the season of a squad, one row per player ─────────
drop function if exists public.team_summary(uuid);
create function public.team_summary(p_team uuid)
returns table(player_id uuid, sessions int, attended int, minutes int, matches int, goals int, assists int, yellow int, red int,
              sprint_10m numeric, sprint_20m numeric, weight_kg numeric, height_cm numeric, grade text,
              team_sessions int, with_team int, other_team int, at_match int, selection int, medical int, excused int, unexcused int, discipline int, not_expected int,
              first_day date, last_day date, out_since date)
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
      from public.attendance a join days d on d.id = a.day_id group by a.player_id
  ), lastcell as ( -- the player's most recent cell: "OUT" there means he has left the team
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
  ), played as (
    select mp.player_id, count(*) as matches, coalesce(sum(mp.goals), 0) as goals, coalesce(sum(mp.assists), 0) as assists,
           coalesce(sum(mp.yellow), 0) as yellow, coalesce(sum(mp.red), 0) as red
      from public.match_players mp join public.matches m on m.id = mp.match_id
     where m.team_id = p_team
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
         att.first_day, att.last_day, outs.out_since
    from squad s
    left join att on att.player_id = s.player_id
    left join mins on mins.player_id = s.player_id
    left join outs on outs.player_id = s.player_id
    left join played on played.player_id = s.player_id
    left join body on body.player_id = s.player_id
    left join public.evaluations e on e.player_id = s.player_id and e.season_id = (select season_id from proj)
$$;
grant execute on function public.team_summary(uuid) to authenticated;

-- ───────── one player's season, across every team he trained with ─────────
create or replace function public.player_attendance(p_player uuid, p_season uuid default null)
returns table(season_id uuid, season text, team_id uuid, team text, sessions int, attended int, with_team int, other_team int, at_match int,
              selection int, medical int, excused int, unexcused int, discipline int, not_expected int, minutes int, first_day date, last_day date)
language sql stable set search_path = public as $$
  select t.season_id, s.label, t.id, t.name,
         count(*) filter (where c.class in ('present','other_team','match','medical','excused','unexcused','discipline'))::int,
         count(*) filter (where c.class in ('present','other_team','match'))::int,
         count(*) filter (where c.class = 'present')::int, count(*) filter (where c.class = 'other_team')::int, count(*) filter (where c.class = 'match')::int,
         count(*) filter (where c.class = 'selection')::int, count(*) filter (where c.class = 'medical')::int, count(*) filter (where c.class = 'excused')::int,
         count(*) filter (where c.class = 'unexcused')::int, count(*) filter (where c.class = 'discipline')::int,
         count(*) filter (where c.class in ('not_expected','unknown'))::int,
         coalesce(sum(c.minutes), 0)::int, min(c.day), max(c.day) filter (where c.class <> 'not_expected')
    from (select d.team_id, d.day, coalesce(a.minutes, 0) as minutes, public.attendance_class(t0.project_id, a.code, a.minutes) as class
            from public.attendance a join public.team_days d on d.id = a.day_id join public.teams t0 on t0.id = d.team_id
           where a.player_id = p_player and d.kind = 'training') c
    join public.teams t on t.id = c.team_id join public.seasons s on s.id = t.season_id
   where c.class is not null and (p_season is null or t.season_id = p_season)
   group by t.season_id, s.label, t.id, t.name, t.sort
   order by s.label desc, t.sort
$$;
grant execute on function public.player_attendance(uuid, uuid) to authenticated;

-- ───────── a player whose row ends in "OUT" has left the team ─────────
-- The squad stays "who is in the sheet"; the status says who is still there.
create or replace function public.team_mark_left(p_team uuid) returns int
language plpgsql security definer set search_path = public as $$
declare n int := 0; v_was text := coalesce(current_setting('pluribus.system', true), '');
begin
  perform set_config('pluribus.system', 'on', true);
  with s as (select player_id, out_since from public.team_summary(p_team))
  update public.team_players tp
     set status = case when s.out_since is not null then 'left' when tp.left_on is not null then 'active' else tp.status end,
         left_on = s.out_since
    from s where tp.team_id = p_team and tp.player_id = s.player_id
     and (tp.left_on is distinct from s.out_since or (s.out_since is not null and tp.status <> 'left'));
  get diagnostics n = row_count;
  perform set_config('pluribus.system', v_was, true);
  return n;
end $$;
revoke execute on function public.team_mark_left(uuid) from public, anon, authenticated;

do $$ declare src text := pg_get_functiondef('public.talent_apply_presence(uuid,uuid,jsonb)'::regprocedure);
begin
  if position('team_mark_left' in src) = 0 then
    execute replace(src, E'  return n;\nend', E'  perform public.team_mark_left(p_team);\n  return n;\nend');
  end if;
end $$;

do $$ declare r record; begin
  for r in select id from public.teams loop perform public.team_mark_left(r.id); end loop;
end $$;
