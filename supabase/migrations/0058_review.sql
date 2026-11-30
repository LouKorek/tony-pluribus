-- 0058 · Review: what does not add up, said plainly, with a recommendation and a decision
--
-- One place where the system raises what a person has to look at: a squad player with no scouting record, a boy
-- selected at the national final who is in no squad, a profile that disagrees with the player's own document,
-- a player older than his age group, two records of one child, a contract about to end, a code or a name the
-- sheets use that the system cannot read. Each item says what is wrong, why it matters, what the system would do,
-- and takes the decision in one click. A decision is remembered: a dismissed item comes back only when its facts change.

create table if not exists public.review_items (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.projects(id) on delete cascade,
  kind text not null,
  key text not null,                 -- what makes this finding itself (a player, a pair, a team…)
  area text not null check (area in ('pathway', 'profile', 'documents', 'squads', 'scouting', 'system')),
  severity int not null default 2 check (severity between 1 and 3), -- 1 act now · 2 decide · 3 tidy up
  player_id uuid references public.players(id) on delete cascade,
  team_id uuid references public.teams(id) on delete cascade,
  camp_id uuid references public.camps(id) on delete cascade,
  title text not null,
  why text not null,
  advice text,
  data jsonb not null default '{}'::jsonb,
  fingerprint text not null default '',
  admin_only boolean not null default false,
  status text not null default 'open' check (status in ('open', 'done', 'dismissed', 'gone')),
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  decided_at timestamptz,
  decided_by uuid references public.profiles(id) on delete set null,
  decision text,
  decision_note text,
  unique (project_id, kind, key)
);
comment on table public.review_items is 'What the system found that a person should decide: one row per finding, with the explanation, the recommendation, the evidence and the decision taken. Filled by review_scan, decided through review_decide.';
create index if not exists review_items_open on public.review_items(project_id, status, severity);
create index if not exists review_items_player on public.review_items(player_id) where status = 'open';
alter table public.review_items enable row level security;
drop policy if exists review_items_read on public.review_items;
create policy review_items_read on public.review_items for select to authenticated
  using (project_id = (select public.my_project()) and (select public.is_staff()) and (not admin_only or (select public.is_admin())));
grant select on public.review_items to authenticated;

create or replace function public.review_pname(p public.players) returns text language sql immutable as $$
  select trim(coalesce(p.first_name, '') || ' ' || upper(coalesce(p.last_name, '')))
$$;

