-- Phase 7 step 7.6 (architecture §20.5): what the client needs to plan its local phone
-- reminders, added to the heartbeat answer (GET /v1/me): the live streak, whether today is
-- claimed, and when the player's next business event is due. Read-only; no money moves.

create or replace function game.me_counts(p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  today date := game.istanbul_today();
  claimable integer := 0;
  st jsonb;
  s_cur integer;
  s_last date;
  live integer := 0;
  claimed boolean := false;
begin
  if game.engagement() is not null then
    claimable := (case when exists (select 1 from game.streaks where user_id = p_user and last_day = today) then 0 else 1 end)
      + (select count(*) from game.daily_tasks t where t.user_id = p_user and t.day = today and t.claim_tx is null
           and game.task_progress(p_user, t.kind, today) >= t.target)
      + (case when exists (select 1 from game.daily_tasks where user_id = p_user and day = today)
               and not exists (select 1 from game.daily_tasks where user_id = p_user and day = today and claim_tx is null)
               and not exists (select 1 from game.daily_bonus where user_id = p_user and day = today) then 1 else 0 end);
    st := game.achievements_state(p_user);
    claimable := claimable + (select count(*) from jsonb_array_elements(st -> 'achievements') a where (a ->> 'claimable')::boolean);
  end if;
  select current, last_day into s_cur, s_last from game.streaks where user_id = p_user;
  if s_last is not null then
    claimed := s_last = today;
    live := case when s_last >= today - 1 then s_cur else 0 end;
  end if;
  return jsonb_build_object(
    'unread', (select count(*) from game.notifications where user_id = p_user and read_at is null),
    'claimable', claimable,
    'streak', jsonb_build_object('current', live, 'claimed_today', claimed),
    'next_event_at', (select to_char(min(b.next_event_at) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
                      from game.businesses b where b.owner_id = p_user));
end $$;

revoke all on function game.me_counts(uuid) from public, anon, authenticated;
grant execute on function game.me_counts(uuid) to icitylive_api;
