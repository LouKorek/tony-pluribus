\set ON_ERROR_STOP 1
begin;
create temp table res(t text, ok boolean, note text);
grant all on res to authenticated;
select project_id as proj from profiles where id = '00000000-0000-0000-0000-0000000000c1' \gset
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c4', true);
select public.ai_usage_add('assistant', 'claude-opus-5-5', 1000, 0, 0, 1000);
insert into res select '1 a coach adds nothing and sees nothing', public.ai_usage_overview() is null, null;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', true);
insert into res select '1b ... nothing was counted', (public.ai_usage_overview()->>'used_usd')::numeric = 0, public.ai_usage_overview()::text;
-- one question on Opus: 10,000 fresh + 40,000 written to the cache + 100,000 read from it + 3,000 written
select public.ai_usage_add('assistant', 'claude-opus-5-5', 10000, 40000, 100000, 3000);
insert into res select '2 the cost of a question at the published prices', (select cost_usd from ai_usage order by id desc limit 1) = round((10000*4 + 40000*5 + 100000*0.20 + 3000*20) / 1000000.0, 6), (select cost_usd::text from ai_usage order by id desc limit 1);
select public.ai_usage_add('assistant', 'some-new-model', 1000, 0, 0, 100);
select public.ai_usage_add('nonsense', 'claude-opus-5-5', 1000, 0, 0, 100);
select public.ai_usage_add('assistant', 'claude-opus-5-5', 0, 0, 0, 0);
insert into res select '3 an unknown model is counted without a cost, nonsense and empty calls are not', (select count(*) = 2 and count(cost_usd) = 1 from ai_usage), (select count(*)::text from ai_usage);
insert into res select '4 the overview without a budget', (select (o->>'used_usd', o->>'unpriced', o->'budget', o->'cycle'->>'starts') = ('0.32', '1', 'null'::jsonb, to_char(date_trunc('month', (now() at time zone 'Africa/Kigali')), 'YYYY-MM-DD')) from public.ai_usage_overview() o), public.ai_usage_overview()::text;
reset role;
select set_config('request.jwt.claim.sub', '', true);
select public.ai_usage_add('documents', 'claude-sonnet-5-5', 20000, 0, 0, 500, :'proj');
insert into res select '5 the document reader counts for the project it reads for', (select (source, cost_usd) = ('documents', 0.045) from ai_usage order by id desc limit 1), null;
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c4', true);
do $$ begin begin perform public.ai_budget_set(10, 1); raise exception 'a coach set the budget'; exception when others then if sqlerrm = 'a coach set the budget' then raise; end if; end; end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', true);
select public.ai_budget_set(0.45, 1);
insert into res select '6 the budget is kept, and 80% was passed', (select (o->'budget'->>'monthly_usd')::numeric = 0.45 from public.ai_usage_overview() o), null;
reset role;
insert into res select '6b the owner heard about 80%, once', (select count(*) = 1 and bool_and(title like '%80%%') from notifications where type = 'ai.budget'), (select string_agg(title, ' | ') from notifications where type = 'ai.budget');
set local role authenticated;
select public.ai_usage_add('assistant', 'claude-opus-5-5', 0, 0, 0, 5000);
select public.ai_usage_add('assistant', 'claude-opus-5-5', 0, 0, 0, 5000);
reset role;
insert into res select '7 ... and about passing the amount, once', (select count(*) = 2 and count(*) filter (where title like '%passed%') = 1 from notifications where type = 'ai.budget'), (select string_agg(title, ' | ') from notifications where type = 'ai.budget');
set local role authenticated;
insert into res select '8 by source, by day and the forecast', (select jsonb_array_length(o->'by_source') = 2 and (o->'by_source'->0->>'source') = 'assistant' and jsonb_array_length(o->'by_day') = extract(day from (now() at time zone 'Africa/Kigali'))::int
     and (o->>'forecast_usd')::numeric >= (o->>'used_usd')::numeric and (o->>'used_usd')::numeric = 0.57 from public.ai_usage_overview() o), public.ai_usage_overview()::text;
select public.ai_budget_set(null);
insert into res select '9 no amount removes the budget', (public.ai_usage_overview()->'budget') = 'null'::jsonb, null;
reset role;
-- the month of the count, with a reset day in the middle of the month
insert into ai_budget(project_id, monthly_usd, reset_day) values (:'proj', 100, 15);
insert into res select '10 the month runs from the reset day', (select (starts, ends) = (date '2026-11-15', date '2026-12-15') from public.ai_cycle(:'proj', date '2026-11-30'))
   and (select (starts, ends) = (date '2026-12-15', date '2027-01-15') from public.ai_cycle(:'proj', date '2027-01-03')), (select starts || '→' || ends from public.ai_cycle(:'proj', date '2027-01-03'));
select case when ok then 'PASS' else 'FAIL' end || ' ' || t || coalesce('   → ' || note, '') from res order by (regexp_replace(t, '\D.*', ''))::int, t;
select case when bool_and(ok) then 'ALL PASS' else 'SOME FAILED' end from res;
rollback;