-- ───────── the scan ─────────
create or replace function public.review_scan(p_project uuid) returns jsonb
language plpgsql security definer set search_path = public set statement_timeout = '120s' as $$
declare v_squads uuid := public.squads_season(p_project); v_label text; v_today date := (now() at time zone 'Africa/Kigali')::date; v_new int; v_gone int; v_back int; r record;
begin
  select label into v_label from public.seasons where id = v_squads;

  -- records of one scouted child that agree on everything are one record
  for r in select a.id keep, b.id dropit from public.players a join public.players b
              on b.project_id = a.project_id and b.name_key = a.name_key and b.birth_year = a.birth_year and b.academy_id = a.academy_id and a.id < b.id
            where a.project_id = p_project and a.merged_into is null and b.merged_into is null and cardinality(string_to_array(a.name_key, ' ')) >= 2
              and not exists (select 1 from public.team_players tp where tp.player_id = b.id)
              and not exists (select 1 from public.camp_participants x join public.camp_participants y on y.camp_id = x.camp_id where x.player_id = a.id and y.player_id = b.id) loop
    if exists (select 1 from public.players where id = r.keep and merged_into is null) and exists (select 1 from public.players where id = r.dropit and merged_into is null) then
      perform public.merge_players_core(r.keep, r.dropit);
    end if;
  end loop;

  create temp table if not exists _found (kind text, key text, area text, severity int, player_id uuid, team_id uuid, camp_id uuid,
    title text, why text, advice text, data jsonb, fingerprint text, admin_only boolean default false) on commit drop;
  truncate _found;
  create temp table if not exists _cand on commit drop as select * from public.tony_scouting_candidates(p_project) limit 0;
  truncate _cand;
  insert into _cand select * from public.tony_scouting_candidates(p_project);

  -- 1 · a squad player with no way in on record
  insert into _found(kind, key, area, severity, player_id, team_id, title, why, advice, data, fingerprint)
  select 'squad_no_pathway', p.id::text, 'pathway', case when x.n > 0 then 2 else 3 end, p.id, t.id,
         public.review_pname(p) || ' is in the ' || t.name || ' squad with no scouting record',
         'Players reach a Tony squad through the camps and the national final. ' || public.review_pname(p) || ' first appears in a squad in ' || fs.label
           || ', and nothing in the scouting records is linked to him: no academy, no camp, no decision. His squad data and his history are two separate stories until this is settled.',
         case when x.n = 1 then 'One scouting record fits his name and age: ' || (x.list->0->>'name') || coalesce(' (born ' || (x.list->0->>'birth_year') || ')', '') || coalesce(', ' || (x.list->0->>'academy'), '')
                || ', who reached the ' || replace(coalesce(x.list->0->>'stage', 'camps'), '_', ' ') || ' in ' || coalesce(x.list->0->>'season', '?') || '. If it is the same boy, join the two records.'
              when x.n > 1 then x.n || ' scouting records fit his name. Pick the one that is him, or say he came in another way.'
              else 'No scouting record fits his name. If he came through a trial or from another club, say so. If he was scouted under another spelling, find him in Players and join the records.' end,
         jsonb_build_object('candidates', coalesce(x.list, '[]'::jsonb), 'first_season', fs.label, 'team', t.name, 'birth_year', p.birth_year),
         coalesce((select string_agg(c->>'id', ',' order by c->>'id') from jsonb_array_elements(coalesce(x.list, '[]'::jsonb)) c), '')
    from public.players p
    join lateral (select t.id, t.name, s.label from public.team_players tp join public.teams t on t.id = tp.team_id join public.seasons s on s.id = t.season_id
                   where tp.player_id = p.id order by s.label desc, t.sort limit 1) t on true
    join lateral (select min(s.label) label from public.team_players tp join public.teams t2 on t2.id = tp.team_id join public.seasons s on s.id = t2.season_id where tp.player_id = p.id) fs on true
    left join lateral (
      select count(*) n, jsonb_agg(jsonb_build_object('id', sp.id, 'name', public.review_pname(sp), 'birth_year', sp.birth_year, 'academy', a.name,
                                   'stage', c.top_stage, 'season', c.top_season, 'selected', c.selected) order by c.selected desc, c.same_year desc, c.top_season desc nulls last) list
        from _cand c join public.players sp on sp.id = c.scouting_player left join public.academies a on a.id = sp.academy_id
       where c.squad_player = p.id) x on true
   where p.project_id = p_project and p.merged_into is null and p.entry_route is null
     and exists (select 1 from public.team_players tp where tp.player_id = p.id);

  -- 2 · selected at the national final, in no squad of that season
  insert into _found(kind, key, area, severity, player_id, camp_id, title, why, advice, data, fingerprint)
  select 'selected_not_in_squad', cp.player_id::text || ':' || c.season_id::text, 'pathway', 1, p.id, c.id,
         public.review_pname(p) || ' was selected for ' || s.label || ' and is in no squad',
         'He was selected at the national final for the ' || s.label || ' season' || coalesce(' (' || cp.age_group || ')', '') || ', but no ' || s.label
           || ' squad sheet lists him. Either he did not join, or the sheet writes his name in a way the system could not match.',
         case when y.n > 0 then 'A squad player with no scouting record has a similar name: ' || (y.list->0->>'name') || ' (' || (y.list->0->>'team') || '). If it is him, join the two records. If he did not join, record it, so the intake numbers are right.'
              else 'If he did not join, record it and why. If he is in a squad under another name, find that player and join the records.' end,
         jsonb_build_object('season', s.label, 'age_group', cp.age_group, 'academy', a.name, 'birth_year', p.birth_year, 'candidates', coalesce(y.list, '[]'::jsonb)),
         coalesce((select string_agg(c2->>'id', ',' order by c2->>'id') from jsonb_array_elements(coalesce(y.list, '[]'::jsonb)) c2), '')
    from public.camp_participants cp join public.camps c on c.id = cp.camp_id join public.seasons s on s.id = c.season_id
    join public.players p on p.id = cp.player_id left join public.academies a on a.id = p.academy_id
    left join lateral (
      select count(*) n, jsonb_agg(jsonb_build_object('id', q.id, 'name', public.review_pname(q), 'birth_year', q.birth_year,
               'team', (select t.name || ' ' || s2.label from public.team_players tp join public.teams t on t.id = tp.team_id join public.seasons s2 on s2.id = t.season_id where tp.player_id = q.id order by s2.label desc limit 1))) list
        from public.players q
       where q.project_id = p_project and q.merged_into is null and q.id <> p.id and coalesce(q.name_key, '') <> ''
         and exists (select 1 from public.team_players tp join public.teams t on t.id = tp.team_id where tp.player_id = q.id and t.season_id = c.season_id)
         and not exists (select 1 from public.camp_participants x where x.player_id = q.id)
         and string_to_array(q.name_key, ' ') && string_to_array(p.name_key, ' ')
         and (public.talent_names_related(string_to_array(q.name_key, ' '), string_to_array(p.name_key, ' '))
              or cardinality(array(select unnest(string_to_array(q.name_key, ' ')) intersect select unnest(string_to_array(p.name_key, ' ')))) >= 2)) y on true
   where c.project_id = p_project and c.stage = 'national_final' and cp.decision = 'selected' and cp.status <> 'removed' and p.merged_into is null
     and exists (select 1 from public.teams t where t.season_id = c.season_id and exists (select 1 from public.team_players tp where tp.team_id = t.id))
     and not exists (select 1 from public.team_players tp join public.teams t on t.id = tp.team_id where tp.player_id = p.id and t.season_id = c.season_id);

  -- 3 · a squad player of the running season with no academy of origin (after his way in is known)
  insert into _found(kind, key, area, severity, player_id, team_id, title, why, advice, data, fingerprint)
  select 'no_academy', p.id::text, 'pathway', 3, p.id, t.id,
         public.review_pname(p) || ' (' || t.name || ') has no academy of origin',
         'The academy a player comes from is how the programme credits the coach who raised him, and how the pathway is counted. For this player it is empty.',
         'Pick his academy, or say he had none.', jsonb_build_object('team', t.name, 'entry_route', p.entry_route), ''
    from public.players p join public.team_players tp on tp.player_id = p.id join public.teams t on t.id = tp.team_id
   where p.project_id = p_project and p.merged_into is null and t.season_id = v_squads and tp.status <> 'left'
     and p.academy_id is null and p.entry_route is not null;

  -- 4 · the profile and the player's own document
  insert into _found(kind, key, area, severity, player_id, title, why, advice, data, fingerprint)
  select case when p.birth_date is null then 'birth_date_in_document' else 'birth_date_differs' end, p.id::text, 'profile',
         case when p.birth_date is null then 2 else 1 end, p.id,
         case when p.birth_date is null then public.review_pname(p) || ' has no date of birth, and his ' || replace(d.kind, '_', ' ') || ' states one'
              else public.review_pname(p) || ': the profile and his ' || replace(d.kind, '_', ' ') || ' give different dates of birth' end,
         case when p.birth_date is null then 'His ' || replace(d.kind, '_', ' ') || ' on file gives ' || to_char(f.birth_date, 'DD Mon YYYY') || coalesce(' for "' || f.holder_name || '"', '') || '. The profile has ' || coalesce('only the year ' || p.birth_year, 'nothing') || '.'
              else 'The profile says ' || to_char(p.birth_date, 'DD Mon YYYY') || '. His ' || replace(d.kind, '_', ' ') || ' on file says ' || to_char(f.birth_date, 'DD Mon YYYY') || coalesce(' for "' || f.holder_name || '"', '') || '. Age decides the group he may play in, so one of the two has to be corrected.' end,
         case when f.confidence = 'low' then 'The document was hard to read: open it and check before deciding.'
              when p.birth_date is null then 'Take the date from the document.'
              else 'The document is the official record: take its date, unless the document is filed under the wrong player.' end,
         jsonb_build_object('document_id', d.id, 'document_kind', d.kind, 'document_date', f.birth_date, 'profile_date', p.birth_date, 'profile_year', p.birth_year, 'holder', f.holder_name, 'confidence', f.confidence, 'file_id', d.file_id),
         f.birth_date::text || ':' || coalesce(p.birth_date::text, '')
    from public.players p
    join lateral (select x.* from public.document_facts x where x.player_id = p.id and x.status = 'read' and x.birth_date is not null
                   order by (x.confidence = 'high') desc, (x.doc_type in ('birth_certificate', 'national_id', 'passport')) desc, x.read_at desc limit 1) f on true
    join public.player_documents d on d.id = f.document_id
   where p.project_id = p_project and p.merged_into is null
     and (p.birth_date is null or p.birth_date <> f.birth_date)
     and (f.holder_name is null or public.talent_names_related(string_to_array(public.talent_norm(f.holder_name), ' '), string_to_array(p.name_key, ' '))
          or cardinality(array(select unnest(string_to_array(public.talent_norm(f.holder_name), ' ')) intersect select unnest(string_to_array(p.name_key, ' ')))) >= 1);
  update _found set admin_only = true where kind in ('birth_date_in_document', 'birth_date_differs');

  -- 5 · a document that seems to be about someone else
  insert into _found(kind, key, area, severity, player_id, title, why, advice, data, fingerprint, admin_only)
  select 'document_other_person', d.id::text, 'documents', 2, p.id,
         'A ' || replace(d.kind, '_', ' ') || ' filed under ' || public.review_pname(p) || ' names "' || f.holder_name || '"',
         'The name on the document shares no word with the player''s name. It may be filed in the wrong player''s folder, or the player is known by another name.',
         'Open the document. If it belongs to another player, move the file to his folder in Players Documents. If it is him, say so and the name is remembered.',
         jsonb_build_object('document_id', d.id, 'document_kind', d.kind, 'holder', f.holder_name, 'file_id', d.file_id), f.holder_name, true
    from public.document_facts f join public.player_documents d on d.id = f.document_id join public.players p on p.id = f.player_id
   where p.project_id = p_project and p.merged_into is null and f.status = 'read' and f.holder_name is not null and f.confidence in ('high', 'medium')
     and d.kind in ('id', 'birth_certificate', 'contract', 'release')
     and cardinality(string_to_array(public.talent_norm(f.holder_name), ' ')) >= 2
     and not exists (select 1 from unnest(public.talent_player_keys(p.id)) k
                      where string_to_array(public.talent_norm(f.holder_name), ' ') && string_to_array(k, ' '));

  -- 6 · no date of birth at all (running squads)
  insert into _found(kind, key, area, severity, player_id, team_id, title, why, advice, data, fingerprint)
  select 'no_birth_date', p.id::text, 'profile', 2, p.id, t.id,
         public.review_pname(p) || ' (' || t.name || ') has no date of birth',
         'Without a date of birth the system cannot tell whether he plays in the right age group' || case when p.birth_year is not null then '; only the year ' || p.birth_year || ' is known.' else ', and not even the year is known.' end,
         case when exists (select 1 from public.player_documents d where d.player_id = p.id and d.kind in ('id', 'birth_certificate'))
              then 'He has an identity document on file; it is being read, or could not be read. Open Player files to check it.'
              else 'No identity document is on file for him either. Ask for his birth certificate.' end,
         jsonb_build_object('team', t.name, 'birth_year', p.birth_year), coalesce(p.birth_year::text, '')
    from public.players p join public.team_players tp on tp.player_id = p.id join public.teams t on t.id = tp.team_id
   where p.project_id = p_project and p.merged_into is null and t.season_id = v_squads and tp.status <> 'left' and p.birth_date is null
     and not exists (select 1 from _found x where x.kind = 'birth_date_in_document' and x.player_id = p.id);

  -- 7 · older than the age group allows
  insert into _found(kind, key, area, severity, player_id, team_id, title, why, advice, data, fingerprint)
  select 'too_old_for_team', p.id::text || ':' || t.id::text, 'profile', 1, p.id, t.id,
         public.review_pname(p) || ' was born in ' || p.birth_year || ' and plays in the ' || t.name,
         'The ' || t.name || ' of ' || v_label || ' is for players born in ' || (lower(public.talent_team_years(t.id)) + 1) || ' or later. A player registered older than his age group can cost the team its results.',
         'Check his date of birth against his birth certificate. If the year in the profile is wrong, correct it; if it is right, he belongs in an older squad.',
         jsonb_build_object('team', t.name, 'birth_year', p.birth_year, 'birth_date', p.birth_date, 'oldest_allowed', lower(public.talent_team_years(t.id)) + 1), p.birth_year::text
    from public.players p join public.team_players tp on tp.player_id = p.id join public.teams t on t.id = tp.team_id
   where p.project_id = p_project and p.merged_into is null and t.season_id = v_squads and tp.status <> 'left'
     and p.birth_year is not null and public.talent_team_years(t.id) is not null and p.birth_year < lower(public.talent_team_years(t.id)) + 1;

  -- 8 · documents a squad should have
  insert into _found(kind, key, area, severity, team_id, title, why, advice, data, fingerprint, admin_only)
  select 'missing_documents', t.id::text, 'documents', 3, t.id,
         t.name || ': ' || x.no_identity || ' of ' || x.n || ' players have no identity document on file',
         'Every squad player should have a birth certificate or an identity card in Players Documents' || case when x.no_agreement > 0 then ', and a registration agreement (' || x.no_agreement || ' missing)' else '' end
           || case when x.no_consent > 0 then '. ' || x.no_consent || ' have no parental consent.' else '.' end,
         'Ask for the missing documents and put each in the player''s folder under Players Documents; the system files it by itself.',
         jsonb_build_object('no_identity', x.l_identity, 'no_agreement', x.l_agreement, 'no_consent', x.l_consent), '', true
    from public.teams t join lateral (
      select count(*) n,
             count(*) filter (where not i.has_id) no_identity, count(*) filter (where not i.has_agreement) no_agreement, count(*) filter (where not i.has_consent) no_consent,
             coalesce(jsonb_agg(i.nm order by i.nm) filter (where not i.has_id), '[]'::jsonb) l_identity,
             coalesce(jsonb_agg(i.nm order by i.nm) filter (where not i.has_agreement), '[]'::jsonb) l_agreement,
             coalesce(jsonb_agg(i.nm order by i.nm) filter (where not i.has_consent), '[]'::jsonb) l_consent
        from (select public.review_pname(p) nm,
                     exists (select 1 from public.player_documents d where d.player_id = p.id and d.kind in ('id', 'birth_certificate')) has_id,
                     exists (select 1 from public.player_documents d where d.player_id = p.id and d.kind = 'registration_agreement') has_agreement,
                     exists (select 1 from public.player_documents d where d.player_id = p.id and d.kind = 'parental_consent') has_consent
                from public.team_players tp join public.players p on p.id = tp.player_id where tp.team_id = t.id and tp.status <> 'left') i) x on true
   where t.project_id = p_project and t.season_id = v_squads and x.n > 0 and x.no_identity > 0;

  -- 9 · contracts
  insert into _found(kind, key, area, severity, player_id, title, why, advice, data, fingerprint, admin_only)
  select case when d.expires_on < v_today then 'contract_ended' else 'contract_ending' end, d.id::text, 'documents',
         case when d.expires_on < v_today + 31 then 1 else 2 end, p.id,
         public.review_pname(p) || case when d.expires_on < v_today then '''s contract ended on ' else '''s contract ends on ' end || to_char(d.expires_on, 'DD Mon YYYY'),
         case when d.expires_on < v_today then 'The contract on file ended ' || (v_today - d.expires_on) || ' days ago and he is still in a squad. Until a new one is signed he is free to leave.'
              else 'The contract on file ends in ' || (d.expires_on - v_today) || ' days' || coalesce(' (' || f.club || ')', '') || '. After that date he can leave without the club having a say.' end,
         case when d.expires_on < v_today then 'Sign a new contract, or record that he has left.' else 'Decide whether to renew, and start the talk with the player and his family in time.' end,
         jsonb_build_object('document_id', d.id, 'ends_on', d.expires_on, 'starts_on', f.starts_on, 'club', f.club, 'file_id', d.file_id), d.expires_on::text, true
    from public.player_documents d join public.players p on p.id = d.player_id left join public.document_facts f on f.document_id = d.id
   where p.project_id = p_project and p.merged_into is null and d.kind = 'contract' and d.expires_on is not null and d.expires_on < v_today + 91
     and exists (select 1 from public.team_players tp join public.teams t on t.id = tp.team_id where tp.player_id = p.id and t.season_id = v_squads and tp.status <> 'left')
     and not exists (select 1 from public.player_documents d2 where d2.player_id = p.id and d2.kind = 'contract' and d2.expires_on > d.expires_on);

  -- 10 · a code in the presence sheets the system does not know
  insert into _found(kind, key, area, severity, title, why, advice, data, fingerprint)
  select 'unknown_attendance_code', x.code, 'squads', 2,
         'The presence sheets use the code "' || x.code || '"' || coalesce(' (' || c.label || ')', '') || ' and the system does not know how to count it',
         'It appears ' || x.n || ' times, in ' || x.teams || '. Until it has a meaning, those sessions are left out of the attendance figures.',
         'Say what it means: attended, away with the national team, medical, excused, absent…', jsonb_build_object('code', x.code, 'label', c.label, 'times', x.n, 'teams', x.teams), ''
    from (select public.attendance_code_key(a.code) code, count(*) n, string_agg(distinct t.name, ', ') teams
            from public.attendance a join public.team_days d on d.id = a.day_id join public.teams t on t.id = d.team_id
           where t.project_id = p_project and a.code is not null and coalesce(a.minutes, 0) = 0 group by 1) x
    left join public.attendance_codes c on c.project_id = p_project and c.code = x.code
   where x.code is not null and x.code !~ '^U\d\d$' and (c.code is null or c.class = 'unknown');

  -- 11 · a name in a team's sheets that fits no player
  insert into _found(kind, key, area, severity, team_id, title, why, advice, data, fingerprint)
  select 'unmatched_name', u.team_id::text || ':' || u.raw, 'squads', 2, u.team_id,
         '"' || u.raw || '" in the ' || t.name || ' match sheet fits no player',
         'The row is a guest from ' || coalesce(g.name, 'another team') || ' written in a way that does not identify one player. His minutes and goals in those matches are not counted for anyone.',
         case when y.n > 0 then 'Pick who it is from the ' || coalesce(g.name, 'other') || ' squad.' else 'Write the full name in the sheet, or pick the player.' end,
         jsonb_build_object('raw', u.raw, 'guest_team', g.name, 'candidates', coalesce(y.list, '[]'::jsonb)), ''
    from public.talent_unmatched u join public.teams t on t.id = u.team_id left join public.teams g on g.id = u.guest_team_id
    left join lateral (select count(*) n, jsonb_agg(jsonb_build_object('id', p.id, 'name', public.review_pname(p)) order by p.last_name) list
                         from public.team_players tp join public.players p on p.id = tp.player_id where tp.team_id = u.guest_team_id) y on true
   where u.project_id = p_project and u.last_seen > now() - interval '60 days';

  -- 12 · absences without a reason, last 30 days
  insert into _found(kind, key, area, severity, player_id, team_id, title, why, advice, data, fingerprint)
  select 'unexcused_absences', x.player_id::text, 'squads', case when x.n >= 5 then 1 else 2 end, x.player_id, x.team_id,
         public.review_pname(p) || ' (' || t.name || ') missed ' || x.n || ' sessions without a reason in the last 30 days',
         'The sheet marks him Absent on ' || x.days || '. Absences with a reason (school, illness, national team) are not counted here.',
         'Talk to the player and his family before it becomes a habit.', jsonb_build_object('team', t.name, 'absences', x.n, 'days', x.days), x.last::text
    from (select a.player_id, d.team_id, count(*) n, string_agg(to_char(d.day, 'DD Mon'), ', ' order by d.day) days, max(d.day) last
            from public.attendance a join public.team_days d on d.id = a.day_id join public.teams t on t.id = d.team_id
           where t.project_id = p_project and t.season_id = v_squads and d.kind = 'training' and d.day > v_today - 30
             and public.attendance_class(p_project, a.code, a.minutes) = 'unexcused'
           group by a.player_id, d.team_id having count(*) >= 3) x
    join public.players p on p.id = x.player_id join public.teams t on t.id = x.team_id;

  -- 13 · out for long: injured or sick in every one of his last sessions
  insert into _found(kind, key, area, severity, player_id, team_id, title, why, advice, data, fingerprint)
  select 'long_injury', x.player_id::text, 'squads', 3, x.player_id, x.team_id,
         public.review_pname(p) || ' (' || t.name || ') has been out injured or sick since ' || to_char(x.since, 'DD Mon'),
         x.n || ' sessions in a row are marked injured or sick, the last on ' || to_char(x.last, 'DD Mon') || '.',
         'Check that he is being treated and that there is a date for his return.', jsonb_build_object('team', t.name, 'sessions', x.n, 'since', x.since), x.since::text
    from (select c.player_id, c.team_id, count(*) n, min(c.day) since, max(c.day) last
            from (select a.player_id, d.team_id, d.day, public.attendance_class(p_project, a.code, a.minutes) class,
                         max(d.day) filter (where public.attendance_class(p_project, a.code, a.minutes) is distinct from 'medical'
                                                and public.attendance_class(p_project, a.code, a.minutes) is not null) over (partition by a.player_id, d.team_id) last_other
                    from public.attendance a join public.team_days d on d.id = a.day_id join public.teams t on t.id = d.team_id
                   where t.project_id = p_project and t.season_id = v_squads and d.kind = 'training') c
           where c.class = 'medical' and (c.last_other is null or c.day > c.last_other)
           group by c.player_id, c.team_id having count(*) >= 10 and max(c.day) > v_today - 10) x
    join public.players p on p.id = x.player_id join public.teams t on t.id = x.team_id;

  -- 14 · left the team per the sheet
  insert into _found(kind, key, area, severity, player_id, team_id, title, why, advice, data, fingerprint)
  select 'left_team', tp.id::text, 'squads', 3, p.id, t.id,
         public.review_pname(p) || ' is marked OUT of the ' || t.name || ' since ' || to_char(tp.left_on, 'DD Mon YYYY'),
         'His row in the presence sheet reads OUT from that day on. He no longer counts in the squad or in its attendance.',
         'Record why he left (released, moved to a club, family reasons), so the pathway of every player ends with a known outcome.',
         jsonb_build_object('team', t.name, 'left_on', tp.left_on), tp.left_on::text
    from public.team_players tp join public.teams t on t.id = tp.team_id join public.players p on p.id = tp.player_id
   where t.project_id = p_project and t.season_id = v_squads and tp.status = 'left' and tp.left_on is not null and tp.notes is null and p.merged_into is null;

  -- 15 · two scouting records that look like one boy
  insert into _found(kind, key, area, severity, player_id, title, why, advice, data, fingerprint)
  select 'scouting_duplicate', a.id::text || ':' || b.id::text, 'scouting', 2, a.id,
         public.review_pname(a) || ' appears twice in the scouting records',
         case when a.academy_id = b.academy_id then 'Two records carry the same name and the same academy (' || coalesce(ac.name, '?') || '), with years of birth ' || coalesce(a.birth_year::text, '?') || ' and ' || coalesce(b.birth_year::text, '?')
                   || '. Two boys with one name in one academy are rare; a year typed differently in two camp lists is common, and it also means his age is not certain.'
              else 'One record took part only in a final and the other was selected at a district camp of the same season, with the same name and year of birth, under ' || coalesce(ac.name, '?') || ' and ' || coalesce(bc.name, '?')
                   || '. The funnel counts him twice, and his path looks broken.' end,
         'If it is one boy, join the records (his camps and decisions become one history). If they are two boys, say so and the question is not asked again.',
         jsonb_build_object('a', jsonb_build_object('id', a.id, 'name', public.review_pname(a), 'birth_year', a.birth_year, 'academy', ac.name,
                                   'camps', (select string_agg(distinct s.label || ' ' || replace(c.stage::text, '_', ' '), ', ') from public.camp_participants cp join public.camps c on c.id = cp.camp_id join public.seasons s on s.id = c.season_id where cp.player_id = a.id)),
                            'b', jsonb_build_object('id', b.id, 'name', public.review_pname(b), 'birth_year', b.birth_year, 'academy', bc.name,
                                   'camps', (select string_agg(distinct s.label || ' ' || replace(c.stage::text, '_', ' '), ', ') from public.camp_participants cp join public.camps c on c.id = cp.camp_id join public.seasons s on s.id = c.season_id where cp.player_id = b.id))), ''
    from public.players a join public.players b on b.project_id = a.project_id and b.name_key = a.name_key and a.id < b.id
    left join public.academies ac on ac.id = a.academy_id left join public.academies bc on bc.id = b.academy_id
   where a.project_id = p_project and a.merged_into is null and b.merged_into is null and cardinality(string_to_array(a.name_key, ' ')) >= 2
     and a.identity_checked_at is null and b.identity_checked_at is null
     and not exists (select 1 from public.camp_participants x join public.camp_participants y on y.camp_id = x.camp_id where x.player_id = a.id and y.player_id = b.id)
     and ((a.academy_id = b.academy_id and abs(coalesce(a.birth_year, 0) - coalesce(b.birth_year, 0)) <= 1)
       or (a.birth_year = b.birth_year and exists (
             select 1 from public.seasons s where s.project_id = p_project
                and ((exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id where cp.player_id = a.id and c.season_id = s.id and c.stage <> 'district')
                      and not exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id where cp.player_id = a.id and c.season_id = s.id and c.stage = 'district')
                      and exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id where cp.player_id = b.id and c.season_id = s.id and c.stage = 'district' and cp.decision = 'selected')
                      and not exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id where cp.player_id = b.id and c.season_id = s.id and c.stage <> 'district'))
                  or (exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id where cp.player_id = b.id and c.season_id = s.id and c.stage <> 'district')
                      and not exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id where cp.player_id = b.id and c.season_id = s.id and c.stage = 'district')
                      and exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id where cp.player_id = a.id and c.season_id = s.id and c.stage = 'district' and cp.decision = 'selected')
                      and not exists (select 1 from public.camp_participants cp join public.camps c on c.id = cp.camp_id where cp.player_id = a.id and c.season_id = s.id and c.stage <> 'district'))))));

  -- 16 · camps and matches that wait for something
  insert into _found(kind, key, area, severity, camp_id, title, why, advice, data, fingerprint)
  select 'camp_not_closed', c.id::text, 'scouting', 2, c.id,
         'The camp "' || c.name || '" ended on ' || to_char(coalesce(c.ends_on, c.starts_on), 'DD Mon') || ' and is not marked completed',
         'Until a camp is completed its players stay "submitted" in the funnel, and their coaches do not see a result.',
         'Open the camp sheet, enter the decisions and mark it completed.', jsonb_build_object('camp', c.name, 'status', c.status), c.status
    from public.camps c where c.project_id = p_project and c.status not in ('completed', 'published', 'cancelled') and coalesce(c.ends_on, c.starts_on) < v_today;
  insert into _found(kind, key, area, severity, camp_id, title, why, advice, data, fingerprint)
  select 'decisions_unpublished', c.id::text, 'scouting', 2, c.id,
         x.n || ' decisions of "' || c.name || '" have not been published to the coaches',
         'The camp ended on ' || to_char(coalesce(c.ends_on, c.starts_on), 'DD Mon') || '. Coaches see a decision only after it is published.',
         'Open the camp sheet and publish the decisions.', jsonb_build_object('camp', c.name, 'waiting', x.n), x.n::text
    from public.camps c join lateral (select count(*) n from public.camp_participants cp where cp.camp_id = c.id and cp.decision is not null and not cp.decision_published) x on true
   where c.project_id = p_project and c.status <> 'cancelled' and coalesce(c.ends_on, c.starts_on) < v_today - 3 and x.n > 0;
  insert into _found(kind, key, area, severity, team_id, title, why, advice, data, fingerprint)
  select 'matches_incomplete', t.id::text, 'squads', 3, t.id,
         t.name || ' ' || s.label || ': ' || concat_ws(', ', case when x.no_report > 0 then x.no_report || ' matches without a report' end,
                                             case when x.no_score > 0 then x.no_score || ' without a score' end, case when x.no_date > 0 then x.no_date || ' without a date' end),
         'The score, the half time, the venue and the kick-off come from the match report. ' || coalesce('Waiting: ' || x.list || '.', ''),
         'Add each report to the team''s Report folder in Talent; the match completes itself on the next read.',
         jsonb_build_object('team', t.name, 'season', s.label, 'matches', x.list), x.no_report || ':' || x.no_score || ':' || x.no_date
    from public.teams t join public.seasons s on s.id = t.season_id
    join lateral (select count(*) filter (where m.report_file_id is null and m.played_on < v_today - 3) no_report,
                         count(*) filter (where m.goals_for is null and m.played_on < v_today) no_score, count(*) filter (where m.played_on is null) no_date,
                         string_agg(coalesce(to_char(m.played_on, 'DD Mon') || ' ', '') || m.opponent, '; ' order by m.played_on) filter (where (m.report_file_id is null and m.played_on < v_today - 3) or m.played_on is null) list
                    from public.matches m where m.team_id = t.id) x on true
   where t.project_id = p_project and t.folder is not null and t.season_id = v_squads and (x.no_report > 0 or x.no_score > 0 or x.no_date > 0);

  -- 17 · the system itself
  insert into _found(kind, key, area, severity, title, why, advice, data, fingerprint)
  select 'files_not_read', 'all', 'system', 1, x.n || ' files in the Talent folder could not be read',
         'Their content is not in the system: ' || x.list || '.', 'Open Sync Center to see the reason for each file.', jsonb_build_object('files', x.n), x.n::text
    from (select count(*) n, string_agg(f.name, '; ' order by f.name) list from public.talent_content c join public.talent_files f on f.id = c.file_id
           where f.project_id = p_project and c.error is not null) x where x.n > 0;
  insert into _found(kind, key, area, severity, title, why, advice, data, fingerprint, admin_only)
  select 'coaches_waiting', 'all', 'system', 2, x.n || ' coach account' || case when x.n > 1 then 's wait' else ' waits' end || ' for approval',
         'The oldest request is from ' || to_char(x.oldest, 'DD Mon') || '. A coach cannot use the portal until he is approved.', 'Open Users and approve or decline.', jsonb_build_object('waiting', x.n), x.n::text, true
    from (select count(*) n, min(created_at) oldest from public.profiles where project_id = p_project and status = 'pending') x where x.n > 0;

  -- ── merge with what is already known ──
  insert into public.review_items(project_id, kind, key, area, severity, player_id, team_id, camp_id, title, why, advice, data, fingerprint, admin_only)
  select p_project, f.kind, f.key, f.area, f.severity, f.player_id, f.team_id, f.camp_id, f.title, f.why, f.advice, f.data, coalesce(f.fingerprint, ''), coalesce(f.admin_only, false)
    from (select distinct on (kind, key) * from _found order by kind, key) f
  on conflict (project_id, kind, key) do nothing;
  get diagnostics v_new = row_count;
  -- an item decided before comes back only when its facts changed; one that had gone and is found again reopens
  update public.review_items i set status = 'open', decided_at = null, decided_by = null, decision = null, decision_note = null, first_seen = now()
    from _found f where i.project_id = p_project and i.kind = f.kind and i.key = f.key
     and ((i.status in ('done', 'dismissed') and i.fingerprint is distinct from coalesce(f.fingerprint, '')) or i.status = 'gone');
  get diagnostics v_back = row_count;
  update public.review_items i set title = f.title, why = f.why, advice = f.advice, data = f.data, severity = f.severity, area = f.area, fingerprint = coalesce(f.fingerprint, ''),
         player_id = f.player_id, team_id = f.team_id, camp_id = f.camp_id, admin_only = coalesce(f.admin_only, false), last_seen = now()
    from _found f where i.project_id = p_project and i.kind = f.kind and i.key = f.key and i.status = 'open';
  update public.review_items i set status = 'gone', decided_at = now(), decision = 'resolved by itself'
   where i.project_id = p_project and i.status = 'open' and not exists (select 1 from _found f where f.kind = i.kind and f.key = i.key);
  get diagnostics v_gone = row_count;
  return jsonb_build_object('found', (select count(*) from _found), 'new', v_new, 'reopened', v_back, 'gone', v_gone);
