begin;

grant execute on function public.award_xp(text,text,integer,uuid,uuid) to authenticated;

grant select on public.dashboard_summary to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='learning_events' and policyname='learning_events_insert_self'
  ) then
    create policy learning_events_insert_self on public.learning_events
      for insert to authenticated
      with check (
        user_id=(select auth.uid())
        and (
          track_id is null
          or exists (
            select 1 from public.user_tracks ut
            where ut.user_id=(select auth.uid())
              and ut.track_id=learning_events.track_id
              and ut.archived_at is null
          )
        )
      );
  end if;
end $$;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='reward_claims' and policyname='reward_claims_insert_self'
  ) then
    create policy reward_claims_insert_self on public.reward_claims
      for insert to authenticated
      with check (
        user_id=(select auth.uid())
        and exists (
          select 1 from public.rewards r
          where r.id=reward_claims.reward_id
            and r.track_id is not distinct from reward_claims.track_id
        )
        and exists (
          select 1 from public.user_tracks ut
          where ut.user_id=(select auth.uid())
            and ut.track_id=reward_claims.track_id
            and ut.archived_at is null
        )
      );
  end if;
end $$;

commit;
