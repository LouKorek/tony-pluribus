\set ON_ERROR_STOP 1
begin;
-- attempts: a file read 7 times successfully is still read when it changes; a failing file stops after 5 tries of the same version and starts again when it changes
insert into talent_files(id, project_id, path, parent, name, ext, modified_at, item_id) values
 ('00000000-0000-0000-0000-00000000aa01','00000000-0000-0000-0000-0000000000b1','Season 2025-2026/U20 Team/Control Documents/U20 Presence Control 25-26.xlsx','Season 2025-2026/U20 Team/Control Documents','U20 Presence Control 25-26.xlsx','xlsx','2026-11-01','i1'),
 ('00000000-0000-0000-0000-00000000aa02','00000000-0000-0000-0000-0000000000b1','Season 2025-2026/U20 Team/Control Documents/Speed Tests U20 - 25-26.xlsx','Season 2025-2026/U20 Team/Control Documents','Speed Tests U20 - 25-26.xlsx','xlsx','2026-11-01','i2');
select talent_apply('00000000-0000-0000-0000-00000000aa01','presence','{"months":[]}') from generate_series(1,7);
select 'A1 after 7 good reads, unchanged file pending: ' || jsonb_array_length(talent_content_pending('00000000-0000-0000-0000-0000000000b1', 50)) || ' (expect 1: only the speed file)';
update talent_files set modified_at = '2026-11-20' where id = '00000000-0000-0000-0000-00000000aa01';
select 'A2 after the file changed: ' || (talent_content_pending('00000000-0000-0000-0000-0000000000b1', 50) @> '[{"id":"00000000-0000-0000-0000-00000000aa01"}]') || ' (expect true)';
select talent_content_failed('00000000-0000-0000-0000-00000000aa02','speed','boom') from generate_series(1,5);
select 'A3 failing file after 5 tries pending: ' || (talent_content_pending('00000000-0000-0000-0000-0000000000b1', 50) @> '[{"id":"00000000-0000-0000-0000-00000000aa02"}]') || ' (expect false)';
update talent_files set modified_at = '2026-11-21' where id = '00000000-0000-0000-0000-00000000aa02';
select 'A4 failing file after it changed: ' || (talent_content_pending('00000000-0000-0000-0000-0000000000b1', 50) @> '[{"id":"00000000-0000-0000-0000-00000000aa02"}]') || ' (expect true)';
-- an empty speed file keeps the measurements
select 'B1 sprints before: ' || count(*) from measurements where team_id = (select id from teams where folder is null and project_id='00000000-0000-0000-0000-0000000000b1' and name='U20' order by id limit 1) and metric like 'sprint%';
select 'B2 empty file applied rows: ' || talent_apply_measurements('00000000-0000-0000-0000-0000000000b1', (select id from teams where project_id='00000000-0000-0000-0000-0000000000b1' and name='U20' order by id limit 1), '{"metric_set":"speed","rows":[{"name":"F1 L1","values":[]}]}');
select 'B3 sprints after: ' || count(*) from measurements where team_id = (select id from teams where project_id='00000000-0000-0000-0000-0000000000b1' and name='U20' order by id limit 1) and metric like 'sprint%';
-- levels
insert into point_levels(project_id, code, label, min_points) values ('00000000-0000-0000-0000-0000000000b1','l1','Starter',0),('00000000-0000-0000-0000-0000000000b1','l2','Bronze',500) on conflict do nothing;
select 'C1 level at -50: ' || (level_of('00000000-0000-0000-0000-0000000000b1', -50)->>'label') || ' next ' || (level_of('00000000-0000-0000-0000-0000000000b1', -50)->'next'->>'label');
select 'C2 level at 600: ' || (level_of('00000000-0000-0000-0000-0000000000b1', 600)->>'label') || ' next ' || coalesce(level_of('00000000-0000-0000-0000-0000000000b1', 600)->'next'->>'label', 'none');
select 'C3 level at 10: ' || (level_of('00000000-0000-0000-0000-0000000000b1', 10)->>'label') || ' next ' || (level_of('00000000-0000-0000-0000-0000000000b1', 10)->'next'->>'label');
-- restricted names
select 'D ' || n || ' -> ' || talent_is_restricted(p, n) from (values ('Season 2025-2026/U20 Team/Control Documents','FINAL revised IDENTIFICATION FORM - U20.xlsx'),('Season 2025-2026/U20 Team/Control Documents','U20 Presence Control 25-26.xlsx'),('Season 2026-2027/U13/Matches/Friendly/Report','1st U-13 - MATCH REPORT vs NTWARI FA.pdf'),('Players Documents/X','a.pdf'),('Season 2026-2027/U15/Release Letters','x.pdf'),('Club Management','Parental consent - K.pdf'),('Reports/Professional/2026','Week 3 - David.docx'),('Season 2025-2026/U13 Team','MIDFIELD plan.pptx'),('x','Player ID list.xlsx')) v(p,n);
-- anon and the points table; merge by a user of another project
set role anon;
select 'E1 anon leaderboard allowed: ' || has_function_privilege('anon', 'public.leaderboard(text, uuid, uuid)', 'execute');
reset role;
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c3';
do $$ begin perform merge_players((select id from players where project_id='00000000-0000-0000-0000-0000000000b1' order by id limit 1), (select id from players where project_id='00000000-0000-0000-0000-0000000000b1' order by id offset 1 limit 1)); raise notice 'E2 FAIL: merged across projects'; exception when others then raise notice 'E2 other project''s staff cannot merge: %', sqlerrm; end $$;
reset role;
-- a full merge inside a project by its own staff: everything moves
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
create temp table _m on commit drop as select (select id from players where project_id='00000000-0000-0000-0000-0000000000b1' order by id limit 1) k, (select id from players where project_id='00000000-0000-0000-0000-0000000000b1' order by id offset 1 limit 1) d;
reset role;
select 'F1 before: keep att ' || (select count(*) from attendance where player_id=k) || ' drop att ' || (select count(*) from attendance where player_id=d) || ' drop teams ' || (select count(*) from team_players where player_id=d) from _m;
set role authenticated;
select merge_players(k, d) from _m;
reset role;
select 'F2 after: keep att ' || (select count(*) from attendance where player_id=k) || ' drop att ' || (select count(*) from attendance where player_id=d) || ' drop teams ' || (select count(*) from team_players where player_id=d) || ' drop mp ' || (select count(*) from match_players where player_id=d) || ' drop meas ' || (select count(*) from measurements where player_id=d) || ' alias ' || (select count(*) from player_aliases where player_id=k) from _m;
rollback;
