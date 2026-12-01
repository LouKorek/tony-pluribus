\set ON_ERROR_STOP 1
begin;
set session_replication_role = replica;
insert into projects(id, org_id, name, slug) values ('00000000-0000-0000-0000-0000000000f9','00000000-0000-0000-0000-0000000000a1','T','tf9');
insert into seasons(id, project_id, label) values ('00000000-0000-0000-0000-000000000f26','00000000-0000-0000-0000-0000000000f9','2026-2027');
insert into teams(id, project_id, season_id, name, sort) values ('00000000-0000-0000-0000-00000000f617','00000000-0000-0000-0000-0000000000f9','00000000-0000-0000-0000-000000000f26','U17',3);
insert into players(id, project_id, first_name, last_name, birth_year, source, pool_status) values
 ('00000000-0000-0000-0000-00000000fa01','00000000-0000-0000-0000-0000000000f9','Eric','Mugisha',2010,'import','tony_squad'),
 ('00000000-0000-0000-0000-00000000fa02','00000000-0000-0000-0000-0000000000f9','Jean Paul','Niyonzima',2009,'import','tony_squad'),
 ('00000000-0000-0000-0000-00000000fa03','00000000-0000-0000-0000-0000000000f9','Kevin','Outsider',2010,'import','observed');
update players set name_key = public.talent_norm(first_name || ' ' || last_name) where project_id = '00000000-0000-0000-0000-0000000000f9';
insert into team_players(team_id, player_id, status) values ('00000000-0000-0000-0000-00000000f617','00000000-0000-0000-0000-00000000fa01','active'),('00000000-0000-0000-0000-00000000f617','00000000-0000-0000-0000-00000000fa02','active');
insert into attendance_codes(project_id, code, label, class) values ('00000000-0000-0000-0000-0000000000f9','NT','National team','selection') on conflict do nothing;
insert into team_days(id, team_id, day, seq, kind) select ('00000000-0000-0000-0000-0000000fd' || lpad(g::text, 3, '0'))::uuid, '00000000-0000-0000-0000-00000000f617', date '2026-10-01' + g, 1, 'training' from generate_series(0, 40) g;
-- Eric: NT on 5-9 Oct and again 2-4 Nov (two call-ups); Jean Paul: NT on 6-7 Oct
insert into attendance(day_id, player_id, minutes, code) select d.id, '00000000-0000-0000-0000-00000000fa01', null, 'NT' from team_days d where d.team_id='00000000-0000-0000-0000-00000000f617' and (d.day between '2026-10-05' and '2026-10-09' or d.day between '2026-11-02' and '2026-11-04');
insert into attendance(day_id, player_id, minutes, code) select d.id, '00000000-0000-0000-0000-00000000fa02', null, 'nt' from team_days d where d.team_id='00000000-0000-0000-0000-00000000f617' and d.day between '2026-10-06' and '2026-10-07';
insert into team_match_sheets(team_id, day, label, rows) values ('00000000-0000-0000-0000-00000000f617', '2026-10-10', '1-0 vs X', '[{"n":"MUGISHA Eric (CM)","s":"NT","min":null},{"n":"NIYONZIMA Jean Paul","s":"S","min":90}]');
insert into talent_files(id, project_id, path, parent, name, is_folder, ext, size, modified_at, item_id) values
 ('00000000-0000-0000-0000-0000000ff001','00000000-0000-0000-0000-0000000000f9','National Team/National Team - Tony players.xlsx','National Team','National Team - Tony players.xlsx',false,'xlsx',1000,now(),'n1');
insert into sync_state(project_id, cron_token) values ('00000000-0000-0000-0000-0000000000f9','tokf') on conflict do nothing;
set session_replication_role = origin;
select set_config('pluribus.system','on',true);
create temp table res(t text, ok boolean, note text);

insert into res select '0 the workbook in the folder is recognised', public.talent_content_kind('National Team/National Team - Tony players.xlsx', 'xlsx') = 'national' and public.talent_content_kind('National Team/letter.pdf', 'pdf') is null, null;
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
insert into res select '1 three call-ups from the sheets', (select string_agg(p.last_name || ' ' || c.starts_on || '→' || c.ends_on || ' s' || c.sessions_missed || ' m' || c.matches_missed || ' ' || c.nt_team || case when c.team_guessed then '?' else '' end, ' | ' order by p.last_name, c.starts_on)
    from nt_callups c join players p on p.id = c.player_id where c.project_id='00000000-0000-0000-0000-0000000000f9')
  = 'Mugisha 2026-10-05→2026-10-10 s5 m1 U17? | Mugisha 2026-11-02→2026-11-04 s3 m0 U17? | Niyonzima 2026-10-06→2026-10-07 s2 m0 U17?',
  (select string_agg(p.last_name || ' ' || c.starts_on || '→' || c.ends_on || ' s' || c.sessions_missed || ' m' || c.matches_missed || ' ' || coalesce(c.nt_team,'-') || case when c.team_guessed then '?' else '' end, ' | ' order by p.last_name, c.starts_on) from nt_callups c join players p on p.id = c.player_id where c.project_id='00000000-0000-0000-0000-0000000000f9');
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
insert into res select '1b a second run changes nothing', (select count(*) from nt_callups where project_id='00000000-0000-0000-0000-0000000000f9') = 3, null;

