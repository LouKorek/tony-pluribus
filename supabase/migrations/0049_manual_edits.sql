-- 0049 · What a person changes on a Teams screen stays, and is marked when it differs from the sheet
--
-- Until now a team read from its sheets was a mirror: the next reading of the sheet replaced whatever was typed on
-- the screen. Decision of 28.11.2026: an edit made in the system wins. The sheet keeps being read (the system does not
-- write into the Excel files), so for every value a person changed the system remembers two things: what the person
-- set, and what the sheet says. The sheet is applied first, the person's change on top, and the screen marks the value
-- while the two differ. When the sheet catches up, the mark and the memory go.

create table if not exists public.manual_edits (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  team_id uuid references public.teams(id) on delete cascade,
  entity text not null check (entity in ('attendance','team_day','team_player','measurement','match','match_player','evaluation')),
  key jsonb not null,            -- the row, by what it is (not by a row id the next reading may replace)
  value jsonb,                   -- what the person set; null: removed here
  fields text[],                 -- which of the fields the person changed
  file_value jsonb,              -- what the sheet says; null: the sheet has no such row
  stale boolean not null default false, -- the sheet was read after the edit: the edit has to be put back on top
  edited_by uuid references public.profiles(id) on delete set null,
  edited_at timestamptz not null default now(),
  unique (entity, key)
);
create index if not exists manual_edits_team on public.manual_edits(team_id, entity);
create index if not exists manual_edits_project on public.manual_edits(project_id) where stale;
alter table public.manual_edits enable row level security;
drop policy if exists manual_edits_read on public.manual_edits;
create policy manual_edits_read on public.manual_edits for select to authenticated
  using ((select public.is_staff()) and project_id = (select public.my_project()));

-- the fields of a row that carry a value a person can change
create or replace function public.edit_val(p_entity text, r jsonb) returns jsonb language sql immutable as $$
  select case when r is null then null else case p_entity
    when 'attendance' then jsonb_build_object('minutes', r->'minutes', 'code', r->'code')
    when 'team_day' then jsonb_build_object('kind', r->'kind', 'minutes', r->'minutes', 'label', r->'label')
    when 'team_player' then jsonb_build_object('position', r->'position', 'shirt', r->'shirt', 'status', r->'status')
    when 'measurement' then jsonb_build_object('value', r->'value')
    when 'match' then jsonb_build_object('number', r->'number', 'played_on', r->'played_on', 'competition', r->'competition', 'opponent', r->'opponent',
                                         'venue', r->'venue', 'goals_for', r->'goals_for', 'goals_against', r->'goals_against')
    when 'match_player' then jsonb_build_object('goals', r->'goals', 'assists', r->'assists', 'yellow', r->'yellow', 'red', r->'red', 'minutes', r->'minutes', 'started', r->'started')
    when 'evaluation' then jsonb_build_object('grade', r->'grade', 'potential', r->'potential', 'performance', r->'performance', 'summary', r->'summary')
  end end
$$;

