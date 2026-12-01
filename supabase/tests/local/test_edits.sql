\set ON_ERROR_STOP 1
begin;
\set P '00000000-0000-0000-0000-0000000000b1'
\set U '00000000-0000-0000-0000-0000000000c1'
select id as team from teams where project_id=:'P' and name='U15' order by id limit 1 \gset
update teams set folder = 'Season 2026-2027/U15' where id = :'team';
delete from matches where team_id = :'team'; delete from team_days where team_id = :'team'; delete from team_players where team_id = :'team'; delete from measurements where team_id = :'team';
\set pres '{"months":[{"month":"2026-11","days":[{"day":"2026-11-02","seq":1,"kind":"training"},{"day":"2026-11-03","seq":1,"kind":"training"}],"rows":[{"name":"Edit Alpha","cells":[{"d":0,"v":"60"},{"d":1,"v":"60"}]},{"name":"Edit Beta","cells":[{"d":0,"v":"60"},{"d":1,"v":"A"}]}]}]}'
\set pres2 '{"months":[{"month":"2026-11","days":[{"day":"2026-11-02","seq":1,"kind":"training"},{"day":"2026-11-03","seq":1,"kind":"training"}],"rows":[{"name":"Edit Alpha","cells":[{"d":0,"v":"60"},{"d":1,"v":"45"}]},{"name":"Edit Beta","cells":[{"d":0,"v":"60"},{"d":1,"v":"A"}]}]}]}'
\set pres3 '{"months":[{"month":"2026-11","days":[{"day":"2026-11-02","seq":1,"kind":"training"},{"day":"2026-11-03","seq":1,"kind":"training"}],"rows":[{"name":"Edit Alpha","cells":[{"d":0,"v":"30"},{"d":1,"v":"45"}]},{"name":"Edit Beta","cells":[{"d":0,"v":"60"},{"d":1,"v":"A"}]}]}]}'
\set meas '{"metric_set":"speed","rows":[{"name":"Edit Alpha","values":[{"metric":"sprint_10m","value":"1.90","date":"2026-11-01"}]}]}'
\set sheet '{"competition":"Friendly","matches":[{"date":"2026-11-07"},{"date":"2026-11-08"}],"rows":[{"name":"Edit Alpha","stats":[{"m":0,"goals":2},{"m":1,"goals":1}]}]}'
select talent_apply_presence(:'P', :'team', :'pres'::jsonb) as a1, talent_apply_measurements(:'P', :'team', :'meas'::jsonb) as a2, talent_apply_matchstats(:'P', :'team', :'sheet'::jsonb) as a3 \gset
select id as pa from players where project_id=:'P' and name_key = talent_norm('Edit Alpha') limit 1 \gset
select id as pb from players where project_id=:'P' and name_key = talent_norm('Edit Beta') limit 1 \gset
select 'E0 edits after system load: ' || count(*) from manual_edits;
-- a person edits
select set_config('request.jwt.claim.sub', :'U', true), set_config('pluribus.system', '', true) \gset x
update attendance a set minutes = 30 from team_days d where d.id = a.day_id and d.team_id = :'team' and d.day = '2026-11-02' and a.player_id = :'pa';
delete from attendance a using team_days d where d.id = a.day_id and d.team_id = :'team' and d.day = '2026-11-02' and a.player_id = :'pb';
insert into team_days(team_id, day, seq, kind, label) values (:'team', '2026-11-05', 1, 'training', 'Extra');
insert into attendance(day_id, player_id, minutes) select id, :'pa', 90 from team_days where team_id = :'team' and day = '2026-11-05';
update measurements set value = 1.75 where team_id = :'team' and player_id = :'pa' and metric = 'sprint_10m';
update matches set goals_for = 3, goals_against = 1 where team_id = :'team' and played_on = '2026-11-07';
insert into matches(id, team_id, played_on, competition, opponent, goals_for, goals_against) values ('00000000-0000-0000-0000-00000000ee01', :'team', '2026-11-10', 'Friendly', 'Added by hand', 1, 0);
update match_players mp set goals = 5 from matches m where m.id = mp.match_id and m.team_id = :'team' and m.played_on = '2026-11-08' and mp.player_id = :'pa';
delete from team_players where team_id = :'team' and player_id = :'pb';
select 'E1 ' || string_agg(entity || ':' || coalesce(array_to_string(fields, ','), 'removed') || case when file_value is null then '(not in sheet)' else '' end, ' | ' order by entity, edited_at) from manual_edits where team_id = :'team';
-- the sheets are read again (one value changed in the sheet)
select set_config('request.jwt.claim.sub', '', true) \gset x
select talent_apply_presence(:'P', :'team', :'pres2'::jsonb) as a1, talent_apply_measurements(:'P', :'team', :'meas'::jsonb) as a2, talent_apply_matchstats(:'P', :'team', :'sheet'::jsonb) as a3 \gset
select 'S stale before reapply: ' || count(*) filter (where stale) || ' of ' || count(*) from manual_edits where team_id = :'team';
select 'R reapplied ' || manual_edits_reapply(:'P');
select 'A ' || string_agg(to_char(d.day, 'DD') || ':' || left(p.last_name || p.first_name, 9) || '=' || coalesce(a.minutes::text, a.code, '-'), ' ' order by d.day, p.name_key) from attendance a join team_days d on d.id = a.day_id join players p on p.id = a.player_id where d.team_id = :'team';
select 'D days ' || string_agg(to_char(day, 'DD') || coalesce('(' || label || ')', ''), ' ' order by day) from team_days where team_id = :'team';
select 'Q squad ' || count(*) || ' | sprint ' || (select value from measurements where team_id = :'team' and metric = 'sprint_10m') from team_players where team_id = :'team';
select 'M ' || string_agg(to_char(played_on, 'MMDD') || ' ' || opponent || ' ' || coalesce(goals_for::text, '?') || '-' || coalesce(goals_against::text, '?') || ' g' || coalesce((select sum(goals)::text from match_players mp where mp.match_id = m.id), '-'), ' # ' order by played_on) from matches m where team_id = :'team';
select 'F ' || string_agg(entity || ' has ' || coalesce(value::text, 'removed') || ' sheet ' || coalesce(file_value::text, 'none'), ' | ' order by entity, edited_at) from manual_edits where team_id = :'team' and entity in ('attendance', 'measurement');
-- the sheet catches up with one edit (Alpha 2 Nov = 30): that edit goes
select talent_apply_presence(:'P', :'team', :'pres3'::jsonb) as a1 \gset
select 'R2 reapplied ' || manual_edits_reapply(:'P') || ' | attendance edits left ' || (select count(*) from manual_edits where team_id = :'team' and entity = 'attendance');
-- "use the sheet's value" on the sprint
select set_config('request.jwt.claim.sub', :'U', true), set_config('pluribus.system', '', true) \gset x
select manual_edit_revert(id) from manual_edits where team_id = :'team' and entity = 'measurement';
select 'V sprint ' || (select value from measurements where team_id = :'team' and metric = 'sprint_10m') || ' | edits ' || count(*) from manual_edits where team_id = :'team' and entity = 'measurement';
-- a person sets a value back to the sheet's by hand: the edit goes
update matches set goals_for = null, goals_against = null where team_id = :'team' and played_on = '2026-11-07';
select 'B match edits ' || count(*) from manual_edits where team_id = :'team' and entity = 'match' and file_value is not null;
rollback;
