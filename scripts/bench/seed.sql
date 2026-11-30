set session_replication_role = replica;
insert into organizations(id, name, slug) values ('00000000-0000-0000-0000-0000000000a1','Org','org') on conflict do nothing;
insert into projects(id, org_id, name, slug) values ('00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000a1','P1','p1'),('00000000-0000-0000-0000-0000000000b2','00000000-0000-0000-0000-0000000000a1','P2','p2');
insert into auth.users(id, email) values ('00000000-0000-0000-0000-0000000000c1','owner@x'),('00000000-0000-0000-0000-0000000000c2','staff@x'),('00000000-0000-0000-0000-0000000000c3','other@x'),('00000000-0000-0000-0000-0000000000c4','coach@x');
insert into profiles(id, username, role, status, project_id) values
 ('00000000-0000-0000-0000-0000000000c1','owner','owner','active','00000000-0000-0000-0000-0000000000b1'),
 ('00000000-0000-0000-0000-0000000000c2','staff','staff','active','00000000-0000-0000-0000-0000000000b1'),
 ('00000000-0000-0000-0000-0000000000c3','other','staff','active','00000000-0000-0000-0000-0000000000b2'),
 ('00000000-0000-0000-0000-0000000000c4','coach','coach','active','00000000-0000-0000-0000-0000000000b1');
insert into seasons(id, project_id, label) select md5('s'||p||i)::uuid, ('00000000-0000-0000-0000-0000000000b'||p)::uuid, '202'||i||'-202'||(i+1) from generate_series(1,2) p, generate_series(4,6) i;
insert into teams(id, project_id, season_id, name) select md5('t'||s.id||g)::uuid, s.project_id, s.id, g from seasons s, unnest(array['U13','U15','U17','U20']) g;
insert into players(id, project_id, first_name, last_name) select md5('pl'||p||i)::uuid, ('00000000-0000-0000-0000-0000000000b'||p)::uuid, 'F'||i, 'L'||i from generate_series(1,2) p, generate_series(1,120) i;
insert into team_players(team_id, player_id) select t.id, pl.id from teams t join lateral (select id, row_number() over (order by id) rn from players where project_id = t.project_id) pl on (pl.rn + ascii(right(t.name,1))) % 5 = 0;
insert into team_days(id, team_id, day, seq, kind) select gen_random_uuid(), t.id, date '2025-08-01' + (i/2), 1 + i%2, case when i%9=0 then 'match' else 'training' end from teams t, generate_series(0,239) i;
insert into attendance(day_id, player_id, minutes, code) select d.id, tp.player_id, case when random()<0.85 then 60 + (random()*30)::int end, null from team_days d join team_players tp on tp.team_id = d.team_id;
insert into matches(id, team_id, played_on, opponent, goals_for, goals_against) select gen_random_uuid(), t.id, date '2025-08-03' + i*4, 'Opp'||i, (random()*5)::int, (random()*3)::int from teams t, generate_series(1,70) i;
insert into match_players(match_id, player_id, minutes, goals, assists, yellow, red) select m.id, tp.player_id, 90, (random()*1.2)::int, (random()*1.1)::int, (random()*0.6)::int, 0 from matches m join team_players tp on tp.team_id = m.team_id where random() < 0.6;
insert into measurements(player_id, team_id, taken_on, metric, value) select tp.player_id, tp.team_id, d, m, round((random()*10+1)::numeric,3) from team_players tp, unnest(array[date '2025-09-07', date '2025-11-18', date '2026-05-19']) d, unnest(array['sprint_10m','sprint_20m','weight_kg','height_cm']) m where random() < 0.8;
insert into evaluations(player_id, season_id, grade) select distinct on (tp.player_id, t.season_id) tp.player_id, t.season_id, (array['A','B','C','D'])[1+(random()*3)::int] from team_players tp join teams t on t.id = tp.team_id where random() < 0.9;
set session_replication_role = origin;
analyze;
select (select count(*) from attendance) att, (select count(*) from team_days) days, (select count(*) from match_players) mp, (select count(*) from measurements) meas, (select count(*) from team_players) tp;