-- 2 · a person chooses the age group and writes what it was for: kept, and the dates stay with the sheets
select set_config('pluribus.system','',true);
update nt_callups set nt_team = 'U20', event = 'CECAFA U20' where player_id = '00000000-0000-0000-0000-00000000fa01' and starts_on = '2026-11-02';
select set_config('pluribus.system','on',true);
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
insert into res select '2 the edited call-up still follows the sheets, confirmed and kept once', (select (source, team_guessed, nt_team, event, sessions_missed) = ('attendance', false, 'U20', 'CECAFA U20', 3) from nt_callups where player_id = '00000000-0000-0000-0000-00000000fa01' and starts_on = '2026-11-02')
   and (select count(*) from nt_callups where player_id = '00000000-0000-0000-0000-00000000fa01') = 2, (select string_agg(source || ' ' || starts_on, ',') from nt_callups where player_id = '00000000-0000-0000-0000-00000000fa01');

-- 3 · the workbook: its row replaces the window from the sheets, appearances hang on it, an unknown name waits
select public.talent_apply('00000000-0000-0000-0000-0000000ff001', 'national', '{"callups":[
  {"player":"MUGISHA Eric","nt_team":"Rwanda U-17","event":"AFCON U17 qualifiers","from":"2026-10-04","to":"2026-10-11","status":"Joined","notes":"Kigali"},
  {"player":"Niyonzima J. Paul","nt_team":"","event":"Camp","from":"2026-12-01","to":"","status":"standby"},
  {"player":"Somebody Unknown","nt_team":"U17","event":"Camp","from":"2026-12-01","to":"2026-12-05","status":""},
  {"player":"Kevin Outsider","nt_team":"U17","event":"Camp","from":"2026-12-01","to":"2026-12-05","status":""}],
 "appearances":[{"player":"Mugisha Eric","date":"2026-10-08","nt_team":"U17","opponent":"Uganda U17","competition":"AFCON U17 qualifiers","started":"Yes","minutes":"78","goals":"1","assists":"0"}]}'::jsonb);
insert into res select '3 Eric: the workbook row took the October window', (select string_agg(source || ' ' || starts_on || ' ' || coalesce(event, '-') || ' ' || nt_team || ' ' || status || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id = '00000000-0000-0000-0000-00000000fa01')
  = 'sheet 2026-10-04 AFCON U17 qualifiers U17 joined s5 | attendance 2026-11-02 CECAFA U20 U20 joined s3', (select string_agg(source || ' ' || starts_on || ' ' || coalesce(event, '-') || ' ' || nt_team || ' ' || status || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id = '00000000-0000-0000-0000-00000000fa01');
insert into res select '3b Jean Paul: related name found, standby, age group guessed', (select (status, team_guessed, nt_team) = ('standby', true, 'U17') from nt_callups where player_id = '00000000-0000-0000-0000-00000000fa02' and starts_on = '2026-12-01'), (select string_agg(status || ' ' || coalesce(nt_team, '-'), ',') from nt_callups where player_id = '00000000-0000-0000-0000-00000000fa02');
insert into res select '3c the appearance hangs on the call-up', (select (a.started, a.minutes, a.goals, c.event) = (true, 78, 1, 'AFCON U17 qualifiers') from nt_appearances a join nt_callups c on c.id = a.callup_id where a.player_id = '00000000-0000-0000-0000-00000000fa01'), null;
insert into res select '3d names outside the squads wait (the unknown one and the scouted boy)', (select string_agg(raw, ',' order by raw) from nt_unmatched where project_id='00000000-0000-0000-0000-0000000000f9') = 'Kevin Outsider,Somebody Unknown', (select string_agg(raw, ',' order by raw) from nt_unmatched where project_id='00000000-0000-0000-0000-0000000000f9');
select public.talent_apply('00000000-0000-0000-0000-0000000ff001', 'national', '{"callups":[{"player":"MUGISHA Eric","nt_team":"U17","event":"AFCON U17 qualifiers","from":"2026-10-04","to":"2026-10-11","status":"Joined"}],"appearances":[]}'::jsonb);
insert into res select '3e reading the workbook again does not double anything', (select count(*) from nt_callups where project_id='00000000-0000-0000-0000-0000000000f9' and source='sheet') = 1 and (select count(*) from nt_appearances where project_id='00000000-0000-0000-0000-0000000000f9') = 0 and (select count(*) from nt_unmatched where project_id='00000000-0000-0000-0000-0000000000f9') = 0, null;
insert into res select '3f Jean Paul keeps his October window from the sheets', exists (select 1 from nt_callups where player_id = '00000000-0000-0000-0000-00000000fa02' and source = 'attendance' and starts_on = '2026-10-06'), null;

-- 4 · his card, Review, and the news
insert into res select '4 the player card', (select (j->>'callups', j->>'days', j->>'sessions_missed', j->'teams') = ('2', '11', '8', '["U17", "U20"]'::jsonb) from public.player_national('00000000-0000-0000-0000-00000000fa01') j), public.player_national('00000000-0000-0000-0000-00000000fa01')::text;
insert into nt_unmatched(project_id, raw) values ('00000000-0000-0000-0000-0000000000f9', 'Mugisha E.');
select public.review_run('00000000-0000-0000-0000-0000000000f9');
insert into res select '4b Review asks who the name is, with the candidate', (select data->'candidates'->0->>'name' from review_items where project_id='00000000-0000-0000-0000-0000000000f9' and kind='nt_unmatched_name' and status='open') = 'Eric MUGISHA', (select data::text from review_items where project_id='00000000-0000-0000-0000-0000000000f9' and kind='nt_unmatched_name');
select public.review_tick(true);
insert into res select '4c the tick with news runs clean', true, null;

select case when ok then 'PASS' else 'FAIL' end || ' ' || t || coalesce('   → ' || note, '') from res order by t;
select case when bool_and(ok) then 'ALL PASS' else 'SOME FAILED' end from res;
rollback;
