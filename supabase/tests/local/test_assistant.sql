\set ON_ERROR_STOP 1
create temp table if not exists res(t text, ok boolean, note text);
grant all on res to authenticated;
-- each case is its own transaction, as each request is on the server
create or replace function pg_temp.try(p_user uuid, p_q text, p_limit int default 200) returns text language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  begin
    v := public.assistant_sql(p_q, p_limit);
    return 'ok ' || (v->>'count') || case when (v->>'more')::boolean then '+' else '' end;
  exception when others then return 'ERR ' || sqlerrm; end;
end $$;
begin; set local role authenticated; insert into res select '1 a plain select', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select id, label from seasons order by label') like 'ok %', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select id, label from seasons order by label'); commit;
begin; set local role authenticated; insert into res select '2 the row cap', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select generate_series(1, 50) n', 10) = 'ok 10+', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select generate_series(1, 50) n', 10); commit;
begin; set local role authenticated; insert into res select '3 a WITH query and a trailing semicolon', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'with x as (select 1 a) select * from x;') = 'ok 1', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'with x as (select 1 a) select * from x;'); commit;
begin; set local role authenticated; insert into res select '4 two statements refused', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select 1; select 2') like 'ERR One statement%', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select 1; select 2'); commit;
begin; set local role authenticated; insert into res select '5 not a select refused', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'update players set first_name = ''x''') like 'ERR Only SELECT%', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'update players set first_name = ''x'''); commit;
begin; set local role authenticated; insert into res select '6 the secrets table refused', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select cron_token from sync_state') like 'ERR That table%', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select cron_token from sync_state'); commit;
begin; set local role authenticated; insert into res select '7 the auth schema refused', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select email from auth.users') like 'ERR That schema%', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select email from auth.users'); commit;
begin; set local role authenticated; insert into res select '8 a function that writes cannot write', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select public.review_refresh()') ~ 'ERR .*read-only', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select public.review_refresh()'); commit;
begin; set local role authenticated; insert into res select '9 a writing CTE cannot write', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'with d as (delete from review_items returning 1) select count(*) from d') like 'ERR %', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'with d as (delete from review_items returning 1) select count(*) from d'); commit;
begin; set local role authenticated; insert into res select '10 settings functions refused', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select set_config(''pluribus.system'', ''on'', false)') like 'ERR That function%', null; commit;
begin; set local role authenticated; insert into res select '11 comments refused', pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select 1 -- x') like 'ERR Comments%', null; commit;
begin; set local role authenticated; insert into res select '12 the coach sees his rows only: fewer players than the owner', (select split_part(pg_temp.try('00000000-0000-0000-0000-0000000000c4', 'select id from players', 5000), ' ', 2)) is distinct from (select split_part(pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select id from players', 5000), ' ', 2)),
  pg_temp.try('00000000-0000-0000-0000-0000000000c4', 'select id from players', 5000) || ' vs ' || pg_temp.try('00000000-0000-0000-0000-0000000000c1', 'select id from players', 5000); commit;
begin; set local role authenticated; select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', true) \gset x
insert into res select '13 the context', (select public.assistant_context() ?& array['user', 'seasons', 'teams_now', 'review_open']), left(public.assistant_context()::text, 200); commit;
insert into res select '14 nothing was changed', (select count(*) from review_items) > 0, (select count(*)::text from review_items);
select case when ok then 'PASS' else 'FAIL' end || ' ' || t || coalesce('   → ' || note, '') from res order by (regexp_replace(t, '\D.*', ''))::int;
select case when bool_and(ok) then 'ALL PASS' else 'SOME FAILED' end from res;
drop table res;
