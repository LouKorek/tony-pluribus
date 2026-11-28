-- 0047 · The match reports of season 2024-2025 are Word files
--
-- That season's Match Control sheets list the matches in order with opponent and score and no date; the date is in
-- the report ("U13 MATCH REPORT - Hope FA - 3Feb25.docx": GAME, VENUE, HALF TIME, DATE / HOUR, FINAL SCORE).
-- 131 matches had no date. The reports are read like the PDF ones and each is given to the sheet's match it describes:
-- same opponent and same score, in the order both were played.

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

-- what each Word report says (kept, so the whole season can be matched again whenever one more report is read)
create table if not exists public.match_docs (
  file_id uuid primary key references public.talent_files(id) on delete cascade,
  team_id uuid not null references public.teams(id) on delete cascade,
  played_on date, kickoff time, opponent text, goals_for int, goals_against int, ht_for int, ht_against int, venue_name text,
  match_id uuid references public.matches(id) on delete set null,
  read_at timestamptz not null default now()
);
alter table public.match_docs enable row level security;
drop policy if exists match_docs_read on public.match_docs;
create policy match_docs_read on public.match_docs for select to authenticated using ((select public.is_staff()));
create index if not exists match_docs_team on public.match_docs(team_id, played_on);

select pg_temp.patch_fn('public.talent_content_kind(text, text)'::regprocedure,
  E'    when p_ext not in (''xlsx'',''xlsm'') then null\n',
  E'    when p_ext = ''docx'' then case when p_path ~ ''^Season \\d{4}-\\d{4}/[^/]+/'' and p_path ~* ''MATCH REPORT[^/]*$'' then ''matchreport'' end\n' ||
  E'    when p_ext not in (''xlsx'',''xlsm'') then null\n');

-- "HOPE FTC" and "Hope FA", "VOLCANO FTC" and "Volcanoes FTC", "MUSANZE YOUTH" and "Musanze Yotuh FTC"
create or replace function public.talent_same_opponent(a text, b text) returns boolean
language sql immutable as $$
  with k as (
    select (regexp_split_to_array(trim(regexp_replace(regexp_replace(lower(translate(coalesce(a, ''), '’''`.', '')), '[^a-z0-9 ]', ' ', 'g'), '\s+', ' ', 'g')), ' '))[1] x,
           (regexp_split_to_array(trim(regexp_replace(regexp_replace(lower(translate(coalesce(b, ''), '’''`.', '')), '[^a-z0-9 ]', ' ', 'g'), '\s+', ' ', 'g')), ' '))[1] y)
  select x <> '' and y <> '' and (x = y or (least(length(x), length(y)) >= 4 and (x like y || '%' or y like x || '%'))
         or (least(length(x), length(y)) >= 6 and extensions.levenshtein(x, y) <= 2)) from k
$$;

-- ───────── each report to the match it describes ─────────
create or replace function public.talent_align_matchdocs(p_team uuid) returns integer
language plpgsql security definer set search_path = public as $$
declare d record; v_mid uuid; v_n int; n int := 0; pass int;
begin
  if p_team is null then return 0; end if;
  -- start again from the sheet: the reports are matched as one set, so one more report can only make the answer better
  update public.matches m set report_file_id = null, played_on = null, kickoff = null, ht_for = null, ht_against = null, venue_name = null
    from public.match_docs x where x.team_id = p_team and x.match_id = m.id and m.report_file_id = x.file_id;
  update public.match_docs set match_id = null where team_id = p_team and match_id is not null;
  for pass in 1..2 loop
    for d in select * from public.match_docs x where x.team_id = p_team and x.match_id is null and x.played_on is not null
              order by x.played_on, x.kickoff nulls last, x.file_id loop
      v_mid := null;
      if pass = 1 then
        -- same opponent and same score; of several, the earliest in the sheet (both run in the order played)
        select m.id into v_mid from public.matches m
         where m.team_id = p_team and m.report_file_id is null and m.played_on is null and m.number is not null and d.goals_for is not null
           and m.goals_for = d.goals_for and m.goals_against is not distinct from d.goals_against and public.talent_same_opponent(m.opponent, d.opponent)
         order by m.competition, m.number limit 1;
      else
        -- between the matches already dated around it: the one match left there with that opponent or that score
        select count(*), min(m.id::text)::uuid into v_n, v_mid from public.matches m
         where m.team_id = p_team and m.report_file_id is null and m.played_on is null and m.number is not null
           and (public.talent_same_opponent(m.opponent, d.opponent) or (d.goals_for is not null and m.goals_for = d.goals_for and m.goals_against is not distinct from d.goals_against))
           and m.number > coalesce((select max(o.number) from public.matches o join public.match_docs x on x.match_id = o.id
                                     where o.team_id = p_team and o.competition = m.competition and x.played_on < d.played_on), 0)
           and m.number < coalesce((select min(o.number) from public.matches o join public.match_docs x on x.match_id = o.id
                                     where o.team_id = p_team and o.competition = m.competition and x.played_on > d.played_on), 100000);
        if v_n <> 1 then v_mid := null; end if;
      end if;
      if v_mid is null then continue; end if;
      update public.matches set report_file_id = d.file_id, played_on = d.played_on, kickoff = d.kickoff, ht_for = d.ht_for, ht_against = d.ht_against, venue_name = d.venue_name where id = v_mid;
      update public.match_docs set match_id = v_mid where file_id = d.file_id;
      n := n + 1;
    end loop;
  end loop;
  return n;
