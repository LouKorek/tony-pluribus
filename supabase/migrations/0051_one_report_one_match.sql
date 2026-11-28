-- 0051 · A match report belongs to one match
--
-- The first loading (6.10.2026) gave seven reports of season 2025-2026 to 22 matches: copies of league and TDS
-- matches that a later step moved into "Friendly" kept the report they had been given. A sheet reading removes only
-- matches without a report, so the copies stayed (U17 showed "Inshozamihigo" three times on 11 Oct 2025).
-- Now each report keeps the one match that is really it, the others lose it (and the next reading of the sheet
-- removes them unless the sheet lists them), and the database refuses a second match for one report.

with shared as (
  select m.id, m.report_file_id,
         row_number() over (partition by m.report_file_id
           order by (select count(*) from public.match_players mp where mp.match_id = m.id) desc,  -- the one the sheet gave its scorers
                    public.talent_same_opponent(m.opponent, (public.talent_report_info(f.name)).o_opponent) desc,
                    m.number is not null desc, m.created_at, m.id) as k
    from public.matches m join public.talent_files f on f.id = m.report_file_id
   where m.report_file_id in (select report_file_id from public.matches where report_file_id is not null group by 1 having count(*) > 1)
)
update public.matches m set report_file_id = null, played_on = null, kickoff = null, ht_for = null, ht_against = null, venue_name = null
  from shared s where s.id = m.id and s.k > 1;

create unique index if not exists matches_one_per_report on public.matches(report_file_id) where report_file_id is not null;

-- the reports and the sheets of those teams are read again: the report sets its score on its match, the sheet clears the copies
update public.talent_content c set parsed_modified_at = null
  from public.talent_files f where f.id = c.file_id and c.kind in ('matchreport', 'matchstats') and f.path like 'Season 2025-2026/%';
