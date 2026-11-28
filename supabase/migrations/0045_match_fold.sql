-- 0045 · One match, read from two files, is one match
--
-- From season 2026-2027 the Match Control sheet names a match by its day only, and the players' goals sit under that
-- column; the opponent and the score are in the match report. When the report's file name carries no date
-- ("17TH - U13 MATCH REPORT - Rafiki FC.pdf") the two were never joined: the Matches screen showed "Match 2026-11-14"
-- with the scorers and no score, and beside it "Rafiki FC 7-1" with no scorers. 23 matches of the current season.
--
-- The rule: a match that came from its report alone takes the sheet's column of the same day. When a day has several
-- columns, the one whose scorers add up to the report's score. A report whose day has no free column takes the column
-- of the day before or after, only when the scorers add up exactly and no other report could claim it; the sheet's day stays.

-- ───────── the fold ─────────
drop function if exists public.talent_fold_matches(uuid, text);
create or replace function public.talent_fold_matches(p_team uuid, p_comp text, p_reading uuid default null) returns integer
language plpgsql security definer set search_path = public as $$
declare r record; v_ph uuid; v_n int; n int := 0; pass int; done uuid[] := '{}'; v_all_read boolean;
begin
  if p_team is null or p_comp is null then return 0; end if;
  -- every report of this team and competition has been read (the one being read right now counts as read)
  select not exists (select 1 from public.matches o join public.talent_files f on f.id = o.report_file_id
                       left join public.talent_content tc on tc.file_id = f.id
                      where o.team_id = p_team and o.competition = p_comp and f.id is distinct from p_reading
                        and (tc.file_id is null or tc.parsed_modified_at is distinct from f.modified_at)) into v_all_read;
  for pass in 1..3 loop
    for r in select m.id, m.played_on, m.goals_for from public.matches m
              where m.team_id = p_team and m.competition = p_comp and m.report_file_id is not null and m.played_on is not null
                and not exists (select 1 from public.match_players mp where mp.match_id = m.id)
              order by m.played_on, m.number nulls last, m.id loop
      v_ph := null;
      if r.id = any(done) then continue; end if;
      if pass = 1 then
        -- same day, the scorers add up to the score
        select c.id into v_ph from public.matches c
         where c.team_id = p_team and c.competition = p_comp and c.played_on = r.played_on and c.report_file_id is null and c.opponent like 'Match %'
           and r.goals_for is not null
           and coalesce((select sum(mp.goals) from public.match_players mp where mp.match_id = c.id), 0) = r.goals_for
         order by c.id limit 1;
      elsif pass = 2 then
        -- the day before or after: only when the scorers add up exactly, one column fits and no other report could claim it
        select count(*), min(c.id::text)::uuid into v_n, v_ph from public.matches c
         where c.team_id = p_team and c.competition = p_comp and c.played_on in (r.played_on - 1, r.played_on + 1) and c.report_file_id is null and c.opponent like 'Match %'
           and r.goals_for > 0
           and (select sum(mp.goals) from public.match_players mp where mp.match_id = c.id) = r.goals_for;
        if v_n <> 1 or exists (select 1 from public.matches o where o.team_id = p_team and o.competition = p_comp and o.id <> r.id and o.report_file_id is not null
                                  and o.goals_for = r.goals_for and o.played_on between r.played_on - 2 and r.played_on + 2
                                  and not exists (select 1 from public.match_players mp where mp.match_id = o.id)) then v_ph := null; end if;
      elsif v_all_read then
        -- same day, one column and one report left (a goal with no scorer written, an own goal): only once every report is read
        select count(*), min(c.id::text)::uuid into v_n, v_ph from public.matches c
         where c.team_id = p_team and c.competition = p_comp and c.played_on = r.played_on and c.report_file_id is null and c.opponent like 'Match %';
        if v_n <> 1 or (select count(*) from public.matches o where o.team_id = p_team and o.competition = p_comp and o.played_on = r.played_on and o.report_file_id is not null
                           and not (o.id = any(done)) and not exists (select 1 from public.match_players mp where mp.match_id = o.id)) <> 1 then v_ph := null; end if;
      end if;
      if v_ph is null then continue; end if;
      update public.match_players set match_id = r.id where match_id = v_ph;
      update public.matches m set played_on = c.played_on, venue = coalesce(m.venue, c.venue),
             goals_for = coalesce(m.goals_for, c.goals_for), goals_against = coalesce(m.goals_against, c.goals_against)
        from public.matches c where c.id = v_ph and m.id = r.id;
      delete from public.matches where id = v_ph;
      done := array_append(done, r.id);
      n := n + 1;
    end loop;
  end loop;
  return n;
end $$;
revoke execute on function public.talent_fold_matches(uuid, text, uuid) from public, anon, authenticated;

