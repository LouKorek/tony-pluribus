\set ON_ERROR_STOP 1
begin;
set session_replication_role = replica;
insert into projects(id, org_id, name, slug) values ('00000000-0000-0000-0000-0000000000d9','00000000-0000-0000-0000-0000000000a1','T','td9');
insert into seasons(id, project_id, label) values ('00000000-0000-0000-0000-000000000d25','00000000-0000-0000-0000-0000000000d9','2025-2026'),('00000000-0000-0000-0000-000000000d26','00000000-0000-0000-0000-0000000000d9','2026-2027');
insert into regions(id, project_id, name) values ('00000000-0000-0000-0000-0000000000e1','00000000-0000-0000-0000-0000000000d9','East');
insert into districts(id, project_id, region_id, name) values ('00000000-0000-0000-0000-0000000000e2','00000000-0000-0000-0000-0000000000d9','00000000-0000-0000-0000-0000000000e1','Kayonza');
insert into teams(id, project_id, season_id, name, sort) values ('00000000-0000-0000-0000-00000000d613','00000000-0000-0000-0000-0000000000d9','00000000-0000-0000-0000-000000000d26','U13',1);
insert into camps(id, project_id, season_id, stage, name, status, district_id, region_id, starts_on) values
 ('00000000-0000-0000-0000-0000000da001','00000000-0000-0000-0000-0000000000d9','00000000-0000-0000-0000-000000000d26','district','Kayonza camp','published','00000000-0000-0000-0000-0000000000e2',null,'2026-08-01'),
 ('00000000-0000-0000-0000-0000000da002','00000000-0000-0000-0000-0000000000d9','00000000-0000-0000-0000-000000000d26','province_final','East final','published',null,'00000000-0000-0000-0000-0000000000e1','2026-09-01'),
 ('00000000-0000-0000-0000-0000000da003','00000000-0000-0000-0000-0000000000d9','00000000-0000-0000-0000-000000000d26','national_final','National final','published',null,null,'2026-10-01'),
 ('00000000-0000-0000-0000-0000000da004','00000000-0000-0000-0000-0000000000d9','00000000-0000-0000-0000-000000000d25','district','Old camp','published','00000000-0000-0000-0000-0000000000e2',null,'2025-08-01');
insert into players(id, project_id, first_name, last_name, birth_year, source, pool_status) values
 ('00000000-0000-0000-0000-00000000da01','00000000-0000-0000-0000-0000000000d9','Aa','One',2014,'import','observed'),   -- district not selected
 ('00000000-0000-0000-0000-00000000da02','00000000-0000-0000-0000-0000000000d9','Bb','Two',2014,'import','observed'),   -- district selected, missing at province
 ('00000000-0000-0000-0000-00000000da03','00000000-0000-0000-0000-0000000000d9','Cc','Three',2014,'import','observed'), -- to province, selected, missing at national
 ('00000000-0000-0000-0000-00000000da04','00000000-0000-0000-0000-0000000000d9','Dd','Four',2014,'import','observed'),  -- all the way, selected, in squad, returning
 ('00000000-0000-0000-0000-00000000da05','00000000-0000-0000-0000-0000000000d9','Ee','Five',2014,'import','observed'),  -- national not selected
 ('00000000-0000-0000-0000-00000000da06','00000000-0000-0000-0000-0000000000d9','Ff','Six',2014,'import','observed');   -- national absent, no district row
insert into camp_participants(camp_id, player_id, status, decision) values
 ('00000000-0000-0000-0000-0000000da001','00000000-0000-0000-0000-00000000da01','attended','not_selected'),
 ('00000000-0000-0000-0000-0000000da001','00000000-0000-0000-0000-00000000da02','attended','selected'),
 ('00000000-0000-0000-0000-0000000da001','00000000-0000-0000-0000-00000000da03','attended','selected'),
 ('00000000-0000-0000-0000-0000000da002','00000000-0000-0000-0000-00000000da03','attended','selected'),
 ('00000000-0000-0000-0000-0000000da001','00000000-0000-0000-0000-00000000da04','attended','selected'),
 ('00000000-0000-0000-0000-0000000da002','00000000-0000-0000-0000-00000000da04','attended','selected'),
 ('00000000-0000-0000-0000-0000000da003','00000000-0000-0000-0000-00000000da04','attended','selected'),
 ('00000000-0000-0000-0000-0000000da004','00000000-0000-0000-0000-00000000da04','attended','not_selected'),
 ('00000000-0000-0000-0000-0000000da001','00000000-0000-0000-0000-00000000da05','attended','selected'),
 ('00000000-0000-0000-0000-0000000da002','00000000-0000-0000-0000-00000000da05','attended','selected'),
 ('00000000-0000-0000-0000-0000000da003','00000000-0000-0000-0000-00000000da05','attended','not_selected'),
 ('00000000-0000-0000-0000-0000000da002','00000000-0000-0000-0000-00000000da06','attended','selected'),
 ('00000000-0000-0000-0000-0000000da003','00000000-0000-0000-0000-00000000da06','absent',null);
