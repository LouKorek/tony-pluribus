-- 0046 · "10TH - U17 Vs ITB TSS Match Report.pdf": the opponent is "ITB TSS", not "ITB TSS Match Report"

create or replace function pg_temp.patch_fn(p_fn regprocedure, p_old text, p_new text) returns void language plpgsql as $$
declare src text := pg_get_functiondef(p_fn);
begin
  if position(p_new in src) > 0 then return; end if; -- already in place (the new text may contain the old one)
  if position(p_old in src) = 0 then raise exception 'patch_fn: the text to replace was not found in %', p_fn; end if;
  execute replace(src, p_old, p_new);
end $$;

select pg_temp.patch_fn('public.talent_report_info(text)'::regprocedure,
  E'    o_opponent := trim(both '' -/'' from regexp_replace(o_opponent, ''\\s+'', '' '', ''g''));\n',
  E'    o_opponent := regexp_replace(o_opponent, ''(?i)\\s*-?\\s*match\\s+report\\s*$'', '''');\n' ||
  E'    o_opponent := trim(both '' -/'' from regexp_replace(o_opponent, ''\\s+'', '' '', ''g''));\n');

update public.matches m set opponent = i.o_opponent
  from public.talent_files f, lateral public.talent_report_info(f.name) i
 where f.id = m.report_file_id and m.opponent ~* 'match\s+report\s*$' and i.o_opponent is not null and i.o_opponent <> m.opponent;
