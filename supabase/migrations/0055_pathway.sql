-- 0055 · One child, one record, one pathway: scouting → finals → Tony squad
--
-- What was wrong:
-- 1. A squad row read from a sheet became a new player whenever the scouting record of the same child was spelled
--    differently, so most squad players had no academy and no camp history, and a boy selected at the national final
--    looked as if he never joined.
-- 2. A guest in another team's match sheet ("EGIDE (U20)" in the U17 sheet) became a new empty player on every read.
-- 3. Records the file sync had created and later stopped using stayed behind, empty, still marked "Tony squad".
-- 4. players.pool_status was set once and never revisited ("Tony squad" for boys no longer in any squad), and the
--    Potential pool showed that one value for every season, so it disagreed with Finals.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if;
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

-- ───────── 1 · names: "(U20)" after a name is the team the player came from, not his position ─────────
create or replace function public.talent_parse_name(p_raw text, out o_name text, out o_pos text, out o_year integer)
language plpgsql immutable as $$
declare s text;
begin
  s := trim(coalesce(p_raw, ''));
  select nullif(trim(m[1]), '') into o_pos from regexp_matches(s, '\(([^)]*)\)', 'g') m where m[1] !~* '^\s*U\s*-?\s*\d\d\s*$' limit 1;
  s := regexp_replace(s, '\([^)]*\)', ' ', 'g');
  o_year := nullif(substring(s from '\m(20[0-2]\d|19[89]\d)\M'), '')::int;
  s := regexp_replace(s, '\m(20[0-2]\d|19[89]\d)\M', ' ', 'g');
  o_name := trim(regexp_replace(s, '\s+', ' ', 'g'));
end $$;

