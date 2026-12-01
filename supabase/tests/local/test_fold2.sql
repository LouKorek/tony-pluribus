\set ON_ERROR_STOP 1
begin;
\set P '00000000-0000-0000-0000-0000000000b1'
update teams set folder = 'Season 2026-2027/U15' where id = (select id from teams where project_id=:'P' and name='U15' order by id limit 1);
select id as team from teams where project_id=:'P' and name='U15' order by id limit 1 \gset
delete from matches where team_id = :'team';
insert into talent_files(id, project_id, path, parent, name, ext, modified_at, item_id)
select ('00000000-0000-0000-0000-0000000f00' || lpad(i::text,2,'0'))::uuid, :'P', 'Season 2026-2027/U15/Matches/Friendly/Report/2026/3.November/' || nm, 'Season 2026-2027/U15/Matches/Friendly/Report/2026/3.November', nm, 'pdf', '2026-11-26', 'f' || i
  from (values (1,'12TH - U15 MATCH REPORT  TONY vs Rafiki FTC.pdf'),(2,'14 TH - U15 MATCH REPORT  TONY vs ONE UNITY FC.pdf'),(3,'15TH - U15 MATCH REPORT - WISDOM HIGH SCHOOL.pdf'),(4,'9TH - U15 MATCH REPORT - SINA GERARD.pdf'),(5,'7TH - U-15 MATCH REPORT vs RAFIKI FTC 04 OCTOBER 2026.pdf'),(6,'8TH - U-15 MATCH REPORT vs INSHOZA 4 October 2026.pdf')) v(i,nm);
-- the sheet: day-only columns; 4 Oct twice (4 and 5 goals), 1 Nov (no scorers), 14 Nov (6), 21 Nov (7), 22 Nov (2)
\set sheet '{"competition":"Friendly","matches":[{"date":"2026-10-04"},{"date":"2026-10-04"},{"date":"2026-11-01"},{"date":"2026-11-14"},{"date":"2026-11-21"},{"date":"2026-11-22"}],"rows":[{"name":"Alpha One","stats":[{"m":0,"goals":4},{"m":1,"goals":2},{"m":3,"goals":6},{"m":4,"goals":7},{"m":5,"goals":2}]},{"name":"Beta Two","stats":[{"m":1,"goals":3},{"m":3,"goals":0,"yc":1}]}]}'
select 'S1 sheet rows: ' || talent_apply_matchstats(:'P', :'team', :'sheet'::jsonb);
select 'L linked: ' || (link_talent_content(:'P')->>'reports');
select 'M0 ' || string_agg(coalesce(to_char(played_on,'MMDD'),'----') || ' ' || left(opponent,10) || ' rep' || (report_file_id is not null)::int || ' mp' || (select count(*) from match_players mp where mp.match_id = m.id), ' # ' order by played_on nulls last, number nulls last) from matches m where team_id = :'team';
-- reports are read (scores; dates from the PDF)
select talent_apply('00000000-0000-0000-0000-0000000f0001','matchreport','{"goals_for":7,"goals_against":4,"date":"2026-11-14","kickoff":"10:00"}') \gset a
select talent_apply('00000000-0000-0000-0000-0000000f0002','matchreport','{"goals_for":7,"goals_against":2,"date":"2026-11-21"}') \gset b
select talent_apply('00000000-0000-0000-0000-0000000f0003','matchreport','{"goals_for":2,"goals_against":3,"date":"2026-11-21"}') \gset c
select talent_apply('00000000-0000-0000-0000-0000000f0004','matchreport','{"goals_for":0,"goals_against":1,"date":null,"date_alt":"2026-11-01","kickoff":"14:00"}') \gset d
select talent_apply('00000000-0000-0000-0000-0000000f0005','matchreport','{"goals_for":6,"goals_against":0,"date":"2026-10-04"}') \gset e
select talent_apply('00000000-0000-0000-0000-0000000f0006','matchreport','{"goals_for":5,"goals_against":4,"date":"2026-10-04"}') \gset f
select 'M1 ' || string_agg(coalesce(to_char(played_on,'MMDD'),'----') || ' ' || left(opponent,10) || ' ' || coalesce(goals_for::text,'-') || ' rep' || (report_file_id is not null)::int || ' sum' || coalesce((select sum(goals)::text from match_players mp where mp.match_id = m.id),'-'), ' # ' order by played_on nulls last, number nulls last) from matches m where team_id = :'team';
-- the sheet is read again: nothing moves, nothing doubles
select 'S2 ' || talent_apply_matchstats(:'P', :'team', :'sheet'::jsonb);
select 'M2 ' || string_agg(coalesce(to_char(played_on,'MMDD'),'----') || ' ' || left(opponent,10) || ' ' || coalesce(goals_for::text,'-') || ' rep' || (report_file_id is not null)::int || ' sum' || coalesce((select sum(goals)::text from match_players mp where mp.match_id = m.id),'-'), ' # ' order by played_on nulls last, number nulls last) from matches m where team_id = :'team';
select 'N count ' || count(*) from matches where team_id = :'team';
rollback;
