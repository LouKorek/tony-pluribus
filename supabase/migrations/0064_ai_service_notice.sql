-- 0064 · When the AI service stops
--
-- The assistant and the reading of documents use an AI service that is paid by use. When it refuses a request because
-- the credit ran out or its key is no longer accepted, nothing in the system is wrong and nobody but the owner can
-- lift it. So the owner and the admins hear about it, at most once a day for each reason, and the documents that
-- were waiting are left waiting instead of being marked as failed. Safe to run twice.

insert into public.notification_types (code, audience, category, label, description, default_in_app, default_push, group_window, sort) values
  ('ai.unavailable', '{owner,admin}', 'system', 'AI service stopped', 'The AI service refused to answer: it is out of credit, or its key is no longer accepted. The assistant and the reading of documents wait until that is lifted. At most once a day.', true, true, null, 86)
on conflict (code) do update set audience = excluded.audience, category = excluded.category, label = excluded.label, description = excluded.description, sort = excluded.sort;

-- Called by the assistant (as the person who asked) and by the document reader (for every project) when the service
-- answers that the credit is gone ('credit') or that the key is refused ('key'). True when someone was told.
create or replace function public.ai_service_refused(p_reason text) returns boolean
language plpgsql security definer set search_path = public as $$
declare r record; v_mine uuid := public.my_project(); v_told boolean := false;
  v_day text := to_char(now() at time zone 'Africa/Kigali', 'YYYY-MM-DD');
begin
  if p_reason is null or p_reason not in ('credit', 'key') then return false; end if;
  if auth.uid() is not null and not coalesce(public.is_staff(), false) then return false; end if;
  for r in select p.id from public.projects p where case when auth.uid() is null then p.is_active else p.id = v_mine end loop
    insert into public.notification_once(key) values ('ai:' || r.id || ':' || p_reason || ':' || v_day) on conflict do nothing;
    if found then
      perform public.notify_staff('ai.unavailable', r.id, null,
        case p_reason when 'credit' then 'The AI service is out of credit' else 'The AI service no longer accepts its key' end,
        case p_reason when 'credit' then 'The assistant and the reading of documents are paused until credit is added in the Claude Console, under Billing. Everything else works as usual.'
                      else 'The assistant and the reading of documents are paused until a new key is set. Everything else works as usual.' end,
        '/assistant', jsonb_build_object('reason', p_reason));
      v_told := true;
    end if;
  end loop;
  return v_told;
end $$;
revoke execute on function public.ai_service_refused(text) from public, anon;
grant execute on function public.ai_service_refused(text) to authenticated, service_role;
