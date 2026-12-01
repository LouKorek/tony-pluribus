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

set session_replication_role = replica;
insert into players(id, project_id, first_name, last_name, birth_year, source, pool_status) values ('00000000-0000-0000-0000-00000000fa04','00000000-0000-0000-0000-0000000000f9','Aime','Hakizimana',2010,'import','tony_squad'),('00000000-0000-0000-0000-00000000fa05','00000000-0000-0000-0000-0000000000f9','Bruno','Kwizera',2010,'import','tony_squad');
update players set name_key = public.talent_norm(first_name || ' ' || last_name) where id in ('00000000-0000-0000-0000-00000000fa04','00000000-0000-0000-0000-00000000fa05');
insert into team_players(team_id, player_id, status) values ('00000000-0000-0000-0000-00000000f617','00000000-0000-0000-0000-00000000fa04','active'),('00000000-0000-0000-0000-00000000f617','00000000-0000-0000-0000-00000000fa05','active');
set session_replication_role = origin;
insert into attendance(day_id, player_id, minutes, code) select d.id, '00000000-0000-0000-0000-00000000fa04', null, 'NT' from team_days d where d.team_id='00000000-0000-0000-0000-00000000f617' and (d.day in ('2026-10-06','2026-10-07','2026-10-20','2026-10-21')) on conflict do nothing;
insert into attendance(day_id, player_id, minutes, code) select d.id, '00000000-0000-0000-0000-00000000fa05', null, 'NT' from team_days d where d.team_id='00000000-0000-0000-0000-00000000f617' and (d.day in ('2026-10-06','2026-10-07')) on conflict do nothing;
select set_config('pluribus.system','on',true);
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
create temp table ids as select id, player_id, starts_on from nt_callups where project_id='00000000-0000-0000-0000-0000000000f9';
select set_config('pluribus.system','',true);
update nt_callups set nt_team='U15', team_guessed=false where player_id='00000000-0000-0000-0000-00000000fa01' and starts_on='2026-10-05';
insert into res select '1 another age group is chosen: confirmed, and still a call-up of the sheets', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa01') = 'attendance 2026-10-05→2026-10-10 U15 - s5 | attendance 2026-11-02→2026-11-04 U17? - s3', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa01');
update nt_callups set team_guessed=true where player_id='00000000-0000-0000-0000-00000000fa01' and starts_on='2026-10-05';
insert into res select '2 handed back to the guess: the age group of his age again', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa01') = 'attendance 2026-10-05→2026-10-10 U17? - s5 | attendance 2026-11-02→2026-11-04 U17? - s3', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa01');
update nt_callups set nt_team='U20', event='CECAFA' where player_id='00000000-0000-0000-0000-00000000fa01' and starts_on='2026-10-05';
insert into attendance(day_id, player_id, minutes, code) select d.id, '00000000-0000-0000-0000-00000000fa01', null, 'NT' from team_days d where d.team_id='00000000-0000-0000-0000-00000000f617' and (d.day in ('2026-10-12','2026-10-13')) on conflict do nothing;
select set_config('pluribus.system','on',true);
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
insert into res select '3 NT days filled in later lengthen a call-up a person completed', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa01') = 'attendance 2026-10-05→2026-10-13 U20 CECAFA s7 | attendance 2026-11-02→2026-11-04 U17? - s3', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa01');
insert into notification_once(key) values ('nt:00000000-0000-0000-0000-00000000fa01:2026-10-05') on conflict do nothing;
insert into attendance(day_id, player_id, minutes, code) select d.id, '00000000-0000-0000-0000-00000000fa01', null, 'NT' from team_days d where d.team_id='00000000-0000-0000-0000-00000000f617' and (d.day = '2026-10-03') on conflict do nothing;
select set_config('pluribus.system','on',true);
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
insert into res select '4 an earlier NT day appears: the same call-up moves, with what was written', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa01') = 'attendance 2026-10-03→2026-10-13 U20 CECAFA s8 | attendance 2026-11-02→2026-11-04 U17? - s3', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa01');
insert into res select '4b it is the same row and is not news again', (select c.starts_on = '2026-10-03' from nt_callups c join ids i on i.id = c.id where i.player_id='00000000-0000-0000-0000-00000000fa01' and i.starts_on='2026-10-05') and exists (select 1 from notification_once where key='nt:00000000-0000-0000-0000-00000000fa01:2026-10-03'), null;
select set_config('pluribus.system','',true);
update nt_callups set ends_on='2026-10-12' where player_id='00000000-0000-0000-0000-00000000fa02';
insert into attendance(day_id, player_id, minutes, code) select d.id, '00000000-0000-0000-0000-00000000fa02', null, 'NT' from team_days d where d.team_id='00000000-0000-0000-0000-00000000f617' and (d.day = '2026-10-08') on conflict do nothing;
select set_config('pluribus.system','on',true);
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
insert into res select '5 a person moves the dates: the call-up is his, the sheets only count', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa02') = 'manual 2026-10-06→2026-10-12 U17? - s3', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa02');
select set_config('pluribus.system','',true);
update nt_callups set nt_team='U15', event='AFCON camp' where player_id='00000000-0000-0000-0000-00000000fa04' and starts_on='2026-10-20';
insert into nt_appearances(project_id, player_id, callup_id, played_on, goals, assists) select '00000000-0000-0000-0000-0000000000f9','00000000-0000-0000-0000-00000000fa04', id, '2026-10-21', 0, 0 from nt_callups where player_id='00000000-0000-0000-0000-00000000fa04' and starts_on='2026-10-20';
insert into attendance(day_id, player_id, minutes, code) select d.id, '00000000-0000-0000-0000-00000000fa04', null, 'NT' from team_days d where d.team_id='00000000-0000-0000-0000-00000000f617' and (d.day in ('2026-10-12','2026-10-16')) on conflict do nothing;
select set_config('pluribus.system','on',true);
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
insert into res select '6 two call-ups grow into one: one row, with what was written on the other', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa04') = 'attendance 2026-10-06→2026-10-21 U15 AFCON camp s6', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa04');
insert into res select '6b the appearance hangs on the call-up that stayed', (select a.callup_id = c.id from nt_appearances a, nt_callups c where a.player_id='00000000-0000-0000-0000-00000000fa04' and c.player_id='00000000-0000-0000-0000-00000000fa04'), null;
select set_config('pluribus.system','',true);
update nt_callups set event='Camp' where player_id='00000000-0000-0000-0000-00000000fa01' and starts_on='2026-11-02';
insert into attendance(day_id, player_id, minutes, code) select d.id, '00000000-0000-0000-0000-00000000fa01', null, 'NT' from team_days d where d.team_id='00000000-0000-0000-0000-00000000f617' and (d.day in ('2026-10-18','2026-10-23','2026-10-28')) on conflict do nothing;
select set_config('pluribus.system','on',true);
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
insert into res select '6c both were written: the one at the first NT day stays', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa01') = 'attendance 2026-10-03→2026-11-04 U20 CECAFA s14', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa01');
update attendance set code='A' where player_id in ('00000000-0000-0000-0000-00000000fa04','00000000-0000-0000-0000-00000000fa05');
select set_config('pluribus.system','on',true);
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
insert into res select '7 the sheets stop showing it: kept as his own because he wrote what it was for', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa04') = 'manual 2026-10-06→2026-10-21 U15 AFCON camp s0', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa04');
insert into res select '7b ... and gone when nothing was written', not exists (select 1 from nt_callups where player_id='00000000-0000-0000-0000-00000000fa05'), null;
create temp table snap as select id, starts_on, ends_on, source, nt_team, team_guessed, event, sessions_missed from nt_callups where project_id='00000000-0000-0000-0000-0000000000f9';
select set_config('pluribus.system','on',true);
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
insert into res select '8 another run changes nothing', not exists ((select id, starts_on, ends_on, source, nt_team, team_guessed, event, sessions_missed from nt_callups where project_id='00000000-0000-0000-0000-0000000000f9') except (select * from snap)) and (select count(*) from snap) = (select count(*) from nt_callups where project_id='00000000-0000-0000-0000-0000000000f9'), null;
update attendance set code='NT' where player_id='00000000-0000-0000-0000-00000000fa05';
select set_config('pluribus.system','on',true);
select public.nt_derive('00000000-0000-0000-0000-0000000000f9');
update nt_callups set source='manual', nt_team='U15', team_guessed=false where player_id='00000000-0000-0000-0000-00000000fa05';
\i /tmp/pg/repair.sql
insert into res select '9 a call-up that became entered-here only by choosing an age group follows the sheets again', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa05') = 'attendance 2026-10-06→2026-10-07 U15 - s2', (select string_agg(source || ' ' || starts_on || '→' || coalesce(ends_on::text,'-') || ' ' || coalesce(nt_team,'-') || case when team_guessed then '?' else '' end || ' ' || coalesce(event,'-') || ' s' || sessions_missed, ' | ' order by starts_on) from nt_callups where player_id='00000000-0000-0000-0000-00000000fa05');

select case when ok then 'PASS' else 'FAIL' end || ' ' || t || coalesce('   → ' || note, '') from res order by t;
select case when bool_and(ok) then 'ALL PASS' else 'SOME FAILED' end from res;
rollback;
