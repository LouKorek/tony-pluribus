-- 0040 · One player is one row, files are re-read when they change, and the rules that guard both
--
--  1. Scope checks cost nothing for people who see every team and province
--  2. Player identity: accents, nicknames and short forms no longer create a second player; merges move everything and stick
--  3. Talent files: a file that changes is read again, however many times it was read before
--  4. Imports never wipe data because a file came in empty; the squad summary speaks about this team only
--  5. Coach portal and notifications: safety rules found in the audit
--  6. Personal documents are hidden wherever they sit in the folder

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

-- ═════════ 1. Scope checks ═════════
-- in_my_teams(x) and in_my_regions(x) read the caller's profile for every row. Most people have no scope
-- (they see all teams and provinces): one question per query answers that, and the per-row check is skipped.
create or replace function public.all_teams_mine() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select role in ('owner','admin') or team_ids = '{}' from public.profiles where id = auth.uid()), false)
$$;
create or replace function public.all_regions_mine() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select role in ('owner','admin') or region_ids = '{}' from public.profiles where id = auth.uid()), false)
$$;
revoke execute on function public.all_teams_mine(), public.all_regions_mine() from public, anon;
grant execute on function public.all_teams_mine(), public.all_regions_mine() to authenticated;

create or replace function pg_temp.guard_calls(e text, fname text, guard text) returns text language plpgsql as $$
declare pos int := 1; at int; i int; depth int; ch text; seg text; out text := ''; rest text := e;
begin
  if e is null then return null; end if;
  loop
    at := strpos(rest, fname || '(');
    exit when at = 0;
    -- the end of this call: the bracket that closes the one after the name
    i := at + length(fname); depth := 0;
    loop
      ch := substr(rest, i, 1);
      exit when ch = '';
      if ch = '(' then depth := depth + 1; elsif ch = ')' then depth := depth - 1; exit when depth = 0; end if;
      i := i + 1;
    end loop;
    seg := substr(rest, at, i - at + 1);
    if (out || left(rest, at - 1)) ~ (guard || '(\(\))?( AS ' || guard || ')?\)\s+OR\s+(public\.)?$') then
      out := out || left(rest, at - 1) || seg;                                   -- already guarded
    else
      out := out || regexp_replace(left(rest, at - 1), 'public\.$', '') || '((select public.' || guard || '()) OR public.' || seg || ')';
    end if;
    rest := substr(rest, i + 1);
  end loop;
  return out || rest;
end $$;

do $$
declare r record; q text; w text; n int := 0;
begin
  for r in select schemaname, tablename, policyname, qual, with_check from pg_policies
            where schemaname = 'public' and (coalesce(qual, '') || coalesce(with_check, '')) ~ 'in_my_(teams|regions)\(' loop
    q := pg_temp.guard_calls(pg_temp.guard_calls(r.qual, 'in_my_teams', 'all_teams_mine'), 'in_my_regions', 'all_regions_mine');
    w := pg_temp.guard_calls(pg_temp.guard_calls(r.with_check, 'in_my_teams', 'all_teams_mine'), 'in_my_regions', 'all_regions_mine');
    if q is distinct from r.qual or w is distinct from r.with_check then
      execute format('alter policy %I on %I.%I%s%s', r.policyname, r.schemaname, r.tablename,
                     case when q is not null then ' using (' || q || ')' else '' end,
                     case when w is not null then ' with check (' || w || ')' else '' end);
      n := n + 1;
    end if;
  end loop;
  raise notice '0040: % scope policies skip the per-row check for unscoped users', n;
end $$;

-- ═════════ 2. Player identity ═════════
-- 2a. Names compare without accents: "Mbappé" and "MBAPPE" are the same word (the letter used to be dropped: "mbapp")
create or replace function public.talent_norm(p text) returns text
language sql immutable as $$
  select string_agg(t, ' ' order by t)
    from regexp_split_to_table(
           lower(regexp_replace(
             translate(coalesce(p, ''),
               'ÀÁÂÃÄÅàáâãäåÇçÈÉÊËèéêëÌÍÎÏìíîïÑñÒÓÔÕÖØòóôõöøÙÚÛÜùúûüÝýÿŠšŽž',
               'AAAAAAaaaaaaCcEEEEeeeeIIIIiiiiNnOOOOOOooooooUUUUuuuuYyySsZz'),
             '[^a-zA-Z ]', ' ', 'g')), '\s+') t
   where length(t) > 1
$$;

do $$ begin
  perform set_config('pluribus.system', 'on', true);
  update public.players set name_key = public.talent_norm(coalesce(first_name, '') || ' ' || coalesce(last_name, ''))
   where name_key is distinct from public.talent_norm(coalesce(first_name, '') || ' ' || coalesce(last_name, ''));
end $$;

