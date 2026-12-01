\set ON_ERROR_STOP 1
begin;
\set P '00000000-0000-0000-0000-0000000000b1'
\set U '00000000-0000-0000-0000-0000000000c1'
select id as team from teams where project_id=:'P' and name='U15' order by id limit 1 \gset
update teams set folder = 'Season 2026-2027/U15' where id = :'team';
delete from matches where team_id = :'team'; delete from team_days where team_id = :'team'; delete from team_players where team_id = :'team';
\set pres '{"months":[{"month":"2026-11","days":[{"day":"2026-11-02","seq":1,"kind":"training"},{"day":"2026-11-03","seq":1,"kind":"training"}],"rows":[{"name":"Edit Alpha","cells":[{"d":0,"v":"60"},{"d":1,"v":"60"}]},{"name":"Edit Beta","cells":[{"d":0,"v":"60"},{"d":1,"v":"A"}]}]}]}'
\set sheet '{"competition":"Friendly","matches":[{"number":1,"opponent":"HOPE","goals_for":2,"goals_against":0},{"number":2,"opponent":"YVES","goals_for":1,"goals_against":1}],"rows":[{"name":"Edit Alpha","stats":[{"m":0,"goals":2},{"m":1,"goals":1}]}]}'
select talent_apply_presence(:'P', :'team', :'pres'::jsonb) as a1, talent_apply_matchstats(:'P', :'team', :'sheet'::jsonb) as a3 \gset
select id as pb from players where project_id=:'P' and name_key = talent_norm('Edit Beta') limit 1 \gset
update team_players set slot = 7, notes = 'keeps' where team_id = :'team' and player_id = :'pb';
select set_config('request.jwt.claim.sub', :'U', true), set_config('pluribus.system', '', true) \gset x
delete from matches where team_id = :'team' and number = 1;
delete from team_days where team_id = :'team' and day = '2026-11-03';
delete from team_players where team_id = :'team' and player_id = :'pb';
select 'E ' || string_agg(entity || ' children ' || jsonb_array_length(removed->'children') || ' sheet ' || (file_value is not null), ' | ' order by entity) from manual_edits where team_id = :'team';
select set_config('request.jwt.claim.sub', '', true) \gset x
select talent_apply_presence(:'P', :'team', :'pres'::jsonb) as a1, talent_apply_matchstats(:'P', :'team', :'sheet'::jsonb) as a3 \gset
select 'R ' || manual_edits_reapply(:'P');
select 'S after reading again: matches ' || (select count(*) from matches where team_id = :'team') || ' days ' || (select count(*) from team_days where team_id = :'team') || ' squad ' || (select count(*) from team_players where team_id = :'team') || ' edits ' || (select count(*) from manual_edits where team_id = :'team');
select set_config('request.jwt.claim.sub', :'U', true), set_config('pluribus.system', '', true) \gset x
select manual_edit_revert(id) from manual_edits where team_id = :'team';
select 'V put back: matches ' || (select string_agg(number || ' ' || opponent || ' g' || coalesce((select sum(goals)::text from match_players mp where mp.match_id = m.id), '-'), ', ' order by number) from matches m where team_id = :'team')
  || ' | days ' || (select string_agg(to_char(day, 'DD') || '(' || (select count(*) from attendance a where a.day_id = d.id) || ')', ' ' order by day) from team_days d where team_id = :'team')
  || ' | beta slot ' || (select slot || ' ' || notes from team_players where team_id = :'team' and player_id = :'pb') || ' | edits ' || (select count(*) from manual_edits where team_id = :'team');
-- the number rule: an old row with the same number and no report is not adopted
insert into matches(team_id, number, competition, opponent, goals_for, goals_against, created_at) values (:'team', 2, 'Friendly', 'STALE OLD', 9, 9, now() - interval '30 days');
select set_config('request.jwt.claim.sub', '', true) \gset x
select talent_apply_matchstats(:'P', :'team', :'sheet'::jsonb) as a3 \gset
select 'N ' || string_agg(number || ' ' || opponent, ', ' order by number, opponent) from matches where team_id = :'team';
rollback;