-- the team of the same season a guest row names ("… (U20)" in the U17 sheet → this season's U20)
create or replace function public.talent_guest_team(p_raw text, p_team uuid) returns uuid
language sql stable set search_path = public as $$
  select t2.id
    from public.teams t join public.teams t2 on t2.season_id = t.season_id and t2.id <> t.id,
         lateral (select 'U' || (regexp_match(p_raw, '\(\s*U\s*-?\s*(\d\d)\s*\)', 'i'))[1] as g) x
   where t.id = p_team and x.g is not null
     and (upper(coalesce(t2.age_group, '')) = x.g or t2.name ~* ('(^|[^0-9A-Za-z])' || x.g || '([^0-9]|$)'))
   order by t2.sort limit 1
$$;

-- names in a team's files that fit no player: kept so a person can say who it is
create table if not exists public.talent_unmatched (
  project_id uuid not null references public.projects(id) on delete cascade,
  team_id uuid not null references public.teams(id) on delete cascade,
  raw text not null,
  guest_team_id uuid references public.teams(id) on delete set null,
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  primary key (team_id, raw)
);
comment on table public.talent_unmatched is 'A name in a team''s sheets that fits no player (a guest from another team written by first name, for example). Shown in Review until a person links it.';
alter table public.talent_unmatched enable row level security;
drop policy if exists talent_unmatched_read on public.talent_unmatched;
create policy talent_unmatched_read on public.talent_unmatched for select to authenticated using (project_id = (select public.my_project()) and (select public.is_staff()));
grant select on public.talent_unmatched to authenticated;

select pg_temp.patch_fn('public.talent_match_player(uuid,text,uuid)'::regprocedure,
  E'v_n int; v_chain boolean; v_years int4range;\n',
  E'v_n int; v_chain boolean; v_years int4range; v_guest uuid; v_home uuid := p_team; v_ids uuid[];\n');
select pg_temp.patch_fn('public.talent_match_player(uuid,text,uuid)'::regprocedure,
  E'  if p_team is not null then\n    select p.id into v_id from public.team_players tp',
  E'  -- a guest: the row names the team he came from; he is looked for there and never created here\n' ||
  E'  if p_team is not null and p_raw ~* ''\\(\\s*U\\s*-?\\s*\\d\\d\\s*\\)'' then\n' ||
  E'    v_guest := public.talent_guest_team(p_raw, p_team);\n' ||
  E'    if v_guest is not null then p_team := v_guest; v_years := public.talent_team_years(v_guest); end if;\n' ||
  E'  end if;\n' ||
  E'  if p_team is not null then\n    select p.id into v_id from public.team_players tp');
select pg_temp.patch_fn('public.talent_match_player(uuid,text,uuid)'::regprocedure,
  E'  if array_length(parts, 1) = 1 then\n    v_first := initcap(parts[1]); v_last := '''';',
  E'  if v_guest is not null or (v_home is not null and p_raw ~* ''\\(\\s*U\\s*-?\\s*\\d\\d\\s*\\)'') then\n' ||
  E'    insert into public.talent_unmatched(project_id, team_id, raw, guest_team_id) values (p_project, v_home, trim(p_raw), v_guest)\n' ||
  E'    on conflict (team_id, raw) do update set last_seen = now(), guest_team_id = excluded.guest_team_id;\n' ||
  E'    return null;\n' ||
  E'  end if;\n' ||
  E'  -- the same child in the scouting records: one boy with this name who was selected at a national final, and no other → him\n' ||
  E'  if p_team is not null and array_length(parts, 1) > 1 then\n' ||
  E'    select array_agg(p.id) into v_ids from public.players p\n' ||
  E'     where p.project_id = p_project and p.merged_into is null and coalesce(p.name_key, '''') <> ''''\n' ||
  E'       and not exists (select 1 from public.team_players tp where tp.player_id = p.id)\n' ||
  E'       and cardinality(string_to_array(p.name_key, '' '')) >= 2 and public.talent_names_related(tk, string_to_array(p.name_key, '' ''))\n' ||
  E'       and (v_years is null or p.birth_year is null or int4range(p.birth_year, p.birth_year, ''[]'') && v_years)\n' ||
  E'       and exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id join public.seasons cs on cs.id = c.season_id\n' ||
  E'                    where cp.player_id = p.id and c.stage = ''national_final'' and cp.decision = ''selected''\n' ||
  E'                      and cs.label <= (select s.label from public.teams t join public.seasons s on s.id = t.season_id where t.id = p_team));\n' ||
  E'    if cardinality(v_ids) = 1 then\n' ||
  E'      insert into public.player_aliases(project_id, name_key, player_id, source) values (p_project, k, v_ids[1], ''match'') on conflict do nothing;\n' ||
  E'      return v_ids[1];\n' ||
  E'    end if;\n' ||
  E'  end if;\n' ||
  E'  if array_length(parts, 1) = 1 then\n    v_first := initcap(parts[1]); v_last := '''';');

-- ───────── 2 · where a player stands now ─────────
alter table public.players add column if not exists entry_route text check (entry_route in ('scouting', 'before_records', 'trial', 'transfer', 'other'));
alter table public.players add column if not exists entry_note text;
comment on column public.players.entry_route is 'How a Tony squad player came in: scouting (selected at a national final), before_records (in the squads before the scouting records start), trial, transfer, other. Empty = not known yet, asked in Review.';

-- the season the squads are in now: the newest season that has a squad with players
create or replace function public.squads_season(p_project uuid) returns uuid
language sql stable set search_path = public as $$
  select t.season_id from public.teams t join public.seasons s on s.id = t.season_id
   where t.project_id = p_project and exists (select 1 from public.team_players tp where tp.team_id = t.id)
   order by s.label desc limit 1
$$;

create or replace function public.recompute_pool_status(p_player uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_season uuid; v_status text; v_cur text; v_project uuid; v_was text := coalesce(current_setting('pluribus.system', true), '');
begin
  select pool_status, project_id into v_cur, v_project from public.players where id = p_player and merged_into is null;
  if v_cur is null then return; end if;
  if exists (select 1 from public.team_players tp join public.teams t on t.id = tp.team_id
              where tp.player_id = p_player and tp.status <> 'left' and t.season_id = public.squads_season(v_project)) then
    v_status := 'tony_squad';                                   -- in a squad of the running season
  elsif exists (select 1 from public.team_players tp where tp.player_id = p_player) or v_cur in ('tony_squad', 'released') then
    v_status := 'released';                                     -- was a Tony player, is not in a squad now
  else
    select c.season_id into v_season
      from public.camp_participants cp join public.camps c on c.id = cp.camp_id join public.seasons s on s.id = c.season_id
     where cp.player_id = p_player and cp.status <> 'removed'
     order by s.label desc limit 1;
    if v_season is null then
      v_status := 'academy_squad';
    else
      select case
        when bool_or(c.stage = 'national_final' and cp.decision = 'selected') then 'selected'
        when bool_or(c.stage = 'national_final' and cp.decision = 'see_again') then 'see_again'
        when bool_or(c.stage = 'national_final' and cp.decision = 'not_selected') then 'not_selected'
        when bool_or(c.stage = 'national_final') then 'national_final'
        when bool_or(c.stage = 'province_final') then 'province_final'
        when bool_or(cp.status in ('attended','absent') or cp.decision is not null or cp.obs is not null) then 'observed'
        else 'submitted' end
        into v_status
        from public.camp_participants cp join public.camps c on c.id = cp.camp_id
       where cp.player_id = p_player and c.season_id = v_season and cp.status <> 'removed';
    end if;
  end if;
  if v_status is distinct from v_cur then
    perform set_config('pluribus.system', 'on', true);
    update public.players set pool_status = v_status where id = p_player;
    perform set_config('pluribus.system', v_was, true);
  end if;
end $$;

create or replace function public.team_players_pool() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op <> 'INSERT' then perform public.recompute_pool_status(old.player_id); end if;
  if tg_op <> 'DELETE' then perform public.recompute_pool_status(new.player_id); end if;
  return null;
end $$;
drop trigger if exists team_players_pool on public.team_players;
create trigger team_players_pool after insert or delete or update of status, player_id, team_id on public.team_players
  for each row execute function public.team_players_pool();

-- the sheet no longer forces "Tony squad" on everyone it lists (a row that ends in OUT has left)
select pg_temp.patch_fn('public.talent_apply_presence(uuid,uuid,jsonb)'::regprocedure,
  E'    update public.players set pool_status = ''tony_squad'' where id = any(roster) and pool_status <> ''tony_squad'';',
  E'    perform public.recompute_pool_status(x) from unnest(roster) x;');

-- how a squad player came in, where the records already say it
create or replace function public.tony_entry_sweep(p_project uuid) returns int
language plpgsql security definer set search_path = public as $$
declare n int := 0; m int; v_first text; v_was text := coalesce(current_setting('pluribus.system', true), '');
begin
  perform set_config('pluribus.system', 'on', true);
  update public.players p set entry_route = 'scouting'
   where p.project_id = p_project and p.merged_into is null and p.entry_route is null
     and exists (select 1 from public.team_players tp where tp.player_id = p.id)
     and exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id
                  where cp.player_id = p.id and c.stage = 'national_final' and cp.decision = 'selected');
  get diagnostics n = row_count;
  -- the first season the system has squads for: those boys came in before the scouting records start
  select min(s.label) into v_first from public.teams t join public.seasons s on s.id = t.season_id
   where t.project_id = p_project and exists (select 1 from public.team_players tp where tp.team_id = t.id);
  update public.players p set entry_route = 'before_records'
   where p.project_id = p_project and p.merged_into is null and p.entry_route is null
     and exists (select 1 from public.team_players tp join public.teams t on t.id = tp.team_id join public.seasons s on s.id = t.season_id
                  where tp.player_id = p.id and s.label = v_first);
  get diagnostics m = row_count;
  perform set_config('pluribus.system', v_was, true);
  return n + m;
end $$;
revoke execute on function public.tony_entry_sweep(uuid) from public, anon, authenticated;

-- ───────── 3 · records the sync made and no longer uses ─────────
create or replace function public.tony_prune_ghosts(p_project uuid) returns int
language plpgsql security definer set search_path = public as $$
declare r record; g record; n int := 0; v_used boolean; v_was text := coalesce(current_setting('pluribus.system', true), '');
begin
  perform set_config('pluribus.system', 'on', true);
  for g in select p.id from public.players p
            where p.project_id = p_project and p.merged_into is null and p.academy_id is null and p.created_by is null
              and p.staff_notes = 'Added from the Tony team files in the Talent folder'
              and p.created_at < now() - interval '10 minutes'
              and not exists (select 1 from public.players c where c.merged_into = p.id) loop
    v_used := false;
    for r in select c.conrelid::regclass as tbl, a.attname as col
               from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
              where c.contype = 'f' and c.confrelid = 'public.players'::regclass
                and c.conrelid not in ('public.players'::regclass, 'public.player_aliases'::regclass) loop
      execute format('select exists (select 1 from %s where %I = $1)', r.tbl, r.col) into v_used using g.id;
      exit when v_used;
    end loop;
    if not v_used then
      delete from public.player_aliases where player_id = g.id;
      delete from public.players where id = g.id;
      n := n + 1;
    end if;
  end loop;
  perform set_config('pluribus.system', v_was, true);
  return n;
end $$;
revoke execute on function public.tony_prune_ghosts(uuid) from public, anon, authenticated;

-- ───────── 4 · squad records and scouting records of the same child ─────────
-- candidates: a scouting record (camps, no squad) whose name is a form of the squad player's name and whose age fits
create or replace function public.tony_scouting_candidates(p_project uuid)
returns table(squad_player uuid, scouting_player uuid, selected boolean, top_stage text, top_season text, same_year boolean)
language sql stable security definer set search_path = public as $$
  with sq as (
    select p.id, string_to_array(p.name_key, ' ') tk, public.talent_player_years(p.id) yrs,
           (select min(s.label) from public.team_players tp join public.teams t on t.id = tp.team_id join public.seasons s on s.id = t.season_id where tp.player_id = p.id) first_season
      from public.players p
     where p.project_id = p_project and p.merged_into is null and coalesce(p.name_key, '') <> ''
       and exists (select 1 from public.team_players tp where tp.player_id = p.id)
       and not exists (select 1 from public.camp_participants cp where cp.player_id = p.id)
  ), sc as (
    select p.id, string_to_array(p.name_key, ' ') tk, p.birth_year
      from public.players p
     where p.project_id = p_project and p.merged_into is null and coalesce(p.name_key, '') <> ''
       and not exists (select 1 from public.team_players tp where tp.player_id = p.id)
       and exists (select 1 from public.camp_participants cp where cp.player_id = p.id and cp.status <> 'removed')
  )
  select sq.id, sc.id,
         exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id join public.seasons s on s.id = c.season_id
                  where cp.player_id = sc.id and c.stage = 'national_final' and cp.decision = 'selected' and s.label <= sq.first_season),
         x.stage, x.label,
         sc.birth_year is not null and sq.yrs is not null and lower(sq.yrs) = sc.birth_year and upper(sq.yrs) = sc.birth_year + 1
    from sq join sc on sq.tk && sc.tk
     and cardinality(sq.tk) >= 2 and cardinality(sc.tk) >= 2 and public.talent_names_related(sq.tk, sc.tk)
     and (sq.yrs is null or sc.birth_year is null or int4range(sc.birth_year - 1, sc.birth_year + 1, '[]') && sq.yrs)
    left join lateral (select c.stage, s.label from public.camp_participants cp join public.camps c on c.id = cp.camp_id join public.seasons s on s.id = c.season_id
                        where cp.player_id = sc.id and cp.status <> 'removed'
                        order by (c.stage = 'national_final') desc, (c.stage = 'province_final') desc, s.label desc limit 1) x on true
