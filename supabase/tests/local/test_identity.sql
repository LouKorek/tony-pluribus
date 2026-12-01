\set ON_ERROR_STOP 1
begin;
set session_replication_role = replica;
-- a clean project with three seasons of U20
insert into projects(id, org_id, name, slug) values ('00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-0000000000a1','T','t9');
insert into seasons(id, project_id, label) values ('00000000-0000-0000-0000-000000000e24','00000000-0000-0000-0000-0000000000b9','2024-2025'),('00000000-0000-0000-0000-000000000e25','00000000-0000-0000-0000-0000000000b9','2025-2026'),('00000000-0000-0000-0000-000000000e26','00000000-0000-0000-0000-0000000000b9','2026-2027');
insert into teams(id, project_id, season_id, name, folder) values
 ('00000000-0000-0000-0000-000000000f24','00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-000000000e24','U20-U17','Season 2024-2025/U20-U17 Team'),
 ('00000000-0000-0000-0000-000000000f25','00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-000000000e25','U20','Season 2025-2026/U20 Team'),
 ('00000000-0000-0000-0000-000000000f26','00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-000000000e26','U20 · 2nd Division','Season 2026-2027/U20'),
 ('00000000-0000-0000-0000-000000000f13','00000000-0000-0000-0000-0000000000b9','00000000-0000-0000-0000-000000000e26','U13','Season 2026-2027/U13');
set session_replication_role = origin;
create temp table res(t text, ok boolean, note text);
create or replace function pg_temp.presence(team uuid, month text, names text[]) returns int language sql as $$
  select talent_apply_presence('00000000-0000-0000-0000-0000000000b9', team, jsonb_build_object('months', jsonb_build_array(jsonb_build_object('month', month,
    'days', jsonb_build_array(jsonb_build_object('day', month || '-05', 'seq', 1, 'kind', 'training')),
    'rows', (select jsonb_agg(jsonb_build_object('name', n, 'cells', jsonb_build_array(jsonb_build_object('d', 0, 'v', '60')))) from unnest(names) n)))))
$$;
create or replace function pg_temp.keys(names text[]) returns void language sql as $$
  select set_config('pluribus.file_keys', (select string_agg(talent_norm((talent_parse_name(n)).o_name), '|') from unnest(names) n), true); select $$;
-- season 24-25 uses nicknames; 25-26 full names; 26-27 full name plus nickname with an accent
select pg_temp.keys(array['Mbappe (OM)','Eliades (OM)','Shema (RB)','Cedrick (W)','Olivier (CM)']);
select pg_temp.presence('00000000-0000-0000-0000-000000000f24', '2024-09', array['Mbappe (OM)','Eliades (OM)','Shema (RB)','Cedrick (W)','Olivier (CM)']);
select pg_temp.keys(array['DUSHIME JEAN CLAUDE (OM / W)','NUWAYO ELIADES (OM)','Shema (RB)','SHEMA DERICK (OM)','IRADUKUNDA CEDRICK (W)','NGABOYISHEMA CEDRICK (CB)','RUTIKANGA NYATANYI YVAN LUC (W)']);
select pg_temp.presence('00000000-0000-0000-0000-000000000f25', '2025-09', array['DUSHIME JEAN CLAUDE (OM / W)','NUWAYO ELIADES (OM)','Shema (RB)','SHEMA DERICK (OM)','IRADUKUNDA CEDRICK (W)','NGABOYISHEMA CEDRICK (CB)','RUTIKANGA NYATANYI YVAN LUC (W)']);
select pg_temp.keys(array['DUSHIME Jean Claude Mbappé','NUWAYO Eliades Teacher','RUTIKANGA Nyatanyi Yvan Luc']);
select pg_temp.presence('00000000-0000-0000-0000-000000000f26', '2026-09', array['DUSHIME Jean Claude Mbappé','NUWAYO Eliades Teacher','RUTIKANGA Nyatanyi Yvan Luc']);
-- a different boy nicknamed Mbappe in the U13 must not become the U20 player
update players set birth_year = 2009 where project_id = '00000000-0000-0000-0000-0000000000b9' and name_key = 'claude dushime jean';
select pg_temp.keys(array['Mbappe','KWIZERA ENOCK']);
select pg_temp.presence('00000000-0000-0000-0000-000000000f13', '2026-09', array['Mbappe','KWIZERA ENOCK']);
select set_config('pluribus.file_keys', '', true);
select talent_apply_evaluations('00000000-0000-0000-0000-0000000000b9', '{"season":"2025-2026","rows":[{"name":"DUSHIME Jean Claude Mbappé","grade":"A"},{"name":"Dushime Claude","grade":"A"},{"name":"NUWAYO ELIADES","grade":"C"}]}');
select string_agg(trim(last_name||' '||first_name) || ' {' || (select count(*) from team_players tp where tp.player_id=p.id) || 't ' || (select count(*) from attendance a where a.player_id=p.id) || 'a}', E'\n' order by name_key) as "players after imports" from players p where project_id='00000000-0000-0000-0000-0000000000b9' and merged_into is null;
select keep_name || '  <=  ' || drop_name as "repair pairs" from tony_identity_pairs('00000000-0000-0000-0000-0000000000b9');
select 'merged: ' || tony_identity_merge('00000000-0000-0000-0000-0000000000b9') as merged; select 'now: ' || count(*) || ' players' as "check" from players where project_id='00000000-0000-0000-0000-0000000000b9' and merged_into is null;
select string_agg(trim(last_name||' '||first_name) || ' {' || (select string_agg(right(s.label,2)||t.name, ',' order by s.label) from team_players tp join teams t on t.id=tp.team_id join seasons s on s.id=t.season_id where tp.player_id=p.id) || ' · ' || (select count(*) from attendance a where a.player_id=p.id) || 'a ' || (select count(*) from evaluations e where e.player_id=p.id) || 'e}', E'\n' order by name_key) as "players after merge" from players p where project_id='00000000-0000-0000-0000-0000000000b9' and merged_into is null;
select name_key || ' -> ' || (select trim(last_name||' '||first_name) from players where id = a.player_id) || ' (' || source || ')' as aliases from player_aliases a where project_id='00000000-0000-0000-0000-0000000000b9' order by 1;
-- reading the 24-25 file again must not bring the nicknames back as new players
select pg_temp.keys(array['Mbappe (OM)','Eliades (OM)','Shema (RB)','Cedrick (W)','Olivier (CM)']);
select pg_temp.presence('00000000-0000-0000-0000-000000000f24', '2024-09', array['Mbappe (OM)','Eliades (OM)','Shema (RB)','Cedrick (W)','Olivier (CM)']);
select 're-read 24-25: ' || count(*) || ' players' as "check" from players p where project_id='00000000-0000-0000-0000-0000000000b9' and merged_into is null;
rollback;