insert into team_players(team_id, player_id, status) values ('00000000-0000-0000-0000-00000000d613','00000000-0000-0000-0000-00000000da04','active');
insert into sync_state(project_id, cron_token) values ('00000000-0000-0000-0000-0000000000d9','tok') on conflict do nothing;
set session_replication_role = origin;
select set_config('pluribus.system','on',true);
update players set name_key = public.talent_norm(first_name || ' ' || last_name) where project_id = '00000000-0000-0000-0000-0000000000d9';
create temp table res(t text, ok boolean, note text);

-- 1 · the pool adds up and says where each one stands
create temp table pool as select public.season_pool('00000000-0000-0000-0000-000000000d26') j;
insert into res select '1 six players', (select jsonb_array_length(j->'players') from pool) = 6, (select j->'stages' from pool)::text;
insert into res select '1b where each stands', (select string_agg(e->>2 || ':' || (e->>7), ',' order by e->>2) from pool, jsonb_array_elements(j->'players') e)
  = 'Five:not_selected,Four:tony_squad,One:observed,Six:national_final,Three:province_final,Two:observed', (select string_agg(e->>2 || ':' || (e->>7), ',' order by e->>2) from pool, jsonb_array_elements(j->'players') e);
insert into res select '1c stages', (select (j->'stages'->>'district', j->'stages'->>'province', j->'stages'->>'national', j->'stages'->>'selected', j->'stages'->>'joined', j->'stages'->>'returning', j->'stages'->>'new') = ('5','4','3','1','1','1','5') from pool), (select j->'stages' from pool)::text;
insert into res select '1d gaps', (select (j->'gaps'->>'district_selected_no_province', j->'gaps'->>'province_selected_no_national', j->'gaps'->>'province_without_district', j->'gaps'->>'national_without_province') = ('1','1','1','0') from pool), (select j->'gaps' from pool)::text;
insert into res select '1e outcome codes of Six (no district, selected at province, absent at national)', (select (e->8, e->9, e->10, e->11) = ('null'::jsonb, '1'::jsonb, '4'::jsonb, 'false'::jsonb) from pool, jsonb_array_elements(j->'players') e where e->>2 = 'Six'), null;

-- 2 · Review finds the two gaps, and only them
select public.review_run('00000000-0000-0000-0000-0000000000d9');
insert into res select '2 selected_not_invited: Two (district) and Three (province)', (select string_agg(p.last_name || ':' || split_part(i.key, ':', 2), ',' order by p.last_name) from review_items i join players p on p.id = i.player_id where i.project_id='00000000-0000-0000-0000-0000000000d9' and i.kind='selected_not_invited' and i.status='open') = 'Three:province_final,Two:district',
  (select string_agg(p.last_name || ':' || i.key, ',') from review_items i join players p on p.id = i.player_id where i.project_id='00000000-0000-0000-0000-0000000000d9' and i.kind='selected_not_invited');
insert into res select '2b the state is kept', (select scanned_at is not null and scan_ms >= 0 and last ? 'found' from review_state where project_id='00000000-0000-0000-0000-0000000000d9'), null;
insert into res select '2c title reads well', (select title from review_items where project_id='00000000-0000-0000-0000-0000000000d9' and kind='selected_not_invited' and key like '%district') = 'Bb TWO was selected at Kayonza camp and is not on the East final list', (select title from review_items where project_id='00000000-0000-0000-0000-0000000000d9' and kind='selected_not_invited' and key like '%district');

