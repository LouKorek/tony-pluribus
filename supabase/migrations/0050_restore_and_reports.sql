-- 0050 · Putting back what was removed here, the Word report's own name, a reminder for missing reports,
--        and the sheet's column finding the right match by its number
--
-- 1. A row removed on a screen (a match, a day, a squad player) can be put back whole: the edit keeps the row as it was.
-- 2. A Word report whose GAME line names another opponent than its file and folder ("vs Motards FC 03-11-2024", written
--    over a copy of the day before) is matched by either name.
-- 3. A sheet column with a number takes the match of that number that has a report (or the same opponent) first.
--    An older reading had left rows with the same number; the column adopted one of them, so it was never cleaned.
-- 4. Staff are reminded when a match of the current season has no report three days after it was played.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

-- ───────── 1 · what was removed here is kept, so it can be put back ─────────
alter table public.manual_edits add column if not exists removed jsonb; -- { row, children } of a row a person removed

-- the rows under a match or a day go with it before the edit is written: note them first
create or replace function public.edits_before_delete() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_id text := to_jsonb(old)->>'id';
begin
  if auth.uid() is null or coalesce(current_setting('pluribus.system', true), '') = 'on' or coalesce(current_setting('pluribus.reapply', true), '') = 'on' then return old; end if;
  perform set_config('pluribus.rm_' || replace(v_id, '-', ''),
    coalesce(case tg_table_name
      when 'matches' then (select jsonb_agg(to_jsonb(c)) from public.match_players c where c.match_id = v_id::uuid)
      else (select jsonb_agg(to_jsonb(c)) from public.attendance c where c.day_id = v_id::uuid) end, '[]'::jsonb)::text, true);
  return old;
end $$;
drop trigger if exists matches_edits_before on public.matches;
create trigger matches_edits_before before delete on public.matches for each row execute function public.edits_before_delete();
drop trigger if exists team_days_edits_before on public.team_days;
create trigger team_days_edits_before before delete on public.team_days for each row execute function public.edits_before_delete();

select pg_temp.patch_fn('public.edits_capture()'::regprocedure,
  E'v_fields text[]; k text;\n',
  E'v_fields text[]; k text; v_removed jsonb;\n');
select pg_temp.patch_fn('public.edits_capture()'::regprocedure,
  E'  select * into e from public.manual_edits x where x.entity = v_entity and x.key = v_key;\n',
  E'  select * into e from public.manual_edits x where x.entity = v_entity and x.key = v_key;\n' ||
  E'  if tg_op = ''DELETE'' and v_person then -- the row as it was, with the rows that went with it\n' ||
  E'    v_removed := jsonb_build_object(''row'', to_jsonb(old), ''children'',\n' ||
  E'      coalesce(nullif(current_setting(''pluribus.rm_'' || replace(coalesce(r->>''id'', ''none''), ''-'', ''''), true), '''')::jsonb, ''[]''::jsonb));\n' ||
  E'  end if;\n');
select pg_temp.patch_fn('public.edits_capture()'::regprocedure,
  E'    insert into public.manual_edits(project_id, team_id, entity, key, value, fields, file_value, edited_by)\n    values (v_project, v_team, v_entity, v_key, v_new, v_fields, v_old, auth.uid());',
  E'    insert into public.manual_edits(project_id, team_id, entity, key, value, fields, file_value, edited_by, removed)\n    values (v_project, v_team, v_entity, v_key, v_new, v_fields, v_old, auth.uid(), v_removed);');
select pg_temp.patch_fn('public.edits_capture()'::regprocedure,
  E'stale = false, edited_by = auth.uid(), edited_at = now() where id = e.id;',
  E'stale = false, edited_by = auth.uid(), edited_at = now(), removed = v_removed where id = e.id;');