end $$;
revoke execute on function public.talent_align_matchdocs(uuid) from public, anon, authenticated;

-- ───────── the report is read ─────────
create or replace function public.talent_apply_matchreport(p_file uuid, p jsonb) returns integer
language plpgsql security definer set search_path = public as $$
declare v_mid uuid; v_kick time; v_date date; v_alt date; v_team uuid; v_comp text; f public.talent_files; m text[];
begin
  select * into f from public.talent_files where id = p_file;
  if f.id is null then return 0; end if;
  begin v_kick := nullif(p->>'kickoff', '')::time; exception when others then v_kick := null; end;
  begin v_date := case when (p->>'date') ~ '^\d{4}-\d{2}-\d{2}$' then (p->>'date')::date end; exception when others then v_date := null; end;
  begin v_alt := case when (p->>'date_alt') ~ '^\d{4}-\d{2}-\d{2}$' then (p->>'date_alt')::date end; exception when others then v_alt := null; end;

  if f.ext = 'docx' then -- a Word report: kept, and the team's reports are matched to the sheet as one set
    v_team := public.talent_team_for(f.path);
    if v_team is null then return 0; end if;
    if v_date is null then -- the folder carries the day: "vs Hope FA - 03-02-2025"
      m := regexp_match(f.path, '(\d{1,2})-(\d{1,2})-(\d{4})/[^/]*$');
      if m is not null then begin v_date := make_date(m[3]::int, m[2]::int, m[1]::int); exception when others then v_date := null; end; end if;
    end if;
    insert into public.match_docs(file_id, team_id, played_on, kickoff, opponent, goals_for, goals_against, ht_for, ht_against, venue_name, read_at)
    values (p_file, v_team, v_date, v_kick, coalesce(nullif(p->>'opponent', ''), (public.talent_report_info(f.name)).o_opponent),
            nullif(p->>'goals_for', '')::int, nullif(p->>'goals_against', '')::int, nullif(p->>'ht_for', '')::int, nullif(p->>'ht_against', '')::int, nullif(p->>'venue_name', ''), now())
    on conflict (file_id) do update set team_id = excluded.team_id, played_on = excluded.played_on, kickoff = excluded.kickoff, opponent = excluded.opponent,
      goals_for = excluded.goals_for, goals_against = excluded.goals_against, ht_for = excluded.ht_for, ht_against = excluded.ht_against, venue_name = excluded.venue_name, read_at = now();
    perform public.talent_align_matchdocs(v_team);
    return case when nullif(p->>'goals_for', '') is not null then 1 else 0 end;
  end if;

  select id into v_mid from public.matches where report_file_id = p_file limit 1;
  if v_mid is null then -- the report arrived in this run: link it to its match first
    perform public.link_talent_content(f.project_id);
    select id into v_mid from public.matches where report_file_id = p_file limit 1;
  end if;
  if v_mid is null then return 0; end if;
  select team_id, competition into v_team, v_comp from public.matches where id = v_mid;
  -- "01st June" typed in a report filed under November: 1 November, when the sheet has a match that day still waiting for its report
  if v_date is null and v_alt is not null and exists (select 1 from public.matches c where c.team_id = v_team and c.competition = v_comp
                                                          and c.played_on = v_alt and c.report_file_id is null and c.id <> v_mid) then
    v_date := v_alt;
  end if;
  update public.matches set
    goals_for = coalesce(nullif(p->>'goals_for', '')::int, goals_for),
    goals_against = coalesce(nullif(p->>'goals_against', '')::int, goals_against),
    ht_for = coalesce(nullif(p->>'ht_for', '')::int, ht_for),
    ht_against = coalesce(nullif(p->>'ht_against', '')::int, ht_against),
    kickoff = coalesce(v_kick, kickoff),
    played_on = coalesce(played_on, v_date),
    venue_name = coalesce(nullif(p->>'venue_name', ''), venue_name),
    -- the report names the home side first
    venue = coalesce(venue, case p->>'tony_first' when 'true' then 'home' when 'false' then 'away' end)
   where id = v_mid;
  perform public.talent_fold_matches(v_team, v_comp, p_file);
  return case when nullif(p->>'goals_for', '') is not null then 1 else 0 end;
end $$;
revoke execute on function public.talent_apply_matchreport(uuid, jsonb) from public, anon, authenticated;
