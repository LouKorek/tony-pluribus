\set ON_ERROR_STOP 1
begin;
\set P '00000000-0000-0000-0000-0000000000b1'
select id as team from teams where project_id=:'P' and name='U13' order by id limit 1 \gset
update teams set folder = 'Season 2024-2025/U13 Team' where id = :'team';
delete from matches where team_id = :'team';
select 'K ' || coalesce(talent_content_kind('Season 2024-2025/U13 Team/Games/May 2025/vs Hope FA - 03-05-2025/U13 MATCH REPORT - Hope FA - 3May25.docx','docx'),'null') || ' ' || coalesce(talent_content_kind('Season 2024-2025/U13 Team/Docs/Plan.docx','docx'),'null');
select 'O ' || talent_same_opponent('HOPE FTC','Hope FA') || talent_same_opponent('VOLCANO FTC','Volcanoes FTC') || talent_same_opponent('MUSANZE YOUTH','Musanze Yotuh FTC') || talent_same_opponent('HOPE FTC','YVES FA') || talent_same_opponent('INSHOZAMIHIGO','INSHOZAMIHGO FA');
\set sheet '{"competition":"Friendly","matches":[{"number":1,"opponent":"HOPE FTC","goals_for":14,"goals_against":0},{"number":2,"opponent":"MUSANZE YOUTH","goals_for":0,"goals_against":3},{"number":3,"opponent":"HOPE FTC","goals_for":7,"goals_against":0},{"number":4,"opponent":"VOLCANO FTC","goals_for":8,"goals_against":1},{"number":5,"opponent":"HOPE FTC","goals_for":7,"goals_against":0},{"number":6,"opponent":"YVES FA","goals_for":2,"goals_against":2},{"number":7,"opponent":"BUGESERA FA"}],"rows":[]}'
select 'S ' || talent_apply_matchstats(:'P', :'team', :'sheet'::jsonb);
insert into talent_files(id, project_id, path, parent, name, ext, modified_at, item_id)
select ('00000000-0000-0000-0000-0000000d00' || lpad(i::text,2,'0'))::uuid, :'P', 'Season 2024-2025/U13 Team/Games/X/vs ' || nm || '/U13 MATCH REPORT - ' || nm || '.docx', 'Season 2024-2025/U13 Team/Games/X/vs ' || nm, 'U13 MATCH REPORT - ' || nm || '.docx', 'docx', '2025-06-01', 'd' || i
  from (values (1,'Hope FA - 01-12-2024'),(2,'Musanze Yotuh FTC - 08-12-2024'),(3,'Hope FA - 05-01-2025'),(4,'Volcanoes FTC - 12-01-2025'),(5,'Hope FA - 19-01-2025'),(6,'Yves Academy - 26-01-2025'),(7,'Extra FC - 02-02-2025'),(8,'Bugesera - 09-02-2025')) v(i,nm);
-- read out of order; doc 6 has a score that differs from the sheet (2-1 vs 2-2); doc 5 has no date inside (folder date)
select talent_apply('00000000-0000-0000-0000-0000000d0005','matchreport','{"goals_for":7,"goals_against":0,"opponent":"Hope FA","date":null}') \gset a
select talent_apply('00000000-0000-0000-0000-0000000d0003','matchreport','{"goals_for":7,"goals_against":0,"opponent":"Hope FA","date":"2025-01-05","kickoff":"09:00"}') \gset b
select talent_apply('00000000-0000-0000-0000-0000000d0001','matchreport','{"goals_for":14,"goals_against":0,"opponent":"Hope FA","date":"2024-12-01"}') \gset c
select talent_apply('00000000-0000-0000-0000-0000000d0006','matchreport','{"goals_for":2,"goals_against":1,"opponent":"Yves Academy","date":"2025-01-26"}') \gset d
select talent_apply('00000000-0000-0000-0000-0000000d0004','matchreport','{"goals_for":8,"goals_against":1,"opponent":"Volcanoes FTC","date":"2025-01-12"}') \gset e
select talent_apply('00000000-0000-0000-0000-0000000d0002','matchreport','{"goals_for":0,"goals_against":3,"opponent":"Musanze Yotuh FTC","date":"2024-12-08"}') \gset f
select talent_apply('00000000-0000-0000-0000-0000000d0007','matchreport','{"goals_for":1,"goals_against":1,"opponent":"Extra FC","date":"2025-02-02"}') \gset g
select talent_apply('00000000-0000-0000-0000-0000000d0008','matchreport','{"goals_for":3,"goals_against":2,"opponent":"Bugesera","date":"2025-02-09"}') \gset h
select 'M ' || string_agg(coalesce(number::text,'x') || ' ' || opponent || ' ' || coalesce(goals_for::text,'?') || '-' || coalesce(goals_against::text,'?') || ' @' || coalesce(played_on::text,'-') || ' rep' || (report_file_id is not null)::int, ' # ' order by number nulls last) from matches where team_id = :'team';
select 'D unmatched ' || count(*) filter (where match_id is null) || ' of ' || count(*) from match_docs where team_id = :'team';
-- the sheet is read again: dates stay
select 'S2 ' || talent_apply_matchstats(:'P', :'team', :'sheet'::jsonb);
select 'M2 ' || string_agg(coalesce(number::text,'x') || '@' || coalesce(played_on::text,'-'), ' ' order by number nulls last) || ' n=' || count(*) from matches where team_id = :'team';
rollback;