-- 3 · documents: a photo filed as a contract becomes a photo, an identity card filed as a contract becomes an id
insert into talent_files(id, project_id, path, parent, name, is_folder, ext, size, modified_at, item_id) values
 ('00000000-0000-0000-0000-0000000df001','00000000-0000-0000-0000-0000000000d9','Players Documents/Contracts/a.jpg','Players Documents/Contracts','a.jpg',false,'jpg',1000,now(),'i1'),
 ('00000000-0000-0000-0000-0000000df002','00000000-0000-0000-0000-0000000000d9','Players Documents/Contracts/b.pdf','Players Documents/Contracts','b.pdf',false,'pdf',1000,now(),'i2'),
 ('00000000-0000-0000-0000-0000000df003','00000000-0000-0000-0000-0000000000d9','Players Documents/Contracts/c.pdf','Players Documents/Contracts','c.pdf',false,'pdf',1000,now(),'i3'),
 ('00000000-0000-0000-0000-0000000df004','00000000-0000-0000-0000-0000000000d9','Players Documents/Agreements/d.pdf','Players Documents/Agreements','d.pdf',false,'pdf',1000,now(),'i4');
insert into player_documents(id, player_id, kind, file_id) values
 ('00000000-0000-0000-0000-0000000dd001','00000000-0000-0000-0000-00000000da04','contract','00000000-0000-0000-0000-0000000df001'),
 ('00000000-0000-0000-0000-0000000dd002','00000000-0000-0000-0000-00000000da04','contract','00000000-0000-0000-0000-0000000df002'),
 ('00000000-0000-0000-0000-0000000dd003','00000000-0000-0000-0000-00000000da04','contract','00000000-0000-0000-0000-0000000df003'),
 ('00000000-0000-0000-0000-0000000dd004','00000000-0000-0000-0000-00000000da04','registration_agreement','00000000-0000-0000-0000-0000000df004');
insert into res select '3 the agreement is in the queue', exists (select 1 from doc_reader_pending(5) where document_id = '00000000-0000-0000-0000-0000000dd004'), null;
select doc_reader_save('00000000-0000-0000-0000-0000000dd001', '{"doc_type":"photo","confidence":"high","summary":"A photo of a face","status":"read"}');
select doc_reader_save('00000000-0000-0000-0000-0000000dd002', '{"doc_type":"national_id","confidence":"high","holder_name":"Dd Four","birth_date":"2014-03-02","status":"read"}');
select doc_reader_save('00000000-0000-0000-0000-0000000dd003', '{"doc_type":"registration","confidence":"high","ends_on":"2026-12-20","status":"read"}');
select doc_reader_save('00000000-0000-0000-0000-0000000dd004', '{"doc_type":"contract","confidence":"medium","ends_on":"2027-06-30","status":"read"}');
insert into res select '3b photo refiled and used as his picture', (select kind from player_documents where id='00000000-0000-0000-0000-0000000dd001')='photo' and (select photo_file_id from players where id='00000000-0000-0000-0000-00000000da04')='00000000-0000-0000-0000-0000000df001' and (select filed_as from document_facts where document_id='00000000-0000-0000-0000-0000000dd001')='contract', null;
insert into res select '3c identity card refiled', (select kind from player_documents where id='00000000-0000-0000-0000-0000000dd002')='id', (select kind from player_documents where id='00000000-0000-0000-0000-0000000dd002');
insert into res select '3d a contract and an agreement stay where the staff filed them', (select kind from player_documents where id='00000000-0000-0000-0000-0000000dd003')='contract' and (select kind from player_documents where id='00000000-0000-0000-0000-0000000dd004')='registration_agreement', null;
insert into res select '3e the end dates feed the reminders', (select expires_on from player_documents where id='00000000-0000-0000-0000-0000000dd004')='2027-06-30', null;

