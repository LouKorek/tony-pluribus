-- 0039 · Row policies ask "who is calling?" once per query, not once per row
--
-- Every row policy called helpers such as is_staff(), can('squads', 2), my_project() or auth.uid() directly.
-- Postgres runs a directly called helper again for each row it checks; each call reads the caller's profile.
-- A squad summary touches thousands of attendance rows, so it spent seconds asking the same question.
-- Wrapped in a scalar sub-select the helper is evaluated once per statement (an "InitPlan") and reused.
-- The rules themselves do not change: same helpers, same arguments, same combinations.

do $$
declare
  r record;
  q text;
  w text;
  n int := 0;
  -- helpers that take no row value: their answer is the same for every row of one statement
  c_plain constant text := '(?<!SELECT )(?<!\.)(?:public\.)?\m(my_project|my_academy|is_owner|is_admin|is_staff|is_active_user|can_edit|current_role_name)\(\)';
  c_uid   constant text := '(?<!SELECT )\mauth\.uid\(\)';
  c_can   constant text := '(?<!SELECT )(?<!\.)(?:public\.)?\mcan\(''([^'']+)''::text, (\d+)\)';
begin
  for r in select schemaname, tablename, policyname, qual, with_check
             from pg_policies where schemaname in ('public', 'storage') loop
    q := r.qual; w := r.with_check;
    if q is not null then
      q := regexp_replace(q, c_plain, '(select public.\1())', 'g');
      q := regexp_replace(q, c_uid, '(select auth.uid())', 'g');
      q := regexp_replace(q, c_can, '(select public.can(''\1'', \2))', 'g');
    end if;
    if w is not null then
      w := regexp_replace(w, c_plain, '(select public.\1())', 'g');
      w := regexp_replace(w, c_uid, '(select auth.uid())', 'g');
      w := regexp_replace(w, c_can, '(select public.can(''\1'', \2))', 'g');
    end if;
    if q is distinct from r.qual or w is distinct from r.with_check then
      execute format('alter policy %I on %I.%I%s%s', r.policyname, r.schemaname, r.tablename,
                     case when q is not null then ' using (' || q || ')' else '' end,
                     case when w is not null then ' with check (' || w || ')' else '' end);
      n := n + 1;
    end if;
  end loop;
  raise notice '0039: % policies now evaluate the caller once per query', n;
end $$;

-- Lookups the football screens make all the time
create index if not exists matches_team on public.matches(team_id, played_on);
create index if not exists measurements_team on public.measurements(team_id, metric, taken_on);
create index if not exists evaluations_season on public.evaluations(season_id);

-- ───────── Season summary of a squad, in one pass ─────────
-- Same columns and the same meaning as before; each table is read once for the whole squad
-- instead of thirteen separate look-ups per player.
create or replace function public.team_summary(p_team uuid)
returns table (player_id uuid, sessions int, attended int, minutes int, matches int, goals int, assists int, yellow int, red int,
               sprint_10m numeric, sprint_20m numeric, weight_kg numeric, height_cm numeric, grade text)
language sql stable security invoker set search_path = public as $$
  with squad as (
    select tp.player_id from public.team_players tp where tp.team_id = p_team
  ), days as (
    select d.id, d.kind from public.team_days d where d.team_id = p_team
  ), att as (
    select a.player_id,
           count(*) filter (where d.kind = 'training' and coalesce(a.minutes, 0) > 0) as attended,
           coalesce(sum(a.minutes), 0) as minutes
      from public.attendance a join days d on d.id = a.day_id
     group by a.player_id
  ), played as (
    select mp.player_id, count(*) as matches, coalesce(sum(mp.goals), 0) as goals, coalesce(sum(mp.assists), 0) as assists,
           coalesce(sum(mp.yellow), 0) as yellow, coalesce(sum(mp.red), 0) as red
      from public.match_players mp join public.matches m on m.id = mp.match_id
     where m.team_id = p_team
     group by mp.player_id
  ), latest as (
    select distinct on (x.player_id, x.metric) x.player_id, x.metric, x.value
      from public.measurements x join squad s on s.player_id = x.player_id
     where x.metric in ('sprint_10m', 'sprint_20m', 'weight_kg', 'height_cm')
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
         (select count(*) from days where kind = 'training')::int,
         coalesce(att.attended, 0)::int, coalesce(att.minutes, 0)::int,
         coalesce(played.matches, 0)::int, coalesce(played.goals, 0)::int, coalesce(played.assists, 0)::int,
         coalesce(played.yellow, 0)::int, coalesce(played.red, 0)::int,
         body.sprint_10m, body.sprint_20m, body.weight_kg, body.height_cm,
         e.grade
    from squad s
    left join att on att.player_id = s.player_id
    left join played on played.player_id = s.player_id
    left join body on body.player_id = s.player_id
    left join public.evaluations e on e.player_id = s.player_id
                                  and e.season_id = (select t.season_id from public.teams t where t.id = p_team)
$$;
grant execute on function public.team_summary(uuid) to authenticated;