$$;
revoke execute on function public.tony_scouting_candidates(uuid) from public, anon;

-- joined on their own: the one candidate who was selected at a national final before the boy's first squad season
create or replace function public.tony_link_scouting(p_project uuid) returns int
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select c.squad_player, (array_agg(c.scouting_player))[1] as scouting_player
             from public.tony_scouting_candidates(p_project) c where c.selected
            group by c.squad_player having count(*) = 1 loop
    -- the scouting record is kept (academy, year of birth, the coach's link); the squad rows move to it
    if not exists (select 1 from public.tony_scouting_candidates(p_project) c2 where c2.scouting_player = r.scouting_player and c2.selected and c2.squad_player <> r.squad_player) then
      perform public.merge_players_core(r.scouting_player, r.squad_player);
      perform public.recompute_pool_status(r.scouting_player);
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
revoke execute on function public.tony_link_scouting(uuid) from public, anon, authenticated;

-- after every read of the files: tidy the pathway
create or replace function public.pathway_sweep(p_project uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_linked int; v_ghosts int; v_entry int; r record;
begin
  v_linked := public.tony_link_scouting(p_project);
  v_ghosts := public.tony_prune_ghosts(p_project);
  for r in select p.id from public.players p
            where p.project_id = p_project and p.merged_into is null
              and (p.pool_status in ('tony_squad', 'released', 'selected') or exists (select 1 from public.team_players tp where tp.player_id = p.id)) loop
    perform public.recompute_pool_status(r.id);
  end loop;
  v_entry := public.tony_entry_sweep(p_project);
  return jsonb_build_object('linked', v_linked, 'ghosts', v_ghosts, 'entry', v_entry);
end $$;
revoke execute on function public.pathway_sweep(uuid) from public, anon, authenticated;

do $$ declare src text := pg_get_functiondef('public.link_talent_content(uuid)'::regprocedure); v_new text;
begin
  if position('pathway_sweep' in src) = 0 then
    -- before the function's last "return": the sweep
    v_new := regexp_replace(src, E'(\\n\\s*return[^;]*;\\s*\\nend\\s*\\$function\\$\\s*)$', E'\n  perform public.pathway_sweep(p_project);\\1');
    if v_new = src then raise exception 'link_talent_content: the place for the pathway sweep was not found'; end if;
    execute v_new;
  end if;
end $$;

-- ───────── 5 · the season's scouting, as the season saw it ─────────
-- Every player of a season's camps with his place IN THAT SEASON (not his place today), so the Potential pool,
-- Finals and the funnel count the same boys the same way.
create or replace function public.season_players(p_season uuid) returns setof public.players
language sql stable set search_path = public as $$
  with x as (
    select cp.player_id,
           bool_or(c.stage = 'national_final' and cp.decision = 'selected') nat_sel,
           bool_or(c.stage = 'national_final' and cp.decision = 'see_again') nat_again,
           bool_or(c.stage = 'national_final' and cp.decision = 'not_selected') nat_not,
           bool_or(c.stage = 'national_final') nat,
           bool_or(c.stage = 'province_final') prov,
           bool_or(cp.status in ('attended','absent') or cp.decision is not null or cp.obs is not null) seen
      from public.camp_participants cp join public.camps c on c.id = cp.camp_id
     where c.season_id = p_season and cp.status <> 'removed'
     group by cp.player_id
  )
  select r.*
    from public.players p join x on x.player_id = p.id
   cross join lateral jsonb_populate_record(p, jsonb_build_object('pool_status', case
            when exists (select 1 from public.team_players tp join public.teams t on t.id = tp.team_id where tp.player_id = p.id and t.season_id = p_season) then 'tony_squad'
            when x.nat_sel then 'selected' when x.nat_again then 'see_again' when x.nat_not then 'not_selected'
            when x.nat then 'national_final' when x.prov then 'province_final' when x.seen then 'observed' else 'submitted' end)) r
   where p.merged_into is null
$$;

create or replace function public.season_overview(p_season uuid) returns jsonb
language sql stable set search_path = public as $$
  with me as (select s.id, s.label, s.project_id from public.seasons s where s.id = p_season),
  cur as (
    select cp.player_id,
           bool_or(c.stage = 'national_final' and cp.decision = 'selected') nat_sel
      from public.camp_participants cp join public.camps c on c.id = cp.camp_id join public.players p on p.id = cp.player_id
     where c.season_id = p_season and cp.status <> 'removed' and p.merged_into is null
     group by cp.player_id
  ), prev as (
    select cp.player_id, max(s.label) last_label,
           bool_or(c.stage = 'national_final') nat, bool_or(c.stage = 'province_final') prov,
           bool_or(c.stage = 'national_final' and cp.decision = 'selected') nat_sel
      from public.camp_participants cp join public.camps c on c.id = cp.camp_id join public.seasons s on s.id = c.season_id
     where s.label < (select label from me) and s.project_id = (select project_id from me) and cp.status <> 'removed'
       and cp.player_id in (select player_id from cur)
     group by cp.player_id
  )
  select jsonb_build_object(
    'players', (select count(*) from cur),
    'new', (select count(*) from cur where player_id not in (select player_id from prev)),
    'returning', (select count(*) from prev),
    'returning_reached_province', (select count(*) from prev where prov and not nat),
    'returning_reached_national', (select count(*) from prev where nat),
    'returning_district_only', (select count(*) from prev where not prov and not nat),
    'has_earlier_season', exists (select 1 from public.camps c join public.seasons s on s.id = c.season_id where s.label < (select label from me) and s.project_id = (select project_id from me)),
    'selected', (select count(*) from cur where nat_sel),
    'selected_in_squad', (select count(*) from cur where nat_sel and exists (select 1 from public.team_players tp join public.teams t on t.id = tp.team_id where tp.player_id = cur.player_id and t.season_id = p_season)),
    'academies', (select count(distinct p.academy_id) from cur join public.players p on p.id = cur.player_id where p.academy_id is not null)
  )
$$;
grant execute on function public.season_overview(uuid) to authenticated;

-- once: link, tidy, and bring every status up to date
do $$ declare r record; begin
  for r in select distinct project_id from public.teams loop perform public.pathway_sweep(r.project_id); end loop;
end $$;
