\set ON_ERROR_STOP 1
begin;
set session_replication_role = replica;
insert into projects(id, org_id, name, slug) values ('00000000-0000-0000-0000-0000000000c9','00000000-0000-0000-0000-0000000000a1','T','tc9');
insert into seasons(id, project_id, label) values ('00000000-0000-0000-0000-000000000c25','00000000-0000-0000-0000-0000000000c9','2025-2026'),('00000000-0000-0000-0000-000000000c26','00000000-0000-0000-0000-0000000000c9','2026-2027');
insert into teams(id, project_id, season_id, name, sort) values
 ('00000000-0000-0000-0000-00000000c513','00000000-0000-0000-0000-0000000000c9','00000000-0000-0000-0000-000000000c25','U13',1),
 ('00000000-0000-0000-0000-00000000c613','00000000-0000-0000-0000-0000000000c9','00000000-0000-0000-0000-000000000c26','U13',1),
 ('00000000-0000-0000-0000-00000000c617','00000000-0000-0000-0000-0000000000c9','00000000-0000-0000-0000-000000000c26','U17',3),
 ('00000000-0000-0000-0000-00000000c620','00000000-0000-0000-0000-0000000000c9','00000000-0000-0000-0000-000000000c26','U20 · 2nd Division',4);
insert into camps(id, project_id, season_id, stage, name, status) values ('00000000-0000-0000-0000-0000000ca001','00000000-0000-0000-0000-0000000000c9','00000000-0000-0000-0000-000000000c26','national_final','NF','published'),
 ('00000000-0000-0000-0000-0000000ca002','00000000-0000-0000-0000-0000000000c9','00000000-0000-0000-0000-000000000c26','district','D1','published');
set session_replication_role = origin;
select set_config('pluribus.system','on',true);
insert into attendance_codes(project_id, code, label, class) values ('00000000-0000-0000-0000-0000000000c9','NT','National team','selection'),('00000000-0000-0000-0000-0000000000c9','OUT','Out','not_expected'),('00000000-0000-0000-0000-0000000000c9','A','Absent','unexcused'),('00000000-0000-0000-0000-0000000000c9','I','Injured','medical');
-- scouting records
insert into players(id, project_id, first_name, last_name, birth_year, source, pool_status) values
 ('00000000-0000-0000-0000-00000000aa01','00000000-0000-0000-0000-0000000000c9','Pacific Messi','Muhire',2015,'import','selected'),
 ('00000000-0000-0000-0000-00000000aa02','00000000-0000-0000-0000-0000000000c9','Mucyo Pacific','Muhire',2012,'import','observed'),
 ('00000000-0000-0000-0000-00000000aa03','00000000-0000-0000-0000-0000000000c9','Shemu Messi','Twubahimana',2016,'import','selected');
insert into camp_participants(camp_id, player_id, status, decision) values ('00000000-0000-0000-0000-0000000ca001','00000000-0000-0000-0000-00000000aa01','attended','selected'),
 ('00000000-0000-0000-0000-0000000ca002','00000000-0000-0000-0000-00000000aa02','attended',null),('00000000-0000-0000-0000-0000000ca001','00000000-0000-0000-0000-00000000aa03','attended','selected');
create temp table res(t text, ok boolean, note text);
create or replace function pg_temp.presence(team uuid, month text, names text[], cells text[] default array['60']) returns int language sql as $$
  select talent_apply_presence('00000000-0000-0000-0000-0000000000c9', team, jsonb_build_object('legend', jsonb_build_array(jsonb_build_object('code','ZZ','label','Sick at home'), jsonb_build_object('code','QQ','label','Something new')), 'months', jsonb_build_array(jsonb_build_object('month', month,
    'days', (select jsonb_agg(jsonb_build_object('day', month || '-' || lpad((i+4)::text,2,'0'), 'seq', 1, 'kind', 'training')) from generate_subscripts(cells,1) i),
    'rows', (select jsonb_agg(jsonb_build_object('name', n, 'cells', (select jsonb_agg(jsonb_build_object('d', i-1, 'v', case when n like 'X%' then cells[i] else '60' end)) from generate_subscripts(cells,1) i))) from unnest(names) n)))))