-- 2b. Other ways the files write a player's name. A merge leaves the old spelling here, so the next
--     reading of a file finds the kept player instead of creating the duplicate again.
create table if not exists public.player_aliases (
  project_id uuid not null references public.projects(id) on delete cascade,
  name_key text not null,
  player_id uuid not null references public.players(id) on delete cascade,
  source text not null default 'merge' check (source in ('merge','match','staff')),
  created_at timestamptz not null default now(),
  primary key (project_id, name_key)
);
create index if not exists player_aliases_player on public.player_aliases(player_id);
alter table public.player_aliases enable row level security;
drop policy if exists player_aliases_read on public.player_aliases;
create policy player_aliases_read on public.player_aliases for select to authenticated
  using ((select public.is_staff()) and project_id = (select public.my_project()));
-- written only by merge_players and the file matching (both run as the database owner)
revoke insert, update, delete on public.player_aliases from anon, authenticated;

-- 2c. When are two spellings forms of one name, and can two records be the same boy at all?
create extension if not exists fuzzystrmatch with schema extensions;

-- every word of the shorter spelling is a word of the longer one (one letter of difference is a typing slip: Ntwari / Ntwali)
create or replace function public.talent_tokens_within(a text[], b text[]) returns boolean
language sql immutable set search_path = public, extensions as $$
  -- a slip of one letter counts in a name of two words or more; a single word may only be cut short (Cedric / Cedrick)
  select cardinality(a) > 0 and cardinality(a) <= cardinality(b)
     and not exists (select 1 from unnest(a) x where not exists (
           select 1 from unnest(b) y where y = x or (least(length(x), length(y)) >= 5 and levenshtein(x, y) <= 1
                                                      and (cardinality(a) >= 2 or x like y || '%' or y like x || '%'))))
$$;
create or replace function public.talent_names_related(a text[], b text[]) returns boolean
language sql immutable set search_path = public, extensions as $$
  select public.talent_tokens_within(a, b) or public.talent_tokens_within(b, a)
$$;

-- the birth years a team can hold: a U13 of season 2026-2027 is born 2013-2017, a "U20-U17" of 2024-2025 2004-2011
create or replace function public.talent_team_years(p_team uuid) returns int4range
language sql stable set search_path = public as $$
  select case when u.hi is null then null else int4range(right(s.label, 4)::int - u.hi - 1, right(s.label, 4)::int - u.lo + 4, '[]') end
    from public.teams t join public.seasons s on s.id = t.season_id,
         lateral (select max(m[1]::int) hi, min(m[1]::int) lo from regexp_matches(t.name || ' ' || coalesce(t.age_group, ''), 'U\s*-?(\d{2})', 'g') m) u
   where t.id = p_team
$$;
-- the birth years a player can have: his own when it is known, otherwise what his teams allow
create or replace function public.talent_player_years(p_player uuid) returns int4range
language sql stable set search_path = public as $$
  select coalesce((select int4range(p.birth_year, p.birth_year, '[]') from public.players p where p.id = p_player and p.birth_year is not null),
                  (select int4range(max(lower(y)), min(upper(y))) from (select public.talent_team_years(tp.team_id) y from public.team_players tp where tp.player_id = p_player) z
                    where y is not null having max(lower(y)) < min(upper(y))))
$$;

-- every spelling a record is known by: its own name and the aliases the files and merges gave it
create or replace function public.talent_player_keys(p_player uuid) returns text[]
language sql stable set search_path = public as $$
  select array(select p.name_key from public.players p where p.id = p_player and coalesce(p.name_key, '') <> ''
               union select a.name_key from public.player_aliases a where a.player_id = p_player)
$$;
-- is this spelling a form of one of them?
create or replace function public.talent_key_fits(p_tokens text[], p_keys text[]) returns boolean
language sql immutable set search_path = public as $$
  select exists (select 1 from unnest(p_keys) f where public.talent_names_related(p_tokens, string_to_array(f, ' ')))
$$;