-- ───────── the sheet: a column finds its match by the day, then by the goals ─────────
create or replace function public.talent_apply_matchstats(p_project uuid, p_team uuid, p jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare m jsonb; r jsonb; s jsonb; ids uuid[] := '{}'; mid uuid; pid uuid; n int := 0; v_comp text;
        v_i int; v_date date; sums int[]; dates date[];
begin
  if p_team is null then return 0; end if;
  v_comp := coalesce(nullif(p->>'competition',''), 'Friendly');
  -- per column: its day and the goals written under it
  select array_agg(coalesce(g.goals, 0) order by x.ord), array_agg(nullif(x.m->>'date','')::date order by x.ord) into sums, dates
    from jsonb_array_elements(coalesce(p->'matches', '[]'::jsonb)) with ordinality x(m, ord)
    left join lateral (select sum(coalesce((st->>'goals')::int, 0))::int goals
                         from jsonb_array_elements(coalesce(p->'rows', '[]'::jsonb)) rw, jsonb_array_elements(coalesce(rw->'stats', '[]'::jsonb)) st
                        where (st->>'m')::int = x.ord - 1) g on true;
  for m, v_i in select x.m, x.ord::int from jsonb_array_elements(coalesce(p->'matches', '[]'::jsonb)) with ordinality x(m, ord) order by x.ord loop
    mid := null; v_date := nullif(m->>'date','')::date;
    if nullif(m->>'number','') is not null then
      select id into mid from public.matches where team_id = p_team and number = (m->>'number')::int and competition = v_comp and not (id = any(ids)) limit 1;
    end if;
    if mid is null and v_date is not null then
      -- several matches on one day: the one whose score these goals add up to; a match a later column of that day fits exactly is left for it
      select c.id into mid from public.matches c
       where c.team_id = p_team and c.played_on = v_date and c.competition = v_comp and not (c.id = any(ids))
         and not (c.goals_for is not null and c.goals_for is distinct from sums[v_i]
                  and exists (select 1 from generate_subscripts(dates, 1) j where j > v_i and dates[j] = v_date and sums[j] = c.goals_for))
       order by (c.goals_for is not null and c.goals_for = sums[v_i]) desc, (c.report_file_id is not null) desc,
                (c.opponent = coalesce(nullif(m->>'opponent',''), c.opponent)) desc, c.number nulls last, c.id
       limit 1;
    end if;
    if mid is null then
      insert into public.matches(team_id, number, played_on, competition, opponent, venue) values (p_team, nullif(m->>'number','')::int, v_date, v_comp, coalesce(nullif(m->>'opponent',''), 'Match ' || coalesce(m->>'number', m->>'date', '')), nullif(m->>'venue',''))
      returning id into mid;
    else
      update public.matches set number = coalesce(number, nullif(m->>'number','')::int), played_on = coalesce(played_on, v_date), venue = coalesce(nullif(m->>'venue',''), venue),
             opponent = case when (opponent like 'Match %' or opponent is null) and nullif(m->>'opponent','') is not null then m->>'opponent' else opponent end where id = mid;
    end if;
    if nullif(m->>'goals_for','') is not null then update public.matches set goals_for = (m->>'goals_for')::int, goals_against = nullif(m->>'goals_against','')::int where id = mid; end if;
    ids := array_append(ids, mid);
  end loop;
  if jsonb_array_length(coalesce(p->'matches', '[]'::jsonb)) > 0 then
    delete from public.matches where team_id = p_team and competition = v_comp and report_file_id is null and not (id = any(ids));
  end if;
  -- the sheet is where the players' goals come from: what an earlier reading put on a match that is no longer one of its columns goes too
  if jsonb_array_length(coalesce(p->'matches', '[]'::jsonb)) > 0 then
    delete from public.match_players mp using public.matches x where x.id = mp.match_id and x.team_id = p_team and x.competition = v_comp;
  end if;
  for r in select * from jsonb_array_elements(coalesce(p->'rows', '[]'::jsonb)) loop
    pid := public.talent_match_player(p_project, r->>'name', p_team);
    if pid is null then continue; end if;
    for s in select * from jsonb_array_elements(coalesce(r->'stats', '[]'::jsonb)) loop
      mid := ids[(s->>'m')::int + 1];
      if mid is null then continue; end if;
      insert into public.match_players(match_id, player_id, goals, assists, yellow, red)
      values (mid, pid, coalesce((s->>'goals')::int, 0), coalesce((s->>'assists')::int, 0), coalesce((s->>'yc')::int, 0), coalesce((s->>'rc')::int, 0))
      on conflict (match_id, player_id) do update set goals = excluded.goals, assists = excluded.assists, yellow = excluded.yellow, red = excluded.red;
      n := n + 1;
    end loop;
  end loop;
  perform public.talent_fold_matches(p_team, v_comp);
  return n;
end $$;
revoke execute on function public.talent_apply_matchstats(uuid, uuid, jsonb) from public, anon, authenticated;

-- ───────── the report: its date as typed, or the day in the month of its folder when the sheet confirms it ─────────
create or replace function public.talent_apply_matchreport(p_file uuid, p jsonb) returns integer
language plpgsql security definer set search_path = public as $$
declare v_mid uuid; v_project uuid; v_kick time; v_date date; v_alt date; v_team uuid; v_comp text;
begin
  select id into v_mid from public.matches where report_file_id = p_file limit 1;
  if v_mid is null then -- the report arrived in this run: link it to its match first
    select project_id into v_project from public.talent_files where id = p_file;
    perform public.link_talent_content(v_project);
    select id into v_mid from public.matches where report_file_id = p_file limit 1;
  end if;
  if v_mid is null then return 0; end if;
  select team_id, competition into v_team, v_comp from public.matches where id = v_mid;
  begin v_kick := nullif(p->>'kickoff', '')::time; exception when others then v_kick := null; end;
  begin v_date := case when (p->>'date') ~ '^\d{4}-\d{2}-\d{2}$' then (p->>'date')::date end; exception when others then v_date := null; end;
  begin v_alt := case when (p->>'date_alt') ~ '^\d{4}-\d{2}-\d{2}$' then (p->>'date_alt')::date end; exception when others then v_alt := null; end;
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

-- ───────── once: join what is already there, and read again the reports whose date was not understood ─────────
do $$
declare r record; n int := 0;
begin
  for r in select distinct team_id, competition from public.matches where report_file_id is not null loop
    n := n + public.talent_fold_matches(r.team_id, r.competition);
  end loop;
  raise notice '0045: % matches joined with the column of their day', n;
end $$;

update public.talent_content c set parsed_modified_at = null
 where c.kind = 'matchreport' and exists (select 1 from public.matches m where m.report_file_id = c.file_id and (m.played_on is null or m.kickoff is null));