-- 4 · Review: the birth date from the id, and the newest agreement decides (ends June 2027: nothing to report yet)
select public.review_run('00000000-0000-0000-0000-0000000000d9');
insert into res select '4 birth date found in the document', exists (select 1 from review_items where project_id='00000000-0000-0000-0000-0000000000d9' and kind='birth_date_in_document' and status='open'), (select string_agg(kind, ',') from review_items where project_id='00000000-0000-0000-0000-0000000000d9' and status='open');
insert into res select '4b no contract alarm while a later agreement runs', not exists (select 1 from review_items where project_id='00000000-0000-0000-0000-0000000000d9' and kind in ('contract_ending','contract_ended') and status='open'), null;
update player_documents set expires_on = ((now() at time zone 'Africa/Kigali')::date + 20) where id='00000000-0000-0000-0000-0000000dd004';
update player_documents set expires_on = ((now() at time zone 'Africa/Kigali')::date - 200) where id='00000000-0000-0000-0000-0000000dd003';
select public.review_run('00000000-0000-0000-0000-0000000000d9');
insert into res select '4c the agreement that ends in 20 days is raised, the older one is not', (select string_agg(kind || ':' || severity, ',') from review_items where project_id='00000000-0000-0000-0000-0000000000d9' and kind in ('contract_ending','contract_ended') and status='open') = 'contract_ending:1', (select string_agg(kind || ':' || key, ',') from review_items where project_id='00000000-0000-0000-0000-0000000000d9' and kind in ('contract_ending','contract_ended') and status='open');

-- 5 · the reminders: once each, the contract again when it enters its last week, one line for the rest
insert into auth.users(id, email) values ('00000000-0000-0000-0000-0000000dab01','ownerd9@d9.test') on conflict do nothing;
set session_replication_role = replica;
update profiles set project_id = '00000000-0000-0000-0000-0000000000d9', role = 'owner', status = 'active' where id = '00000000-0000-0000-0000-0000000dab01';
set session_replication_role = origin;
update review_state set notified_at = now() - interval '2 days' where project_id='00000000-0000-0000-0000-0000000000d9';
select public.review_notify('00000000-0000-0000-0000-0000000000d9');
insert into res select '5 contract, birth date and the digest', (select string_agg(type, ',' order by type) from notifications where user_id='00000000-0000-0000-0000-0000000dab01') = 'birth.document,contract.ending,review.new', (select string_agg(type || ' · ' || title, ' | ' order by type) from notifications where user_id='00000000-0000-0000-0000-0000000dab01');
insert into res select '5b the digest counts only the rest', (select title from notifications where user_id='00000000-0000-0000-0000-0000000dab01' and type='review.new') = (select count(*) || ' new items to decide in Review' from review_items where project_id='00000000-0000-0000-0000-0000000000d9' and status='open' and kind not in ('contract_ending','contract_ended','birth_date_in_document','birth_date_differs','unexcused_absences','long_injury','selected_not_in_squad')), (select title || ' — ' || body from notifications where user_id='00000000-0000-0000-0000-0000000dab01' and type='review.new');
select public.review_notify('00000000-0000-0000-0000-0000000000d9');
insert into res select '5c a second run says nothing new', (select count(*) from notifications where user_id='00000000-0000-0000-0000-0000000dab01') = 3, (select count(*)::text from notifications where user_id='00000000-0000-0000-0000-0000000dab01');
update player_documents set expires_on = ((now() at time zone 'Africa/Kigali')::date + 5) where id='00000000-0000-0000-0000-0000000dd004';
select public.review_run('00000000-0000-0000-0000-0000000000d9'); select public.review_notify('00000000-0000-0000-0000-0000000000d9');
insert into res select '5d the contract speaks again in its last week', (select count(*) from notifications where user_id='00000000-0000-0000-0000-0000000dab01' and type='contract.ending') = 2, (select string_agg(title, ' | ') from notifications where user_id='00000000-0000-0000-0000-0000000dab01' and type='contract.ending');
select public.review_tick(true);
insert into res select '5e the tick runs clean', true, null;

-- 6 · the count of documents read is taken over the same set as the count of documents to read
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000dab01',true);
insert into res select '6 documents read never exceed the documents to read, also after one was refiled', (s->>'read')::int + (s->>'unreadable')::int <= (s->>'to_read')::int and (s->>'refiled')::int = 1 and (s->>'to_read')::int = 4 and (s->>'read')::int = 4, s::text from (select public.doc_reader_status() s) q;

select case when ok then 'PASS' else 'FAIL' end || ' ' || t || coalesce('   → ' || note, '') from res order by t;
select case when bool_and(ok) then 'ALL PASS' else 'SOME FAILED' end from res;
rollback;