-- 2d. Which player a name in a file means.
--   1. the same name in this team   2. a spelling recorded as an alias   3. the same full name in the project
--   4. another form of exactly one Tony player ("Mbappe" / "Dushime Jean Claude" / "Dushime Jean Claude Mbappé"):
--      never a player that another row of the same file also fits, never one whose age cannot fit this team
--   5. otherwise a new player
create or replace function public.talent_match_player(p_project uuid, p_raw text, p_team uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare n record; v_id uuid; v_first text; v_last text; parts text[]; k text; tk text[]; v_n int; v_chain boolean; v_years int4range;
        file_keys text[] := array_remove(string_to_array(coalesce(current_setting('pluribus.file_keys', true), ''), '|'), '');
begin
  select * into n from public.talent_parse_name(p_raw);
  if n.o_name is null or n.o_name = '' then return null; end if;
  k := public.talent_norm(n.o_name);
  if k is null or k = '' then return null; end if;
  parts := regexp_split_to_array(n.o_name, '\s+');
  tk := string_to_array(k, ' ');
  v_years := case when n.o_year is not null then int4range(n.o_year, n.o_year, '[]') when p_team is not null then public.talent_team_years(p_team) end;
  if p_team is not null then
    select p.id into v_id from public.team_players tp join public.players p on p.id = tp.player_id
     where tp.team_id = p_team and p.merged_into is null and p.name_key = k limit 1;
    if v_id is not null then return v_id; end if;
  end if;
  select a.player_id into v_id from public.player_aliases a join public.players p on p.id = a.player_id
   where a.project_id = p_project and a.name_key = k and p.merged_into is null
     and (v_years is null or public.talent_player_years(p.id) is null or public.talent_player_years(p.id) && v_years);
  if v_id is not null then return v_id; end if;
  if array_length(parts, 1) > 1 then
    select p.id into v_id from public.players p
     where p.project_id = p_project and p.merged_into is null and p.name_key = k
       and (v_years is null or public.talent_player_years(p.id) is null or public.talent_player_years(p.id) && v_years)
     order by (p.pool_status = 'tony_squad') desc, (p.source = 'import') desc, p.created_at desc limit 1;
    if v_id is not null then return v_id; end if;
  end if;
  -- another form of one Tony player
  with cand as (
    select p.id, string_to_array(p.name_key, ' ') ctk,
           (p_team is not null and exists (select 1 from public.team_players tp where tp.player_id = p.id and tp.team_id = p_team)) here,
           (select count(*) from public.attendance a where a.player_id = p.id)::int w
      from public.players p
     where p.project_id = p_project and p.merged_into is null and coalesce(p.name_key, '') <> '' and p.name_key <> k
       and exists (select 1 from public.team_players tp where tp.player_id = p.id)
       and public.talent_key_fits(tk, public.talent_player_keys(p.id))
       and (v_years is null or public.talent_player_years(p.id) is null or public.talent_player_years(p.id) && v_years)
       -- another row of this file is that player (or could be): this row is someone else
       and not exists (select 1 from unnest(file_keys) fk where fk <> k and public.talent_key_fits(string_to_array(fk, ' '), public.talent_player_keys(p.id)))
  ), pick as ( -- exactly one of them in this team: he is the one
    select * from cand c where c.here or (select count(*) from cand x where x.here) <> 1
  )
  select count(*),
         -- several records that are forms of one another, or that all sit inside this fuller name, are one boy written twice (the merge joins them)
         not exists (select 1 from pick x, pick y where x.id < y.id and not public.talent_names_related(x.ctk, y.ctk)
                       and not (public.talent_tokens_within(x.ctk, tk) and public.talent_tokens_within(y.ctk, tk)
                                and not exists (select 1 from public.team_players p1 join public.team_players p2 on p2.team_id = p1.team_id where p1.player_id = x.id and p2.player_id = y.id))),
         (select c.id from pick c order by c.here desc, (cardinality(c.ctk) >= 2) desc, c.w desc, cardinality(c.ctk) desc, c.id limit 1)
    into v_n, v_chain, v_id from pick;
  if v_n = 1 or (v_n > 1 and v_chain) then
    insert into public.player_aliases(project_id, name_key, player_id, source) values (p_project, k, v_id, 'match') on conflict do nothing;
    -- a record that only had a first name takes the full name the files now give
    if array_length(parts, 1) > 1 then
      perform set_config('pluribus.system', 'on', true);
      update public.players set last_name = initcap(parts[1]), first_name = initcap(array_to_string(parts[2:], ' '))
       where id = v_id and source = 'import' and position(' ' in trim(coalesce(last_name, '') || ' ' || coalesce(first_name, ''))) = 0;
    end if;
    return v_id;
  end if;
  if array_length(parts, 1) = 1 then
    v_first := initcap(parts[1]); v_last := '';
  else
    v_last := initcap(parts[1]); v_first := initcap(array_to_string(parts[2:], ' '));
  end if;
  perform set_config('pluribus.system', 'on', true);
  insert into public.players(project_id, first_name, last_name, birth_year, positions, source, pool_status, staff_notes)
  values (p_project, v_first, v_last, n.o_year, n.o_pos, 'import', 'tony_squad', 'Added from the Tony team files in the Talent folder')
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function public.talent_match_player(uuid, text, uuid) from public, anon, authenticated;

-- 2e. Merging two rows of the same player moves everything he has, fills the gaps of the kept row,
--     and records the dropped spelling as an alias.
create or replace function public.merge_players_core(p_keep uuid, p_drop uuid) returns void
language plpgsql security definer set search_path = public as $$
declare k public.players; d public.players; r record; row_id tid;
begin
  if p_keep = p_drop then raise exception 'Choose two different players'; end if;
  select * into k from public.players where id = p_keep;
  select * into d from public.players where id = p_drop;
  if k.id is null or d.id is null then raise exception 'Player not found'; end if;
  if k.merged_into is not null then raise exception 'The player to keep was already merged into another one'; end if;
  perform set_config('pluribus.system', 'on', true);
  -- an evaluation of the same season: keep the kept player's, fill what it lacks
  update public.evaluations e set grade = coalesce(e.grade, x.grade), potential = coalesce(e.potential, x.potential), performance = coalesce(e.performance, x.performance),
         summary = coalesce(e.summary, x.summary), report_file_id = coalesce(e.report_file_id, x.report_file_id)
    from public.evaluations x where e.player_id = p_keep and x.player_id = p_drop and x.season_id = e.season_id;
  update public.team_players e set position = coalesce(e.position, x.position), slot = coalesce(e.slot, x.slot), shirt = coalesce(e.shirt, x.shirt)
    from public.team_players x where e.player_id = p_keep and x.player_id = p_drop and x.team_id = e.team_id;
  -- every table that points at a player: move the rows; where the kept player already has that row, the duplicate goes
  for r in select c.conrelid::regclass as tbl, a.attname as col
             from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
            where c.contype = 'f' and c.confrelid = 'public.players'::regclass and c.conrelid <> 'public.players'::regclass
              and c.conrelid <> 'public.player_aliases'::regclass loop
    for row_id in execute format('select ctid from %s where %I = $1', r.tbl, r.col) using p_drop loop
      begin
        execute format('update %s set %I = $1 where ctid = $2', r.tbl, r.col) using p_keep, row_id;
      exception when unique_violation then
        execute format('delete from %s where ctid = $1', r.tbl) using row_id;
      end;
    end loop;
  end loop;
  update public.players set merged_into = p_keep where merged_into = p_drop;
  update public.players set
    birth_date = coalesce(k.birth_date, d.birth_date),
    birth_year = coalesce(k.birth_year, d.birth_year),
    academy_id = coalesce(k.academy_id, d.academy_id),
    district_id = coalesce(k.district_id, d.district_id),
    positions = coalesce(k.positions, d.positions),
    preferred_foot = coalesce(k.preferred_foot, d.preferred_foot),
    guardian_name = coalesce(k.guardian_name, d.guardian_name),
    guardian_phone = coalesce(k.guardian_phone, d.guardian_phone),
    guardian_consent = k.guardian_consent or d.guardian_consent,
    photo_file_id = coalesce(k.photo_file_id, d.photo_file_id),
    photo_path = coalesce(k.photo_path, d.photo_path),
    height_cm = coalesce(k.height_cm, d.height_cm), weight_kg = coalesce(k.weight_kg, d.weight_kg), measured_on = coalesce(k.measured_on, d.measured_on),
    school = coalesce(k.school, d.school), sector = coalesce(k.sector, d.sector), joined_year = coalesce(k.joined_year, d.joined_year),
    shirt_no = coalesce(k.shirt_no, d.shirt_no),
    age_status = case when 'verified' in (k.age_status, d.age_status) then 'verified' when 'doubtful' in (k.age_status, d.age_status) then 'doubtful' else 'declared' end,
    coach_notes = nullif(concat_ws(E'\n', k.coach_notes, d.coach_notes), ''),
    staff_notes = nullif(concat_ws(E'\n', k.staff_notes, case when d.staff_notes is distinct from k.staff_notes then d.staff_notes end), '')
   where id = p_keep;
  -- the dropped spelling, and every spelling that already pointed at it, now mean the kept player
  update public.player_aliases set player_id = p_keep where player_id = p_drop;
  if coalesce(d.name_key, '') <> '' and d.name_key is distinct from k.name_key then
    insert into public.player_aliases(project_id, name_key, player_id, source) values (d.project_id, d.name_key, p_keep, 'merge')
    on conflict (project_id, name_key) do update set player_id = excluded.player_id;
  end if;
  update public.players set merged_into = p_keep, archived_at = now() where id = p_drop;
  perform public.recompute_pool_status(p_keep);
end $$;
revoke execute on function public.merge_players_core(uuid, uuid) from public, anon, authenticated;

create or replace function public.merge_players(p_keep uuid, p_drop uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.can('players', 2) then raise exception 'Not allowed'; end if;
  if not exists (select 1 from public.players where id in (p_keep, p_drop) and project_id = public.my_project() having count(*) = 2) then raise exception 'Player not found'; end if;
  perform public.merge_players_core(p_keep, p_drop);
end $$;
revoke execute on function public.merge_players(uuid, uuid) from public, anon;
grant execute on function public.merge_players(uuid, uuid) to authenticated;

-- 2f. The Tony players that are one boy under several spellings.
--     Two records are the same player when their names are forms of one another, they were never in the same
--     squad, their ages can agree — and nobody else fits: a record whose name fits two players who are not
--     each other ("Cedrick" beside Iradukunda Cedrick and Ngaboyishema Cedrick) is left for a person to decide.
create or replace function public.tony_identity_graph(p_project uuid)
returns table (x uuid, y uuid, x_name text, y_name text, x_tokens int, x_weight int, x_unsure boolean)
language sql stable security definer set search_path = public as $$
  with tony as materialized (
    select p.id, string_to_array(p.name_key, ' ') tk, public.talent_player_keys(p.id) keys, public.talent_player_years(p.id) yrs,
           trim(coalesce(p.last_name, '') || ' ' || coalesce(p.first_name, '')) nm,
           ((select count(*) from public.attendance a where a.player_id = p.id) + (select count(*) from public.match_players m where m.player_id = p.id) * 5)::int as weight
      from public.players p
     where p.project_id = p_project and p.merged_into is null and coalesce(p.name_key, '') <> ''
       and (exists (select 1 from public.team_players tp where tp.player_id = p.id) or exists (select 1 from public.evaluations e where e.player_id = p.id)
            or exists (select 1 from public.measurements m where m.player_id = p.id) or exists (select 1 from public.match_players m where m.player_id = p.id))
  ), ok as materialized ( -- two records that could be one boy: never in the same squad, ages that can agree
    select a.id x, b.id y,
           exists (select 1 from unnest(a.keys) fa where public.talent_key_fits(string_to_array(fa, ' '), b.keys)) related,
           exists (select 1 from unnest(b.keys) fb, unnest(a.keys) fa where public.talent_tokens_within(string_to_array(fb, ' '), string_to_array(fa, ' '))) y_in_x
      from tony a join tony b on a.id <> b.id
       and (a.yrs is null or b.yrs is null or a.yrs && b.yrs)
       and not exists (select 1 from public.team_players p1 join public.team_players p2 on p2.team_id = p1.team_id where p1.player_id = a.id and p2.player_id = b.id)
  ), rel as materialized (
    select o.x, o.y, o.y_in_x from ok o where o.related
  ), unsure1 as ( -- fits two records that are not each other; two shorter forms that both sit inside a full name do not clash
    select distinct r1.x id from rel r1 join rel r2 on r2.x = r1.x and r2.y > r1.y
     where not exists (select 1 from rel r3 where r3.x = r1.y and r3.y = r2.y)
       and not (r1.y_in_x and r2.y_in_x and exists (select 1 from ok o where o.x = r1.y and o.y = r2.y))
  ), lone as materialized ( -- a first name alone that fits several boys says nothing about any of them
    select u.id from unsure1 u join tony t on t.id = u.id where cardinality(t.tk) = 1
  ), rel2 as materialized (
    select r.* from rel r where r.x not in (select id from lone) and r.y not in (select id from lone)
  ), unsure as (
    select id from lone
    union
    select distinct r1.x from rel2 r1 join rel2 r2 on r2.x = r1.x and r2.y > r1.y
     where not exists (select 1 from rel2 r3 where r3.x = r1.y and r3.y = r2.y)
       and not (r1.y_in_x and r2.y_in_x and exists (select 1 from ok o where o.x = r1.y and o.y = r2.y))
  )
  select r.x, r.y, a.nm, b.nm, cardinality(a.tk), a.weight, r.x in (select id from unsure)
    from rel r join tony a on a.id = r.x join tony b on b.id = r.y
$$;
revoke execute on function public.tony_identity_graph(uuid) from public, anon, authenticated;

create or replace function public.tony_identity_pairs(p_project uuid)
returns table (keep_id uuid, drop_id uuid, keep_name text, drop_name text)
language sql stable security definer set search_path = public as $$
  with recursive g as materialized (
    select * from public.tony_identity_graph(p_project)
  ), good as (
    select g.x, g.y from g where not g.x_unsure and not exists (select 1 from g o where o.x = g.y and o.x_unsure)
  ), reach(a, b) as (
    select x, y from good union select r.a, o.y from reach r join good o on o.x = r.b
  ), grp as (
    select a id, least(a::text, min(b::text)) head from reach group by a
  ), node as (
    select distinct on (x) x id, x_name nm, x_tokens tokens, x_weight weight from g
  ), ranked as ( -- inside a group the record with the most football data is kept: a name of two words or more before a nickname
    select grp.head, n.id, n.nm, row_number() over (partition by grp.head order by (n.tokens >= 2) desc, n.weight desc, n.tokens desc, n.id) rn
      from grp join node n on n.id = grp.id
  )
  select k.id, d.id, k.nm, d.nm from ranked k join ranked d on d.head = k.head and d.rn > 1 where k.rn = 1
$$;
revoke execute on function public.tony_identity_pairs(uuid) from public, anon, authenticated;

-- the records left for a person: a name that fits more than one player (shown in the Sync Center)
create or replace function public.tony_identity_open(p_project uuid default null)
returns table (player_id uuid, name text, fits text)
language sql stable security definer set search_path = public as $$
  select g.x, g.x_name, string_agg(distinct g.y_name, ' · ' order by g.y_name)
    from public.tony_identity_graph(coalesce(p_project, public.my_project())) g
   where g.x_unsure and public.is_staff() and (p_project is null or p_project = public.my_project())
   group by g.x, g.x_name
$$;
revoke execute on function public.tony_identity_open(uuid) from public, anon;
grant execute on function public.tony_identity_open(uuid) to authenticated;

create or replace function public.tony_identity_merge(p_project uuid) returns int
language plpgsql security definer set search_path = public as $$
declare r record; n int := 0; d public.players;
begin
  for r in select x.* from public.tony_identity_pairs(p_project) x order by (select count(*) from public.attendance a where a.player_id = x.drop_id) desc, x.drop_id loop
    if exists (select 1 from public.players where id = r.drop_id and merged_into is null) and exists (select 1 from public.players where id = r.keep_id and merged_into is null) then
      select * into d from public.players where id = r.drop_id;
      perform public.merge_players_core(r.keep_id, r.drop_id);
      -- a kept record with one or two words in its name takes the fuller spelling of the same name
      update public.players k set last_name = d.last_name, first_name = d.first_name,
             staff_notes = concat_ws(E'\n', k.staff_notes, 'Joined with the record written "' || r.drop_name || '" in the Tony files')
       where k.id = r.keep_id and cardinality(string_to_array(k.name_key, ' ')) <= 2
         and cardinality(string_to_array(d.name_key, ' ')) > cardinality(string_to_array(k.name_key, ' '))
         and public.talent_tokens_within(string_to_array(k.name_key, ' '), string_to_array(d.name_key, ' '));
      if not found then
        update public.players set staff_notes = concat_ws(E'\n', staff_notes, 'Joined with the record written "' || r.drop_name || '" in the Tony files') where id = r.keep_id;
      end if;
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
revoke execute on function public.tony_identity_merge(uuid) from public, anon, authenticated;

do $$
declare r record; n int := 0;
begin
  for r in select id from public.projects loop n := n + public.tony_identity_merge(r.id); end loop;
  raise notice '0040: % duplicate Tony player records joined', n;
end $$;

-- after every reading of the folder, records that the new files show to be one boy are joined
select pg_temp.patch_fn('public.link_talent_content(uuid)'::regprocedure,
  E'  return jsonb_build_object(''plans'', n_plans,',
  E'  perform public.tony_identity_merge(p_project);\n  return jsonb_build_object(''plans'', n_plans,');

-- 2g. Every reading of a file tells the matching which names the file holds, so a short name is never
--     attached to a player that the same file lists in full ("Shema" and "Shema Derick" are two boys).
select pg_temp.patch_fn('public.talent_apply(uuid, text, jsonb)'::regprocedure,
  E'  v_team := public.talent_team_for(f.path);\n',
  E'  v_team := public.talent_team_for(f.path);\n' ||
  E'  perform set_config(''pluribus.file_keys'', coalesce((select string_agg(distinct public.talent_norm((public.talent_parse_name(x #>> ''{}'')).o_name), ''|'')\n' ||
  E'                                                         from jsonb_path_query(p, ''$.**.name'') x where jsonb_typeof(x) = ''string''), ''''), true);\n');

-- ═════════ 3. A file that changes is read again ═════════
-- Each successful reading counted as an "attempt"; after five, the file was never read again — the weekly
-- presence sheets of the current season had stopped updating. Attempts now count failures of one version of a file.
alter table public.talent_content add column if not exists tried_modified_at timestamptz;

select pg_temp.patch_fn('public.talent_apply(uuid, text, jsonb)'::regprocedure,
  'error = null, attempts = talent_content.attempts + 1;', 'error = null, attempts = 0, tried_modified_at = null;');
select pg_temp.patch_fn('public.talent_apply(uuid, text, jsonb)'::regprocedure,
  'values (p_file, p_kind, now(), f.modified_at, n, null, 1)', 'values (p_file, p_kind, now(), f.modified_at, n, null, 0)');

create or replace function public.talent_content_failed(p_file uuid, p_kind text, p_error text) returns void
language sql security definer set search_path = public as $$
  insert into public.talent_content(file_id, kind, error, attempts, tried_modified_at)
  select p_file, p_kind, left(p_error, 500), 1, f.modified_at from public.talent_files f where f.id = p_file
  on conflict (file_id) do update set kind = excluded.kind, error = excluded.error,
     attempts = case when talent_content.tried_modified_at is distinct from excluded.tried_modified_at then 1 else talent_content.attempts + 1 end,
     tried_modified_at = excluded.tried_modified_at
$$;
revoke execute on function public.talent_content_failed(uuid, text, text) from public, anon, authenticated;

select pg_temp.patch_fn('public.talent_content_pending(uuid, integer)'::regprocedure,
  'and coalesce(c.attempts, 0) < 5',
  'and (coalesce(c.attempts, 0) < 5 or c.tried_modified_at is distinct from f.modified_at)');

update public.talent_content set attempts = 0 where error is null and attempts <> 0;

-- ═════════ 4. Imports and the squad summary ═════════
-- 4a. An empty Speed Tests or Weight and Height file (a template at the start of the season) no longer wipes the team's measurements
select pg_temp.patch_fn('public.talent_apply_measurements(uuid, uuid, jsonb)'::regprocedure,
  E'  delete from public.measurements where team_id = p_team and metric = any(metrics);',
  E'  if not exists (select 1 from jsonb_array_elements(coalesce(p->''rows'', ''[]''::jsonb)) rr, jsonb_array_elements(coalesce(rr->''values'', ''[]''::jsonb)) vv\n' ||
  E'                  where (vv->>''metric'') = any(metrics) and (vv->>''value'') ~ ''^-?\\d+(\\.\\d+)?$'') then return 0; end if;\n' ||
  E'  delete from public.measurements where team_id = p_team and metric = any(metrics);');
-- 4b. The player card shows his latest weight and height, not the largest ever measured
select pg_temp.patch_fn('public.talent_apply_measurements(uuid, uuid, jsonb)'::regprocedure,
  E'from (select player_id, max(taken_on) d, max(value) filter (where metric = ''height_cm'') h, max(value) filter (where metric = ''weight_kg'') w from public.measurements where team_id = p_team and metric in (''height_cm'',''weight_kg'') group by player_id) x',
  E'from (select m.player_id, max(m.taken_on) d,\n' ||
  E'                 (array_agg(m.value order by m.taken_on desc nulls last) filter (where m.metric = ''height_cm''))[1] h,\n' ||
  E'                 (array_agg(m.value order by m.taken_on desc nulls last) filter (where m.metric = ''weight_kg''))[1] w\n' ||
  E'            from public.measurements m where m.team_id = p_team and m.metric in (''height_cm'',''weight_kg'') group by m.player_id) x');
update public.players p set height_cm = x.h, weight_kg = x.w, measured_on = x.d
  from (select m.player_id, max(m.taken_on) d,
               (array_agg(m.value order by m.taken_on desc nulls last) filter (where m.metric = 'height_cm'))[1] h,
               (array_agg(m.value order by m.taken_on desc nulls last) filter (where m.metric = 'weight_kg'))[1] w
          from public.measurements m where m.metric in ('height_cm','weight_kg') group by m.player_id) x
 where p.id = x.player_id and (p.height_cm is distinct from x.h or p.weight_kg is distinct from x.w) and (p.measured_on is null or p.measured_on <= x.d);

-- 4c. A health file among the personal documents is a medical document (the old word broke the linking of all documents)
select pg_temp.patch_fn('public.link_talent_content(uuid)'::regprocedure,
  E'when d.path ~* ''health'' then ''health''', E'when d.path ~* ''health|medical'' then ''medical''');

-- 4d. Sprint times, weight and height in the squad summary are the ones measured with THIS team.
--     Before, a new season with no tests yet showed last season's values as if they were current.
select pg_temp.patch_fn('public.team_summary(uuid)'::regprocedure,
  E'     where x.metric in (''sprint_10m'', ''sprint_20m'', ''weight_kg'', ''height_cm'')',
  E'     where x.team_id = p_team and x.metric in (''sprint_10m'', ''sprint_20m'', ''weight_kg'', ''height_cm'')');

-- ═════════ 5. Coach portal, points and notifications ═════════
-- 5a. A coach cannot delete a boy who has a Tony history: the row holds his attendance, tests, matches and documents
select pg_temp.patch_fn('public.coach_remove_player(uuid)'::regprocedure,
  E'  delete from public.players where id = p_id;',
  E'  if exists (select 1 from public.team_players where player_id = p_id) or exists (select 1 from public.attendance where player_id = p_id)\n' ||
  E'     or exists (select 1 from public.measurements where player_id = p_id) or exists (select 1 from public.match_players where player_id = p_id)\n' ||
  E'     or exists (select 1 from public.evaluations where player_id = p_id) or exists (select 1 from public.player_documents where player_id = p_id)\n' ||
  E'     or exists (select 1 from public.players where id = p_id and pool_status in (''tony_squad'', ''selected'')) then\n' ||
  E'    raise exception ''This player has a record at Tony and stays on file. Ask Tony staff if he left your academy.'';\n' ||
  E'  end if;\n' ||
  E'  delete from public.players where id = p_id;');

-- 5b. An academy below the first level (after a penalty) still has a level: the first one
create or replace function public.level_of(p_project uuid, p_points integer) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('code', l.code, 'label', l.label, 'label_rw', l.label_rw, 'min_points', l.min_points,
           'next', (select jsonb_build_object('code', n.code, 'label', n.label, 'label_rw', n.label_rw, 'min_points', n.min_points)
                      from public.point_levels n where n.project_id = p_project and n.min_points > greatest(p_points, l.min_points) order by n.min_points limit 1))
    from (select * from (select *, 0 as o from public.point_levels where project_id = p_project and min_points <= p_points order by min_points desc limit 1) a
          union all
          select * from (select *, 1 as o from public.point_levels where project_id = p_project order by min_points limit 1) b
          order by o limit 1) l
$$;

-- 5c. The points table is for signed-in people
revoke execute on function public.leaderboard(text, uuid, uuid) from public, anon;

-- 5d. A coach submits players only to a camp of his own province that has not started (what his screen offers)
select pg_temp.patch_fn('public.coach_submit(uuid, uuid[], text)'::regprocedure,
  E'    raise exception ''This camp is not open for submissions'';\n  end if;',
  E'    raise exception ''This camp is not open for submissions'';\n  end if;\n' ||
  E'  if c.starts_on is not null and c.starts_on < (now() at time zone ''Africa/Kigali'')::date then raise exception ''This camp is not open for submissions''; end if;\n' ||
  E'  if public.camp_region(c.id) is distinct from (select d.region_id from public.academies a join public.districts d on d.id = a.district_id where a.id = ctx.v_academy) then\n' ||
  E'    raise exception ''This camp is not open for submissions'';\n  end if;');

-- 5e. "Today" for a coach is today in Rwanda, also between midnight and 2 a.m.
select pg_temp.patch_fn('public.coach_save_session(uuid, jsonb)'::regprocedure, 'v_day > current_date then', E'v_day > (now() at time zone ''Africa/Kigali'')::date then');
select pg_temp.patch_fn('public.coach_save_session(uuid, jsonb)'::regprocedure, 'v_day < current_date - 60', E'v_day < (now() at time zone ''Africa/Kigali'')::date - 60');
select pg_temp.patch_fn('public.coach_save_match(uuid, jsonb)'::regprocedure, 'v_day > current_date then', E'v_day > (now() at time zone ''Africa/Kigali'')::date then');
select pg_temp.patch_fn('public.coach_save_match(uuid, jsonb)'::regprocedure, 'v_day < current_date - 90', E'v_day < (now() at time zone ''Africa/Kigali'')::date - 90');
select pg_temp.patch_fn('public.coach_camps(uuid)'::regprocedure, 'c.starts_on >= current_date', E'c.starts_on >= (now() at time zone ''Africa/Kigali'')::date');

-- 5f. A notification that absorbs a newer one also takes its title
select pg_temp.patch_fn('public.notify(text, uuid, text, text, text, jsonb, text)'::regprocedure,
  'set count = count + 1, body = p_body, body_rw = rw.o_body,', 'set count = count + 1, title = p_title, title_rw = rw.o_title, body = p_body, body_rw = rw.o_body,');

-- 5g. A push taken by a sender that then stopped goes back to the queue after five minutes
select pg_temp.patch_fn('public.outbox_take(integer)'::regprocedure,
  E'set status = ''sending'', attempts = attempts + 1 from q', E'set status = ''sending'', attempts = attempts + 1, send_after = now() + interval ''5 minutes'' from q');
select pg_temp.patch_fn('public.notify_tick()'::regprocedure,
  E'begin\n  if not exists',
  E'begin\n  update public.notification_outbox set status = case when attempts >= 3 then ''failed'' else ''queued'' end\n' ||
  E'   where status = ''sending'' and channel = ''push'' and send_after <= now();\n  if not exists');
update public.notification_outbox set status = case when attempts >= 3 then 'failed' else 'queued' end where status = 'sending' and channel = 'push';

-- ═════════ 6. Personal documents, wherever they sit ═════════
-- The rule looked only at the top folders and at a few words. Identification forms, consent letters and
-- release letters inside a team's folder were listed to all staff by name.
create or replace function public.talent_is_restricted(p_path text, p_name text) returns boolean
language sql immutable as $$
  select p_path ~* '(^|/)(Players Documents|Reports/Finance[^/]*|Birth certificates?|Release Letters?|Medical[^/]*|Contracts?)(/|$)'
      or p_name ~* 'contract|passport|salary|payslip|bank|invoice|finance|medical|health|birth cert|identification|consent|release letter|national id|\mID\M|guardian|parent'
$$;
update public.talent_files f set restricted = public.talent_is_restricted(f.path, f.name)
 where f.restricted is distinct from public.talent_is_restricted(f.path, f.name);