end $$;
revoke execute on function public.review_scan(uuid) from public, anon, authenticated;

-- a person asks for a fresh look
create or replace function public.review_refresh() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_staff() then raise exception 'Not allowed'; end if;
  perform public.pathway_sweep(public.my_project());
  return public.review_scan(public.my_project());
end $$;
grant execute on function public.review_refresh() to authenticated;

create or replace function public.review_counts() returns jsonb
language sql stable set search_path = public as $$
  select jsonb_build_object('open', count(*), 'urgent', count(*) filter (where severity = 1),
           'by_area', coalesce((select jsonb_object_agg(area, n) from (select area, count(*) n from public.review_items where status = 'open' group by area) x), '{}'::jsonb))
    from public.review_items where status = 'open'
$$;
grant execute on function public.review_counts() to authenticated;

-- ───────── the decision ─────────
create or replace function public.review_decide(p_item uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare i public.review_items; v_done text := 'done'; v_other uuid; v_keep uuid; v_drop uuid; v_note text := nullif(trim(coalesce(p_payload->>'note', '')), ''); v_date date; v_team uuid;
begin
  select * into i from public.review_items where id = p_item and project_id = public.my_project();
  if i.id is null then raise exception 'Item not found'; end if;
  if i.admin_only and not public.is_admin() then raise exception 'Not allowed'; end if;
  if not (public.can('players', 2) or public.can('squads', 2) or public.can('camps', 2) or public.is_admin()) then raise exception 'Not allowed'; end if;
  if i.status <> 'open' and p_action <> 'reopen' then raise exception 'This item was already decided'; end if;

  if p_action = 'reopen' then
    update public.review_items set status = 'open', decided_at = null, decided_by = null, decision = null, decision_note = null where id = i.id;
    return jsonb_build_object('status', 'open');
  elsif p_action = 'dismiss' then
    v_done := 'dismissed';
    if i.kind = 'scouting_duplicate' then -- two different boys: not asked again
      perform set_config('pluribus.system', 'on', true);
      update public.players set identity_checked_at = now() where id in ((i.data->'a'->>'id')::uuid, (i.data->'b'->>'id')::uuid);
    end if;

  elsif p_action = 'join' then -- two records are one player
    if i.kind = 'squad_no_pathway' then v_keep := (p_payload->>'player')::uuid; v_drop := i.player_id;          -- the scouting record is kept
    elsif i.kind = 'selected_not_in_squad' then v_keep := i.player_id; v_drop := (p_payload->>'player')::uuid;   -- the selected boy's record is kept
    elsif i.kind = 'scouting_duplicate' then
      v_keep := coalesce((p_payload->>'keep')::uuid, (i.data->'a'->>'id')::uuid);
      v_drop := case when v_keep = (i.data->'a'->>'id')::uuid then (i.data->'b'->>'id')::uuid else (i.data->'a'->>'id')::uuid end;
    else raise exception 'This item has no records to join'; end if;
    if v_keep is null or v_drop is null or not exists (select 1 from public.players where id in (v_keep, v_drop) and project_id = i.project_id and merged_into is null having count(*) = 2) then raise exception 'Player not found'; end if;
    perform public.merge_players_core(v_keep, v_drop);
    perform public.recompute_pool_status(v_keep);
    perform public.tony_entry_sweep(i.project_id);
    update public.review_items set player_id = v_keep where id = i.id;

  elsif p_action = 'route' then -- how a squad player came in
    if (p_payload->>'route') not in ('scouting', 'before_records', 'trial', 'transfer', 'other') then raise exception 'Choose how he came in'; end if;
    perform set_config('pluribus.system', 'on', true);
    update public.players set entry_route = p_payload->>'route', entry_note = v_note where id = i.player_id;

  elsif p_action = 'did_not_join' then
    null; -- remembered on the item itself

  elsif p_action = 'set_academy' then
    if not exists (select 1 from public.academies where id = (p_payload->>'academy')::uuid and project_id = i.project_id) then raise exception 'Academy not found'; end if;
    perform set_config('pluribus.system', 'on', true);
    update public.players set academy_id = (p_payload->>'academy')::uuid where id = i.player_id;

  elsif p_action = 'use_document' then -- the document's date of birth goes into the profile
    v_date := (i.data->>'document_date')::date;
    if v_date is null then raise exception 'The document gives no date'; end if;
    update public.players set birth_date = v_date, birth_year = extract(year from v_date)::int, age_status = case when age_status = 'doubtful' then 'verified' else age_status end where id = i.player_id;
    insert into public.player_log(player_id, by, kind, text) values (i.player_id, auth.uid(), 'note', 'Date of birth set to ' || to_char(v_date, 'DD Mon YYYY') || ' from his ' || replace(coalesce(i.data->>'document_kind', 'document'), '_', ' '));

  elsif p_action = 'set_birth_year' then
    if (p_payload->>'birth_year')::int not between 1990 and extract(year from now())::int then raise exception 'That year is not possible'; end if;
    update public.players set birth_year = (p_payload->>'birth_year')::int, birth_date = case when extract(year from birth_date)::int = (p_payload->>'birth_year')::int then birth_date end where id = i.player_id;

  elsif p_action = 'same_person' then -- the document is his: the name on it is remembered
    insert into public.player_aliases(project_id, name_key, player_id, source)
    select i.project_id, public.talent_norm(i.data->>'holder'), i.player_id, 'staff' where coalesce(public.talent_norm(i.data->>'holder'), '') <> '' on conflict do nothing;

  elsif p_action = 'set_code' then
    if (p_payload->>'class') not in ('present', 'other_team', 'match', 'selection', 'medical', 'excused', 'unexcused', 'discipline', 'not_expected') then raise exception 'Choose how it counts'; end if;
    insert into public.attendance_codes(project_id, code, label, class, source)
    values (i.project_id, i.data->>'code', coalesce(nullif(trim(p_payload->>'label'), ''), i.data->>'label', i.data->>'code'), p_payload->>'class', 'staff')
    on conflict (project_id, code) do update set class = excluded.class, label = excluded.label, source = 'staff';

  elsif p_action = 'link_name' then -- a name in a sheet is this player
    v_other := (p_payload->>'player')::uuid;
    if not exists (select 1 from public.players where id = v_other and project_id = i.project_id and merged_into is null) then raise exception 'Player not found'; end if;
    insert into public.player_aliases(project_id, name_key, player_id, source)
    values (i.project_id, public.talent_norm((public.talent_parse_name(i.data->>'raw')).o_name), v_other, 'staff') on conflict do nothing;
    delete from public.talent_unmatched where team_id = i.team_id and raw = i.data->>'raw';
    perform public.talent_align_appearances(i.project_id, i.team_id);

  elsif p_action = 'left_reason' then
    if v_note is null then raise exception 'Write why he left'; end if;
    perform set_config('pluribus.system', 'on', true);
    update public.team_players set notes = v_note where id = i.key::uuid;

  elsif p_action = 'noted' then
    null;
  else
    raise exception 'Unknown action';
  end if;

  update public.review_items set status = v_done, decided_at = now(), decided_by = auth.uid(), decision = p_action, decision_note = v_note where id = i.id;
  insert into public.audit_log(user_id, table_name, row_id, action, new_data)
  values (auth.uid(), 'review_items', i.id, 'review.' || p_action, jsonb_build_object('kind', i.kind, 'title', i.title, 'payload', p_payload));
  return jsonb_build_object('status', v_done);
end $$;
grant execute on function public.review_decide(uuid, text, jsonb) to authenticated;