create or replace function public.manual_edit_revert(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare e public.manual_edits; v_day uuid;
begin
  select * into e from public.manual_edits where id = p_id and project_id = public.my_project();
  if e.id is null then raise exception 'Not found'; end if;
  if not public.can(case e.entity when 'attendance' then 'attendance' when 'team_day' then 'attendance' when 'team_player' then 'squads' when 'measurement' then 'physical'
                      when 'evaluation' then 'evaluations' else 'matches' end, 2) then raise exception 'Not allowed'; end if;
  perform set_config('pluribus.reapply', 'on', true);
  if e.value is null and e.removed is not null and e.entity = 'match' then
    insert into public.matches select * from jsonb_populate_record(null::public.matches, e.removed->'row') on conflict do nothing;
    insert into public.match_players select x.* from jsonb_array_elements(coalesce(e.removed->'children', '[]'::jsonb)) c, jsonb_populate_record(null::public.match_players, c) x
     where exists (select 1 from public.players p where p.id = x.player_id) and exists (select 1 from public.matches m where m.id = x.match_id) on conflict do nothing;
  elsif e.value is null and e.removed is not null and e.entity = 'team_day' then
    insert into public.team_days select * from jsonb_populate_record(null::public.team_days, e.removed->'row') on conflict do nothing;
    select id into v_day from public.team_days where team_id = (e.key->>'team')::uuid and day = (e.key->>'day')::date and seq = (e.key->>'seq')::int;
    insert into public.attendance(day_id, player_id, minutes, code)
    select v_day, (c->>'player_id')::uuid, (c->>'minutes')::int, c->>'code' from jsonb_array_elements(coalesce(e.removed->'children', '[]'::jsonb)) c
     where v_day is not null and exists (select 1 from public.players p where p.id = (c->>'player_id')::uuid) on conflict do nothing;
  elsif e.value is null and e.removed is not null and e.entity = 'team_player' then
    insert into public.team_players select * from jsonb_populate_record(null::public.team_players, e.removed->'row') on conflict do nothing;
  elsif e.value is null and e.removed is not null and e.entity = 'evaluation' then
    insert into public.evaluations select * from jsonb_populate_record(null::public.evaluations, e.removed->'row') on conflict do nothing;
  else
    perform public.manual_edit_write(e.entity, e.key, e.file_value);
  end if;
  delete from public.manual_edits where id = e.id;
  perform set_config('pluribus.reapply', 'off', true);
end $$;
revoke execute on function public.manual_edit_revert(uuid) from public, anon;
grant execute on function public.manual_edit_revert(uuid) to authenticated;

-- ───────── 2 · the Word report's file and folder also name the opponent ─────────
alter table public.match_docs add column if not exists name_opponent text;
update public.match_docs d set name_opponent = coalesce(
    nullif(trim(both ' -' from substring(f.path from '(?i)/vs\.?\s+([^/]+?)\s*-?\s*\d{1,2}-\d{1,2}-\d{4}/[^/]*$')), ''),
    nullif(trim(both ' -' from regexp_replace(regexp_replace(f.name, '\.docx?$', '', 'i'), '(?i)^.*MATCH REPORT\s*-?\s*|\s*-?\s*\d{1,2}[A-Za-z]{3}\d{2,4}\s*$', '', 'g')), ''))
  from public.talent_files f where f.id = d.file_id and d.name_opponent is null;

do $$ declare src text := pg_get_functiondef('public.talent_align_matchdocs(uuid)'::regprocedure);
begin
  if position('d.name_opponent' in src) = 0 then
    execute replace(src, 'public.talent_same_opponent(m.opponent, d.opponent)',
                         '(public.talent_same_opponent(m.opponent, d.opponent) or public.talent_same_opponent(m.opponent, d.name_opponent))');
  end if;
end $$;

select pg_temp.patch_fn('public.talent_apply_matchreport(uuid, jsonb)'::regprocedure,
  E'    perform public.talent_align_matchdocs(v_team);\n',
  E'    update public.match_docs set name_opponent = coalesce(\n' ||
  E'        nullif(trim(both '' -'' from substring(f.path from ''(?i)/vs\\.?\\s+([^/]+?)\\s*-?\\s*\\d{1,2}-\\d{1,2}-\\d{4}/[^/]*$'')), ''''),\n' ||
  E'        (public.talent_report_info(f.name)).o_opponent) where file_id = p_file;\n' ||
  E'    perform public.talent_align_matchdocs(v_team);\n');

-- ───────── 3 · a numbered column takes the match of that number that is really it ─────────
select pg_temp.patch_fn('public.talent_apply_matchstats(uuid, uuid, jsonb)'::regprocedure,
  E'      select id into mid from public.matches where team_id = p_team and number = (m->>''number'')::int and competition = v_comp and not (id = any(ids)) limit 1;',
  E'      select c.id into mid from public.matches c where c.team_id = p_team and c.number = (m->>''number'')::int and c.competition = v_comp and not (c.id = any(ids))\n' ||
  E'       order by (c.report_file_id is not null) desc, public.talent_same_opponent(c.opponent, m->>''opponent'') desc, c.created_at desc limit 1;');

-- ───────── 4 · a reminder when a match has no report ─────────
insert into public.notification_types(code, audience, category, label, description, default_in_app, default_push, group_window, sort)
values ('match.report_missing', '{owner,admin,staff}', 'staff', 'Match report missing',
        'A match of the current season has no report in the Talent folder three days after it was played. The score comes from the report.', true, false, '1 day', 83)
on conflict (code) do nothing;

select pg_temp.patch_fn('public.notifications_daily()'::regprocedure,
  E'  -- housekeeping: read notifications older than 90 days go\n',
  E'  -- staff: a match of the current season with no report in the Talent folder, three days after it was played and then every Monday for a month\n' ||
  E'  for r in select t.project_id, t.id as team_id, t.name, count(*) n, min(m.played_on) d\n' ||
  E'             from public.matches m join public.teams t on t.id = m.team_id join public.seasons s on s.id = t.season_id\n' ||
  E'            where t.folder is not null and s.is_current_operational and m.report_file_id is null and m.played_on is not null\n' ||
  E'              and (m.played_on = v_today - 3 or (extract(isodow from v_today) = 1 and m.played_on between v_today - 30 and v_today - 4))\n' ||
  E'            group by t.project_id, t.id, t.name loop\n' ||
  E'    perform public.notify_staff(''match.report_missing'', r.project_id, null,\n' ||
  E'      r.name || '': '' || case when r.n > 1 then r.n || '' match reports are missing'' else ''a match report is missing'' end,\n' ||
  E'      ''Played '' || to_char(r.d, ''DD Mon'') || case when r.n > 1 then '' and later'' else '''' end || ''. The score and the half time come from the report: add it to the team''''s Report folder in Talent.'',\n' ||
  E'      ''/matches'', jsonb_build_object(''team_id'', r.team_id), ''noreport:'' || r.team_id || '':'' || v_today);\n' ||
  E'  end loop;\n' ||
  E'  -- housekeeping: read notifications older than 90 days go\n');

-- once: the sheets of matches are read again with the number rule, and every team's Word reports are matched again
update public.talent_content set parsed_modified_at = null where kind = 'matchstats';
do $$ declare r record; begin
  for r in select distinct team_id from public.match_docs loop perform public.talent_align_matchdocs(r.team_id); end loop;
end $$;
