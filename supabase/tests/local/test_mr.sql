\set ON_ERROR_STOP 1
begin;
update teams set folder = 'Season 2026-2027/U13' where id = (select id from teams where project_id='00000000-0000-0000-0000-0000000000b1' and name='U13' order by id limit 1);
insert into talent_files(id, project_id, path, parent, name, ext, modified_at, item_id) values
 ('00000000-0000-0000-0000-00000000bb01','00000000-0000-0000-0000-0000000000b1','Season 2026-2027/U13/Matches/Friendly/Report/2026/1.September/1st U-13 - MATCH REPORT vs NTWARI FA 12 SEPTEMBER 2026.pdf','Season 2026-2027/U13/Matches/Friendly/Report/2026/1.September','1st U-13 - MATCH REPORT vs NTWARI FA 12 SEPTEMBER 2026.pdf','pdf','2026-09-26','p1');
select 'K kind: ' || talent_content_kind('Season 2026-2027/U13/Matches/Friendly/Report/2026/1.September/1st U-13 - MATCH REPORT vs NTWARI FA 12 SEPTEMBER 2026.pdf','pdf') || ' | plan pdf: ' || coalesce(talent_content_kind('Season 2026-2027/U13/Training Sessions/2026/9 - September/T1 Training Session.pdf','pdf'),'null') || ' | xlsx: ' || talent_content_kind('Season 2026-2027/U13/Control Documents/U13 Presence Control 26-27.xlsx','xlsx');
select 'P pending has report: ' || (talent_content_pending('00000000-0000-0000-0000-0000000000b1', 500) @> '[{"id":"00000000-0000-0000-0000-00000000bb01","kind":"matchreport"}]');
select 'A applied: ' || talent_apply('00000000-0000-0000-0000-00000000bb01','matchreport','{"goals_for":2,"goals_against":0,"ht_for":2,"ht_against":0,"tony_first":true,"venue_name":"Tony Stadium","date":"2026-09-12","kickoff":"09:00"}');
select 'M ' || opponent || ' ' || played_on || ' ' || goals_for || '-' || goals_against || ' ht ' || ht_for || '-' || ht_against || ' ' || kickoff || ' ' || venue_name || ' ' || coalesce(venue,'?') || ' #' || coalesce(number::text,'?') from matches where report_file_id = '00000000-0000-0000-0000-00000000bb01';
select 'P2 pending after: ' || (talent_content_pending('00000000-0000-0000-0000-0000000000b1', 500) @> '[{"id":"00000000-0000-0000-0000-00000000bb01"}]');
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c4';
select 'C coach reads camps: ' || count(*) from camps;
rollback;