$$;
-- 1. a new squad row whose scouting record was selected at the national final → the scouting record
select pg_temp.presence('00000000-0000-0000-0000-00000000c613', '2026-09', array['MUHIRE PACIFIC (CM)','KWIZERA ENOCK (GK)','XAVIER NIYO (ST)'], array['60','U17','NT','A','OUT','OUT']);
insert into res select '1 squad row lands on the scouting record', exists (select 1 from team_players where team_id='00000000-0000-0000-0000-00000000c613' and player_id='00000000-0000-0000-0000-00000000aa01'), null;
insert into res select '1b status tony_squad', (select pool_status from players where id='00000000-0000-0000-0000-00000000aa01')='tony_squad', (select pool_status from players where id='00000000-0000-0000-0000-00000000aa01');
insert into res select '1c the other Pacific untouched', not exists (select 1 from team_players where player_id='00000000-0000-0000-0000-00000000aa02'), null;
-- 2. attendance: U17 counts, NT not expected, A absent, OUT → left
insert into res select '2 attendance of Xavier', (select (sessions, attended, other_team, selection, unexcused, not_expected) = (3,2,1,1,1,2) from team_summary('00000000-0000-0000-0000-00000000c613') s join players p on p.id=s.player_id where p.last_name='Xavier'),
  (select row(sessions, attended, other_team, selection, unexcused, not_expected, out_since)::text from team_summary('00000000-0000-0000-0000-00000000c613') s join players p on p.id=s.player_id where p.last_name='Xavier');
