
create or replace function public.notify_user_account_restriction()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare v_title text; v_message text; v_event text;
begin
  if new.lifted_at is null and (tg_op = 'INSERT' or old.lifted_at is not null) then
    v_event := 'account_' || new.kind;
    v_title := case when new.kind='suspended' then 'Your account has been suspended' else 'Your account has been deactivated' end;
    v_message := case when nullif(pg_catalog.btrim(new.reason),'') is null
      then 'Your Follow Track access has been restricted. Please contact the administration for further assistance.'
      else 'Your Follow Track access has been restricted. Reason: ' || new.reason || '. Please contact the administration for further assistance.' end;
    insert into public.account_event_notices(user_id,event_type,title,message,metadata)
    values(new.user_id,v_event,v_title,v_message,jsonb_build_object('reason',new.reason));
    insert into public.user_notifications(user_id,notification_type,title,message,metadata)
    values(new.user_id,v_event,v_title,v_message,jsonb_build_object('reason',new.reason));
    insert into public.admin_notifications(event_type,title,message,target_path,metadata)
    values(v_event,v_title,'An administrator changed account access for a learner.',
      '/pages/admin/index.html?section=users',jsonb_build_object('user_id',new.user_id,'reason',new.reason));
  elsif new.lifted_at is not null and old.lifted_at is null then
    insert into public.account_event_notices(user_id,event_type,title,message,metadata)
    values(new.user_id,'account_restored','Your account access has been restored',
      'Your Follow Track account is active again. You can sign in and continue learning.', '{}'::jsonb);
    insert into public.user_notifications(user_id,notification_type,title,message,metadata)
    values(new.user_id,'account_restored','Your account access has been restored',
      'Your Follow Track account is active again. You can sign in and continue learning.', '{}'::jsonb);
    insert into public.admin_notifications(event_type,title,message,target_path,metadata)
    values('account_restored','Account access restored','An administrator restored a learner account.',
      '/pages/admin/index.html?section=users',jsonb_build_object('user_id',new.user_id));
  end if;
  return new;
end;
$$;