-- every write to a team table passes here: a person's write is remembered, the sheet's write updates "what the sheet says"
create or replace function public.edits_capture() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_entity text; r jsonb; v_team uuid; v_project uuid; v_key jsonb; v_new jsonb; v_old jsonb; v_person boolean; e public.manual_edits; v_fields text[]; k text;
begin
  if coalesce(current_setting('pluribus.reapply', true), '') = 'on' then return null; end if;
  v_person := auth.uid() is not null and coalesce(current_setting('pluribus.system', true), '') <> 'on';
  if not v_person and coalesce(current_setting('pluribus.has_edits', true), '') = 'no' then return null; end if;
  r := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
  v_entity := case tg_table_name when 'team_days' then 'team_day' when 'team_players' then 'team_player' when 'measurements' then 'measurement'
                when 'matches' then 'match' when 'match_players' then 'match_player' when 'evaluations' then 'evaluation' else tg_table_name end;
  if v_entity = 'attendance' then
    select d.team_id, jsonb_build_object('team', d.team_id, 'day', d.day, 'seq', d.seq, 'player', r->>'player_id') into v_team, v_key from public.team_days d where d.id = (r->>'day_id')::uuid;
  elsif v_entity = 'team_day' then
    v_team := (r->>'team_id')::uuid; v_key := jsonb_build_object('team', v_team, 'day', r->>'day', 'seq', (r->>'seq')::int);
  elsif v_entity = 'team_player' then
    v_team := (r->>'team_id')::uuid; v_key := jsonb_build_object('team', v_team, 'player', r->>'player_id');
  elsif v_entity = 'measurement' then
    v_team := (r->>'team_id')::uuid; v_key := jsonb_build_object('team', v_team, 'player', r->>'player_id', 'metric', r->>'metric', 'taken_on', r->>'taken_on');
  elsif v_entity = 'match' then
    v_team := (r->>'team_id')::uuid; v_key := jsonb_build_object('match', r->>'id', 'team', v_team);
  elsif v_entity = 'match_player' then
    select m.team_id into v_team from public.matches m where m.id = (r->>'match_id')::uuid;
    v_key := jsonb_build_object('match', r->>'match_id', 'player', r->>'player_id');
  else -- evaluation
    v_key := jsonb_build_object('player', r->>'player_id', 'season', r->>'season_id');
    select p.project_id into v_project from public.players p where p.id = (r->>'player_id')::uuid;
  end if;
  if v_key is null then return null; end if;
  if v_entity <> 'evaluation' then
    -- only a team that is read from its sheets has a sheet to differ from
    select t.project_id into v_project from public.teams t where t.id = v_team and t.folder is not null;
  end if;
  if v_project is null then return null; end if;
  v_new := case when tg_op <> 'DELETE' then public.edit_val(v_entity, to_jsonb(new)) end;
  v_old := case when tg_op <> 'INSERT' then public.edit_val(v_entity, to_jsonb(old)) end;
  select * into e from public.manual_edits x where x.entity = v_entity and x.key = v_key;

  if not v_person then -- the sheet (or the system for it) wrote the row: that is what the sheet says now
    if e.id is null and v_entity = 'match' and tg_op = 'INSERT' then
      -- a match the reading made again under a new id: the edit of the match it replaces follows it
      select x.* into e from public.manual_edits x
       where x.entity = 'match' and x.team_id = v_team and x.file_value is not null and x.file_value->>'competition' = r->>'competition'
         and not exists (select 1 from public.matches m where m.id = (x.key->>'match')::uuid)
         and case when x.file_value->>'number' is not null then x.file_value->>'number' = r->>'number'
                  else r->>'number' is null and x.file_value->>'played_on' = r->>'played_on' and x.file_value->>'opponent' = r->>'opponent' end
       limit 1;
      if e.id is not null then
        update public.manual_edits set key = jsonb_set(key, '{match}', to_jsonb(r->>'id')) where entity = 'match_player' and key->>'match' = e.key->>'match';
        update public.manual_edits set key = v_key where id = e.id;
      end if;
    end if;
    if tg_op = 'DELETE' then
      -- the rows under it go with it and cannot say where they were
      if v_entity = 'team_day' then
        update public.manual_edits set file_value = null, stale = true
         where entity = 'attendance' and team_id = v_team and key->>'day' = r->>'day' and key->>'seq' = (r->>'seq')::int::text;
      elsif v_entity = 'match' then
        update public.manual_edits set file_value = null, stale = true where entity = 'match_player' and key->>'match' = r->>'id';
      end if;
    end if;
    if e.id is not null then
      -- a match that goes keeps what the sheet said of it, so the edit can follow the match if the reading makes it again
      -- and a row the reading only touched says something new only in the fields the reading changed
      update public.manual_edits set stale = true,
             file_value = case when tg_op = 'DELETE' then case when v_entity = 'match' then file_value end
                               when tg_op = 'UPDATE' and file_value is not null
                                 then file_value || coalesce((select jsonb_object_agg(j.key, j.value) from jsonb_each(v_new) j where j.value is distinct from v_old->j.key), '{}'::jsonb)
                               else v_new end
       where id = e.id;
    end if;
    return null;
  end if;

  if tg_op = 'UPDATE' and v_new = v_old then return null; end if; -- nothing a person can change was changed
  if e.id is null then
    -- the first change: what was there until now is what the sheet says
    select array_agg(j.key) into v_fields from jsonb_each(coalesce(v_new, '{}'::jsonb)) j where v_old is null or j.value is distinct from v_old->j.key;
    insert into public.manual_edits(project_id, team_id, entity, key, value, fields, file_value, edited_by)
    values (v_project, v_team, v_entity, v_key, v_new, v_fields, v_old, auth.uid());
    return null;
  end if;
  -- changed again: the fields changed this time join the ones changed before; a field set back to what the sheet says leaves
  v_fields := coalesce(e.fields, '{}');
  if v_new is not null then
    for k in select j.key from jsonb_each(v_new) j where v_old is null or j.value is distinct from v_old->j.key loop
      if not (k = any(v_fields)) then v_fields := array_append(v_fields, k); end if;
    end loop;
    if e.file_value is not null then
      select coalesce(array_agg(f), '{}') into v_fields from unnest(v_fields) f where v_new->f is distinct from e.file_value->f;
    end if;
  end if;
  if (v_new is null and e.file_value is null) or (v_new is not null and e.file_value is not null and cardinality(v_fields) = 0) then
    delete from public.manual_edits where id = e.id; -- back to what the sheet says
  else
    update public.manual_edits set value = v_new, fields = case when v_new is null then null else v_fields end, stale = false, edited_by = auth.uid(), edited_at = now() where id = e.id;
  end if;
  return null;
