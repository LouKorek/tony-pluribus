\set ON_ERROR_STOP 1
begin;
create temp table res(t text, ok boolean, note text);
grant all on res to authenticated;
select count(*) as before from notifications where type = 'ai.unavailable' \gset
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c4', true);
insert into res select '1 a coach cannot raise it', public.ai_service_refused('credit') = false, null;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', true);
insert into res select '2 a made-up reason is refused', public.ai_service_refused('anything') = false, null;
insert into res select '3 the first refusal of the day tells', public.ai_service_refused('credit') = true, null;
insert into res select '4 the second one the same day does not', public.ai_service_refused('credit') = false, null;
reset role;
select set_config('request.jwt.claim.sub', '', true);
insert into res select '5 the owner and the admins were told, once', (select count(*) > 0 and count(*) = count(distinct user_id) and bool_and(title = 'The AI service is out of credit') from notifications where type = 'ai.unavailable'),
  (select count(*)::text || ' told, roles: ' || string_agg(distinct p.role::text, ',') from notifications n join profiles p on p.id = n.user_id where n.type = 'ai.unavailable');
insert into res select '5b nobody but the owner and the admins', not exists (select 1 from notifications n join profiles p on p.id = n.user_id where n.type = 'ai.unavailable' and p.role::text not in ('owner', 'admin')), null;
insert into res select '6 the document reader raises the other reason for every project', public.ai_service_refused('key') = true, null;
insert into res select '6b ... and it reached the owner', exists (select 1 from notifications where type = 'ai.unavailable' and title like '%key%'), null;
select case when ok then 'PASS' else 'FAIL' end || ' ' || t || coalesce('   → ' || note, '') from res order by t;
select case when bool_and(ok) then 'ALL PASS' else 'SOME FAILED' end from res;
rollback;
