-- 0048 · Word reports: the last pairings, and reports of matches the sheet does not list
--
-- After 0047: 127 of 132 matches of 2024-25 have their date. What was left, and what happens to it:
--  · a column the sheet gives no score for ("HOPE FTC") and one report left for that opponent → that report; its score fills the match
--  · a report no column could be (no undated match with that opponent or that score) → a match of its own, like a PDF report without a column
--  · the sheet's opponent is the name of a sheet's match (a header read badly once must not stay forever)

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

alter table public.match_docs add column if not exists gave_score boolean not null default false;

create or replace function public.talent_align_matchdocs(p_team uuid) returns integer
language plpgsql security definer set search_path = public as $$
declare d record; v_mid uuid; v_n int; n int := 0; pass int; v_path text;
begin
  if p_team is null then return 0; end if;
  -- start again from the sheet: the reports are matched as one set, so one more report can only make the answer better
  delete from public.matches m using public.match_docs x
   where x.team_id = p_team and x.match_id = m.id and m.report_file_id = x.file_id and m.number is null
     and not exists (select 1 from public.match_players mp where mp.match_id = m.id);
  update public.matches m set report_file_id = null, played_on = null, kickoff = null, ht_for = null, ht_against = null, venue_name = null,
         goals_for = case when x.gave_score then null else m.goals_for end, goals_against = case when x.gave_score then null else m.goals_against end
    from public.match_docs x where x.team_id = p_team and x.match_id = m.id and m.report_file_id = x.file_id;
  update public.match_docs set match_id = null, gave_score = false where team_id = p_team and (match_id is not null or gave_score);
  for pass in 1..4 loop
    for d in select * from public.match_docs x where x.team_id = p_team and x.match_id is null and x.played_on is not null
              order by x.played_on, x.kickoff nulls last, x.file_id loop
      v_mid := null;
      if pass = 1 then
        -- same opponent and same score; of several, the earliest in the sheet (both run in the order played)
        select m.id into v_mid from public.matches m
         where m.team_id = p_team and m.report_file_id is null and m.played_on is null and m.number is not null and d.goals_for is not null
           and m.goals_for = d.goals_for and m.goals_against is not distinct from d.goals_against and public.talent_same_opponent(m.opponent, d.opponent)
         order by m.competition, m.number limit 1;
      elsif pass = 2 then
        -- between the matches already dated around it: the one match left there with that opponent or that score
        select count(*), min(m.id::text)::uuid into v_n, v_mid from public.matches m
         where m.team_id = p_team and m.report_file_id is null and m.played_on is null and m.number is not null
           and (public.talent_same_opponent(m.opponent, d.opponent) or (d.goals_for is not null and m.goals_for = d.goals_for and m.goals_against is not distinct from d.goals_against))
           and m.number > coalesce((select max(o.number) from public.matches o join public.match_docs x on x.match_id = o.id
                                     where o.team_id = p_team and o.competition = m.competition and x.played_on < d.played_on), 0)
           and m.number < coalesce((select min(o.number) from public.matches o join public.match_docs x on x.match_id = o.id
                                     where o.team_id = p_team and o.competition = m.competition and x.played_on > d.played_on), 100000);
        if v_n <> 1 then v_mid := null; end if;
      elsif pass = 3 then
        -- a column with no score in the sheet: the one report left for that opponent, when it is also the one column left for it
        select count(*), min(m.id::text)::uuid into v_n, v_mid from public.matches m
         where m.team_id = p_team and m.report_file_id is null and m.played_on is null and m.number is not null and m.goals_for is null
           and public.talent_same_opponent(m.opponent, d.opponent);
        if v_n <> 1 or (select count(*) from public.match_docs x where x.team_id = p_team and x.match_id is null and x.played_on is not null
                           and public.talent_same_opponent(x.opponent, d.opponent)) <> 1 then v_mid := null; end if;
      else
        -- no column could be this report: a match of its own
        if d.goals_for is null or exists (select 1 from public.matches m where m.team_id = p_team and m.report_file_id is null and m.played_on is null and m.number is not null
                      and (public.talent_same_opponent(m.opponent, d.opponent) or (m.goals_for = d.goals_for and m.goals_against is not distinct from d.goals_against))) then continue; end if;
        select path into v_path from public.talent_files where id = d.file_id;
        insert into public.matches(team_id, played_on, competition, opponent, goals_for, goals_against)
        values (p_team, d.played_on, public.talent_competition(v_path), coalesce(d.opponent, 'Match ' || d.played_on), d.goals_for, d.goals_against) returning id into v_mid;
      end if;
      if v_mid is null then continue; end if;
      -- a match the sheet gives no score for takes the report's
      update public.match_docs set match_id = v_mid,
             gave_score = d.goals_for is not null and exists (select 1 from public.matches m where m.id = v_mid and m.goals_for is null) where file_id = d.file_id;
      update public.matches set report_file_id = d.file_id, played_on = d.played_on, kickoff = d.kickoff, ht_for = d.ht_for, ht_against = d.ht_against, venue_name = d.venue_name,
             goals_for = coalesce(goals_for, d.goals_for), goals_against = coalesce(goals_against, d.goals_against) where id = v_mid;
      n := n + 1;
    end loop;
  end loop;
  return n;
end $$;
revoke execute on function public.talent_align_matchdocs(uuid) from public, anon, authenticated;

-- the sheet names its own matches, and a sheet reading is followed by the reports finding their matches again
select pg_temp.patch_fn('public.talent_apply_matchstats(uuid, uuid, jsonb)'::regprocedure,
  E'             opponent = case when (opponent like ''Match %'' or opponent is null) and nullif(m->>''opponent'','''') is not null then m->>''opponent'' else opponent end where id = mid;',
  E'             opponent = coalesce(nullif(m->>''opponent'',''''), opponent) where id = mid;');
select pg_temp.patch_fn('public.talent_apply_matchstats(uuid, uuid, jsonb)'::regprocedure,
  E'  perform public.talent_fold_matches(p_team, v_comp);\n',
  E'  perform public.talent_fold_matches(p_team, v_comp);\n  if exists (select 1 from public.match_docs x where x.team_id = p_team) then perform public.talent_align_matchdocs(p_team); end if;\n');

-- once: the sheets of 2024-25 are read again (one header form is understood now), and every team's reports are matched again
update public.talent_content c set parsed_modified_at = null
  from public.talent_files f where f.id = c.file_id and c.kind = 'matchstats' and f.path like 'Season 2024-2025/%';
do $$ declare r record; begin
  for r in select distinct team_id from public.match_docs loop perform public.talent_align_matchdocs(r.team_id); end loop;
end $$;