end $$;

do $$ declare t text; begin
  foreach t in array array['attendance','team_days','team_players','measurements','matches','match_players','evaluations'] loop
    execute format('drop trigger if exists %I on public.%I', t || '_edits', t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.edits_capture()', t || '_edits', t);
  end loop;
end $$;

drop trigger if exists team_days_edits_gone on public.team_days;
drop function if exists public.edits_day_gone();

-- write a value to its row (v null: the row goes)
drop function if exists public.manual_edit_write(text, jsonb, jsonb);
create or replace function public.manual_edit_write(p_entity text, p_key jsonb, v jsonb, p_create boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_day uuid;
begin
  if p_entity = 'team_player' then
    if v is null then delete from public.team_players where team_id = (p_key->>'team')::uuid and player_id = (p_key->>'player')::uuid;
    else insert into public.team_players(team_id, player_id, position, shirt, status)
         values ((p_key->>'team')::uuid, (p_key->>'player')::uuid, v->>'position', (v->>'shirt')::int, coalesce(v->>'status', 'active'))
         on conflict (team_id, player_id) do update set position = excluded.position, shirt = excluded.shirt, status = excluded.status;
    end if;
  elsif p_entity = 'team_day' then
    if v is null then delete from public.team_days where team_id = (p_key->>'team')::uuid and day = (p_key->>'day')::date and seq = (p_key->>'seq')::int;
    else insert into public.team_days(team_id, day, seq, kind, minutes, label)
         values ((p_key->>'team')::uuid, (p_key->>'day')::date, (p_key->>'seq')::int, coalesce(v->>'kind', 'training'), (v->>'minutes')::int, v->>'label')
         on conflict (team_id, day, seq) do update set kind = excluded.kind, minutes = excluded.minutes, label = excluded.label;
    end if;
  elsif p_entity = 'attendance' then
    select id into v_day from public.team_days where team_id = (p_key->>'team')::uuid and day = (p_key->>'day')::date and seq = (p_key->>'seq')::int;
    if v_day is null then return; end if;
    if v is null then delete from public.attendance where day_id = v_day and player_id = (p_key->>'player')::uuid;
    else insert into public.attendance(day_id, player_id, minutes, code) values (v_day, (p_key->>'player')::uuid, (v->>'minutes')::int, v->>'code')
         on conflict (day_id, player_id) do update set minutes = excluded.minutes, code = excluded.code;
    end if;
  elsif p_entity = 'measurement' then
    delete from public.measurements where team_id = (p_key->>'team')::uuid and player_id = (p_key->>'player')::uuid and metric = p_key->>'metric'
       and taken_on is not distinct from (p_key->>'taken_on')::date;
    if v is not null and v->>'value' is not null then
      insert into public.measurements(team_id, player_id, metric, taken_on, value)
      values ((p_key->>'team')::uuid, (p_key->>'player')::uuid, p_key->>'metric', (p_key->>'taken_on')::date, (v->>'value')::numeric);
    end if;
  elsif p_entity = 'match' then
    if v is null then delete from public.matches where id = (p_key->>'match')::uuid;
    else update public.matches set number = (v->>'number')::int, played_on = (v->>'played_on')::date, competition = coalesce(v->>'competition', competition),
                opponent = coalesce(v->>'opponent', opponent), venue = v->>'venue', goals_for = (v->>'goals_for')::int, goals_against = (v->>'goals_against')::int
          where id = (p_key->>'match')::uuid;
         if not found and p_create and p_key->>'team' is not null then -- a match a person added, which the reading of the sheet removed
           insert into public.matches(id, team_id, number, played_on, competition, opponent, venue, goals_for, goals_against)
           values ((p_key->>'match')::uuid, (p_key->>'team')::uuid, (v->>'number')::int, (v->>'played_on')::date, coalesce(v->>'competition', 'Friendly'), coalesce(v->>'opponent', '?'),
                   v->>'venue', (v->>'goals_for')::int, (v->>'goals_against')::int);
         end if;
    end if;
  elsif p_entity = 'match_player' then
    if not exists (select 1 from public.matches where id = (p_key->>'match')::uuid) then return; end if;
    if v is null then delete from public.match_players where match_id = (p_key->>'match')::uuid and player_id = (p_key->>'player')::uuid;
    else insert into public.match_players(match_id, player_id, goals, assists, yellow, red, minutes, started)
         values ((p_key->>'match')::uuid, (p_key->>'player')::uuid, coalesce((v->>'goals')::int, 0), coalesce((v->>'assists')::int, 0), coalesce((v->>'yellow')::int, 0), coalesce((v->>'red')::int, 0), (v->>'minutes')::int, (v->>'started')::boolean)
         on conflict (match_id, player_id) do update set goals = excluded.goals, assists = excluded.assists, yellow = excluded.yellow, red = excluded.red, minutes = excluded.minutes, started = excluded.started;
    end if;
  elsif p_entity = 'evaluation' then
    if v is null then delete from public.evaluations where player_id = (p_key->>'player')::uuid and season_id = (p_key->>'season')::uuid;
    else insert into public.evaluations(player_id, season_id, grade, potential, performance, summary)
         values ((p_key->>'player')::uuid, (p_key->>'season')::uuid, v->>'grade', (v->>'potential')::int, (v->>'performance')::int, v->>'summary')
         on conflict (player_id, season_id) do update set grade = excluded.grade, potential = excluded.potential, performance = excluded.performance, summary = excluded.summary;
    end if;
  end if;
end $$;
revoke execute on function public.manual_edit_write(text, jsonb, jsonb, boolean) from public, anon, authenticated;

-- after the sheets were read: every edit the reading wrote over goes back on top
create or replace function public.manual_edits_reapply(p_project uuid) returns integer
language plpgsql security definer set search_path = public as $$
declare e public.manual_edits; v jsonb; n int := 0;
begin
  perform set_config('pluribus.reapply', 'on', true);
  for e in select * from public.manual_edits x where x.project_id = p_project and x.stale
            order by case x.entity when 'team_player' then 1 when 'team_day' then 2 when 'match' then 3 else 4 end, x.edited_at loop
    if e.entity in ('match', 'match_player') and e.file_value is not null and not exists (select 1 from public.matches m where m.id = (e.key->>'match')::uuid) then
      update public.manual_edits set stale = false where id = e.id; continue; -- its match is not there now; the edit waits for it
    end if;
    if (e.value is null and e.file_value is null)
       or (e.value is not null and e.file_value is not null and not exists (select 1 from unnest(coalesce(e.fields, '{}')) f where e.value->f is distinct from e.file_value->f)) then
      delete from public.manual_edits where id = e.id; -- the sheet now says the same
      continue;
    end if;
    -- the sheet's row, with the fields the person changed
    v := case when e.value is null then null
              when e.file_value is null then e.value
              else e.file_value || coalesce((select jsonb_object_agg(f, e.value->f) from unnest(coalesce(e.fields, '{}')) f), '{}'::jsonb) end;
    perform public.manual_edit_write(e.entity, e.key, v, e.file_value is null);
    update public.manual_edits set stale = false, value = v where id = e.id;
    n := n + 1;
  end loop;
  perform set_config('pluribus.reapply', 'off', true);
  return n;
end $$;
revoke execute on function public.manual_edits_reapply(uuid) from public, anon, authenticated;

-- "Use the sheet's value": the edit is dropped and the row says what the sheet says
create or replace function public.manual_edit_revert(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare e public.manual_edits;
begin
  select * into e from public.manual_edits where id = p_id and project_id = public.my_project();
  if e.id is null then raise exception 'Not found'; end if;
  if not public.can(case e.entity when 'attendance' then 'attendance' when 'team_day' then 'attendance' when 'team_player' then 'squads' when 'measurement' then 'physical'
                      when 'evaluation' then 'evaluations' else 'matches' end, 2) then raise exception 'Not allowed'; end if;
  perform set_config('pluribus.reapply', 'on', true);
  perform public.manual_edit_write(e.entity, e.key, e.file_value);
  delete from public.manual_edits where id = e.id;
  perform set_config('pluribus.reapply', 'off', true);
end $$;
revoke execute on function public.manual_edit_revert(uuid) from public, anon;
grant execute on function public.manual_edit_revert(uuid) to authenticated;

-- the sheets are read: first note whether anything was edited at all (nothing edited: the triggers cost nothing), then put the edits back
create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

select pg_temp.patch_fn('public.talent_apply(uuid, text, jsonb)'::regprocedure,
  E'  v_team := public.talent_team_for(f.path);\n',
  E'  v_team := public.talent_team_for(f.path);\n' ||
  E'  perform set_config(''pluribus.has_edits'', case when exists (select 1 from public.manual_edits x where x.project_id = f.project_id) then ''yes'' else ''no'' end, true);\n');
select pg_temp.patch_fn('public.talent_apply(uuid, text, jsonb)'::regprocedure,
  E'    else 0 end;\n',
  E'    else 0 end;\n  if current_setting(''pluribus.has_edits'', true) = ''yes'' then perform public.manual_edits_reapply(f.project_id); end if;\n');

-- the linking step also writes to matches: edits it wrote over go back too; and one leftover call is removed
do $$ declare src text := pg_get_functiondef('public.link_talent_content(uuid)'::regprocedure);
  dup constant text := E'  end if;\n  perform public.tony_identity_merge(p_project);\n  return jsonb_build_object(';
begin
  if position(dup in src) > 0 then execute replace(src, dup, E'  end if;\n  return jsonb_build_object('); end if;
end $$;
select pg_temp.patch_fn('public.link_talent_content(uuid)'::regprocedure,
  E'  end if;\n  return jsonb_build_object(''plans'', n_plans,',
  E'  end if;\n  if exists (select 1 from public.manual_edits x where x.project_id = p_project and x.stale) then perform public.manual_edits_reapply(p_project); end if;\n  return jsonb_build_object(''plans'', n_plans,');
