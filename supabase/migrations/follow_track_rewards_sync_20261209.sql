begin;

create or replace function public.sync_track_rewards(p_track uuid, p_rewards jsonb)
returns integer
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_user uuid := auth.uid();
  v_reward jsonb;
  v_count integer := 0;
begin
  if v_user is null or not public.is_track_owner(p_track) then
    raise exception using errcode='42501', message='Track access denied.';
  end if;

  for v_reward in
    select * from jsonb_array_elements(coalesce(p_rewards,'[]'::jsonb))
  loop
    insert into public.rewards(
      track_id,trigger_type,title,description,icon,reason,kind,cost_label,source
    )
    select
      p_track,
      btrim(v_reward->>'triggerType'),
      btrim(coalesce(v_reward->>'title','Reward')),
      btrim(coalesce(v_reward->>'description','A learning milestone reward')),
      nullif(v_reward->>'icon',''),
      nullif(v_reward->>'reason',''),
      coalesce(nullif(v_reward->>'type',''),'milestone'),
      nullif(v_reward->>'costLabel',''),
      coalesce(nullif(v_reward->>'source',''),'ai_import')
    where not exists (
      select 1
      from public.rewards r
      where r.track_id=p_track
        and r.title=btrim(coalesce(v_reward->>'title','Reward'))
    );
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

grant execute on function public.sync_track_rewards(uuid,jsonb) to authenticated;

commit;
