-- 0041 · The score of a match is read from its report
--
-- From season 2026-2027 the Match Control sheets name a match by its date only; the result is written in the
-- match report (a PDF): GAME, VENUE, DATE / HOUR, HALF TIME, FINAL SCORE. The sync now reads that header.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

alter table public.matches add column if not exists ht_for int;
alter table public.matches add column if not exists ht_against int;
alter table public.matches add column if not exists kickoff time;
alter table public.matches add column if not exists venue_name text;

-- a match report is a file the sync reads
select pg_temp.patch_fn('public.talent_content_kind(text, text)'::regprocedure,
  E'    when p_ext not in (''xlsx'',''xlsm'') then null\n',
  E'    when p_ext = ''pdf'' then case when p_path ~ ''^Season \\d{4}-\\d{4}/[^/]+/'' and p_path ~* ''MATCH REPORT[^/]*$'' then ''matchreport'' end\n' ||
  E'    when p_ext not in (''xlsx'',''xlsm'') then null\n');

create or replace function public.talent_apply_matchreport(p_file uuid, p jsonb) returns integer
language plpgsql security definer set search_path = public as $$
declare v_mid uuid; v_project uuid; v_kick time;
begin
  select id into v_mid from public.matches where report_file_id = p_file limit 1;
  if v_mid is null then -- the report arrived in this run: link it to its match first
    select project_id into v_project from public.talent_files where id = p_file;
    perform public.link_talent_content(v_project);
    select id into v_mid from public.matches where report_file_id = p_file limit 1;
  end if;
  if v_mid is null then return 0; end if;
  begin v_kick := nullif(p->>'kickoff', '')::time; exception when others then v_kick := null; end;
  update public.matches set
    goals_for = coalesce(nullif(p->>'goals_for', '')::int, goals_for),
    goals_against = coalesce(nullif(p->>'goals_against', '')::int, goals_against),
    ht_for = coalesce(nullif(p->>'ht_for', '')::int, ht_for),
    ht_against = coalesce(nullif(p->>'ht_against', '')::int, ht_against),
    kickoff = coalesce(v_kick, kickoff),
    venue_name = coalesce(nullif(p->>'venue_name', ''), venue_name),
    -- the report names the home side first
    venue = coalesce(venue, case p->>'tony_first' when 'true' then 'home' when 'false' then 'away' end)
   where id = v_mid;
  return case when nullif(p->>'goals_for', '') is not null then 1 else 0 end;
end $$;
revoke execute on function public.talent_apply_matchreport(uuid, jsonb) from public, anon, authenticated;

select pg_temp.patch_fn('public.talent_apply(uuid, text, jsonb)'::regprocedure,
  E'    when ''weekreport'' then public.talent_apply_weekreport(f.project_id, p_file, p)\n',
  E'    when ''weekreport'' then public.talent_apply_weekreport(f.project_id, p_file, p)\n    when ''matchreport'' then public.talent_apply_matchreport(p_file, p)\n');

-- Camps are read by staff; a coach gets his camps from the coach portal's own functions, never the whole table
drop policy if exists camps_read on public.camps;
create policy camps_read on public.camps for select to authenticated using ((select public.is_staff()));

-- ───────── Names that fit more than one player: a person decides, once ─────────
-- "This is a different boy" is remembered, so the record is neither joined nor asked about again.
alter table public.players add column if not exists identity_checked_at timestamptz;

select pg_temp.patch_fn('public.tony_identity_graph(uuid)'::regprocedure,
  E'where p.project_id = p_project and p.merged_into is null and coalesce(p.name_key, '''') <> ''''\n',
  E'where p.project_id = p_project and p.merged_into is null and coalesce(p.name_key, '''') <> '''' and p.identity_checked_at is null\n');

drop function if exists public.tony_identity_open(uuid);
create or replace function public.tony_identity_open()
returns table (player_id uuid, name text, teams text, candidates jsonb)
language sql stable security definer set search_path = public as $$
  with g as materialized (select * from public.tony_identity_graph(public.my_project()) where public.is_staff()),
  team_of as (
    select tp.player_id, string_agg(t.name || ' ' || s.label, ' · ' order by s.label) teams
      from public.team_players tp join public.teams t on t.id = tp.team_id join public.seasons s on s.id = t.season_id group by tp.player_id)
  select g.x, g.x_name, (select teams from team_of where team_of.player_id = g.x),
         -- the players it could be: full names only (another lone first name is not an answer)
         coalesce(jsonb_agg(distinct jsonb_build_object('id', g.y, 'name', g.y_name, 'teams', (select teams from team_of where team_of.player_id = g.y)))
                    filter (where position(' ' in g.y_name) > 0), '[]'::jsonb)
    from g where g.x_unsure
   group by g.x, g.x_name
   order by g.x_name
$$;
revoke execute on function public.tony_identity_open() from public, anon;
grant execute on function public.tony_identity_open() to authenticated;

create or replace function public.tony_identity_keep(p_player uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.can('players', 2) then raise exception 'Not allowed'; end if;
  perform set_config('pluribus.system', 'on', true);
  update public.players set identity_checked_at = now() where id = p_player and project_id = public.my_project();
  if not found then raise exception 'Player not found'; end if;
end $$;
revoke execute on function public.tony_identity_keep(uuid) from public, anon;
grant execute on function public.tony_identity_keep(uuid) to authenticated;