insert into res select '2b Xavier left the team and is released', (select tp.status='left' and tp.left_on='2026-09-09' and p.pool_status='released' from team_players tp join players p on p.id=tp.player_id where p.last_name='Xavier'), (select tp.status||' '||coalesce(tp.left_on::text,'-')||' '||p.pool_status from team_players tp join players p on p.id=tp.player_id where p.last_name='Xavier');
insert into res select '2c legend learned', (select class from attendance_codes where project_id='00000000-0000-0000-0000-0000000000c9' and code='ZZ')='medical' and (select class from attendance_codes where project_id='00000000-0000-0000-0000-0000000000c9' and code='QQ')='unknown', null;
-- 3. guests
select pg_temp.presence('00000000-0000-0000-0000-00000000c620', '2026-09', array['NIYONZIMA EGIDE (CB)','CYUZA EDDY (ST)']);
insert into res select '3 guest by first name → the U20 player', talent_match_player('00000000-0000-0000-0000-0000000000c9','EGIDE (U20)','00000000-0000-0000-0000-00000000c617') = (select id from players where project_id='00000000-0000-0000-0000-0000000000c9' and last_name='Niyonzima'), null;
create temp table g3 as select talent_match_player('00000000-0000-0000-0000-0000000000c9','ALPHA (U20)','00000000-0000-0000-0000-00000000c617') id;
insert into res select '3b unknown guest creates nobody', (select id from g3) is null and exists (select 1 from talent_unmatched where raw='ALPHA (U20)' and guest_team_id='00000000-0000-0000-0000-00000000c620') and not exists (select 1 from players where project_id='00000000-0000-0000-0000-0000000000c9' and first_name ilike 'alpha%'), null;
insert into res select '3c guest position is not U15', (talent_parse_name('IRANZI ELISA (GK) (U15)')).o_pos = 'GK', null;
-- 4. an existing split: squad record without camps + scouting twin selected → merged by the sweep
insert into players(id, project_id, first_name, last_name, source, pool_status, staff_notes) values ('00000000-0000-0000-0000-00000000bb03','00000000-0000-0000-0000-0000000000c9','Shemu','Twubahimana','import','tony_squad','Added from the Tony team files in the Talent folder');
insert into team_players(team_id, player_id) values ('00000000-0000-0000-0000-00000000c613','00000000-0000-0000-0000-00000000bb03');
-- 5. a ghost
insert into players(id, project_id, first_name, last_name, source, pool_status, staff_notes, created_at) values ('00000000-0000-0000-0000-00000000bb09','00000000-0000-0000-0000-0000000000c9','Egide','','import','tony_squad','Added from the Tony team files in the Talent folder', now() - interval '1 day');
select pathway_sweep('00000000-0000-0000-0000-0000000000c9');
insert into res select '4 split record joined to the scouting record', (select merged_into from players where id='00000000-0000-0000-0000-00000000bb03')='00000000-0000-0000-0000-00000000aa03' and exists (select 1 from team_players where player_id='00000000-0000-0000-0000-00000000aa03'), null;
insert into res select '4b entry route', (select entry_route from players where id='00000000-0000-0000-0000-00000000aa03')='scouting', (select entry_route from players where id='00000000-0000-0000-0000-00000000aa03');
insert into res select '5 ghost removed', not exists (select 1 from players where id='00000000-0000-0000-0000-00000000bb09'), null;
-- 6. the season as the season saw it
insert into res select '6 season_players status', (select string_agg(pool_status, ',' order by first_name) from season_players('00000000-0000-0000-0000-000000000c26')) = 'observed,tony_squad,tony_squad', (select string_agg(first_name||':'||pool_status, ',' order by first_name) from season_players('00000000-0000-0000-0000-000000000c26'));
insert into res select '6b overview', (select (o->>'players')::int = 3 and (o->>'selected')::int = 2 and (o->>'selected_in_squad')::int = 2 from season_overview('00000000-0000-0000-0000-000000000c26') o), (select season_overview('00000000-0000-0000-0000-000000000c26')::text);
-- 7. appearances from the TOTAL MATCH sheet
insert into matches(id, team_id, played_on, competition, opponent, goals_for, goals_against) values ('00000000-0000-0000-0000-0000000d0001','00000000-0000-0000-0000-00000000c613','2026-10-05','League','Young Boys',3,9);
insert into match_players(match_id, player_id, goals) values ('00000000-0000-0000-0000-0000000d0001','00000000-0000-0000-0000-00000000aa01',1);
select talent_apply_presence('00000000-0000-0000-0000-0000000000c9','00000000-0000-0000-0000-00000000c613', jsonb_build_object('months','[]'::jsonb,'appearances', jsonb_build_array(jsonb_build_object('date','2026-05-10','date_alt','2026-10-05','label','3-9 YOUNG BOYS (H) 15H','rows', jsonb_build_array(
  jsonb_build_object('n','MUHIRE PACIFIC (CM)','s','B','min',24), jsonb_build_object('n','KWIZERA ENOCK (GK)','s','S','min',90), jsonb_build_object('n','TWUBAHIMANA SHEMU','s','B','min',0), jsonb_build_object('n','XAVIER NIYO (ST)','s','NT','min',0))))));
insert into res select '7 appearances', (select string_agg(p.last_name||':'||s.matches||'/'||s.starts||'/'||s.sub_on||'/'||s.unused||'/'||s.match_minutes||'/'||s.goals, ' ' order by p.last_name) from team_summary('00000000-0000-0000-0000-00000000c613') s join players p on p.id=s.player_id) = 'Kwizera:1/1/0/0/90/0 Muhire:1/0/1/0/24/1 Twubahimana:0/0/0/1/0/0 Xavier:0/0/0/0/0/0',
  (select string_agg(p.last_name||':'||s.matches||'/'||s.starts||'/'||s.sub_on||'/'||s.unused||'/'||s.match_minutes||'/'||s.goals, ' ' order by p.last_name) from team_summary('00000000-0000-0000-0000-00000000c613') s join players p on p.id=s.player_id);
select t, ok, note from res order by t;
select case when bool_and(ok) then 'ALL PASS' else 'FAILURES: ' || string_agg(t, '; ') filter (where not ok) end from res;
rollback;
