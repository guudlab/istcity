-- iCityLive Phase 5: server-timed business events (architecture §17.3).
-- The client plays the mini-game; the server decides when an event exists, checks the
-- timing of the completion and pays a fixed reward, at most `daily_limit` a day per player.

create table game.business_events (
  event_id     uuid primary key default gen_random_uuid(),
  property_id  uuid    not null references game.businesses on delete cascade,
  owner_id     uuid    not null references game.players on delete cascade,
  kind         text    not null,
  tasks        integer not null check (tasks between 1 and 20),
  offered_at   timestamptz not null default now(),
  expires_at   timestamptz not null,
  started_at   timestamptz,
  completed_at timestamptz,
  status       text    not null default 'offered' check (status in ('offered', 'started', 'done', 'missed')),
  reward       bigint  check (reward > 0),
  tx_id        uuid    references game.ledger_tx deferrable initially deferred,
  check ((status = 'done') = (tx_id is not null))
);
-- At most one open event per business.
create unique index business_events_open on game.business_events (property_id) where status in ('offered', 'started');
create index business_events_owner_done on game.business_events (owner_id, completed_at) where status = 'done';

alter table game.business_events enable row level security;
revoke all on game.business_events from public, anon, authenticated;
grant select on game.business_events to icitylive_api;
create policy api_read on game.business_events for select to icitylive_api using (true);

-- Next event 60–180 min (config) from now, chosen by the server.
create function game.next_event_time(p_cat jsonb) returns timestamptz
language sql volatile set search_path = '' as $$
  select now() + make_interval(mins => ((p_cat #>> '{events,spacing_min_minutes}')::integer
    + floor(random() * ((p_cat #>> '{events,spacing_max_minutes}')::integer - (p_cat #>> '{events,spacing_min_minutes}')::integer + 1)))::integer)
$$;

-- Closes an open event as missed and schedules the next one.
create function game.miss_event(p_cat jsonb, p_event uuid) returns void
language plpgsql set search_path = '' as $$
declare pid uuid;
begin
  update game.business_events set status = 'missed', completed_at = now() where event_id = p_event returning property_id into pid;
  update game.businesses set next_event_at = game.next_event_time(p_cat) where property_id = pid;
end $$;

-- Start of the Istanbul calendar day, for the daily limit.
create function game.istanbul_day_start() returns timestamptz
language sql stable set search_path = '' as $$
  select (date_trunc('day', now() at time zone 'Europe/Istanbul')) at time zone 'Europe/Istanbul'
$$;

-- Expires stale events and offers new ones for a player's businesses whose time has come.
-- Called by the API before it shows businesses; returns the player's open events.
create function game.refresh_events(p_user uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cat jsonb := game.business_catalog();
  e record;
  b record;
  t jsonb;
begin
  if cat is null then return '[]'::jsonb; end if;
  for e in select ev.event_id from game.business_events ev
            where ev.owner_id = p_user and (
              (ev.status = 'offered' and ev.expires_at < now()) or
              (ev.status = 'started' and ev.started_at + make_interval(secs => (cat #>> '{events,window_s}')::integer + (cat #>> '{events,grace_s}')::integer) < now()))
  loop
    perform game.miss_event(cat, e.event_id);
  end loop;
  for b in select bz.property_id, bz.type from game.businesses bz
            where bz.owner_id = p_user and bz.next_event_at <= now()
              and not exists (select 1 from game.business_events ev where ev.property_id = bz.property_id and ev.status in ('offered', 'started'))
  loop
    t := game.business_type(cat, b.type);
    if t is null then continue; end if;
    insert into game.business_events (property_id, owner_id, kind, tasks, expires_at)
    values (b.property_id, p_user, t #>> '{event,id}',
      (cat #>> '{events,tasks_min}')::integer + floor(random() * ((cat #>> '{events,tasks_max}')::integer - (cat #>> '{events,tasks_min}')::integer + 1))::integer,
      now() + make_interval(mins => (cat #>> '{events,offer_expires_minutes}')::integer))
    on conflict do nothing;
  end loop;
  return coalesce((select jsonb_agg(jsonb_build_object('event_id', ev.event_id, 'property_id', ev.property_id, 'kind', ev.kind,
      'tasks', ev.tasks, 'status', ev.status, 'expires_at', ev.expires_at, 'started_at', ev.started_at) order by ev.offered_at)
    from game.business_events ev where ev.owner_id = p_user and ev.status in ('offered', 'started')), '[]'::jsonb);
end $$;

-- "Başla": starts an offered event. Idempotent: starting a started event returns it.
create function game.start_event(p_user uuid, p_event uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb := game.current_economy();
  cat jsonb := cfg -> 'businesses';
  ev record;
begin
  if cat is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  perform 1 from game.wallets where user_id = p_user for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_wallet'); end if;
  if not game.bump_rate(p_user, (cfg #>> '{rate_limit,writes_per_minute}')::integer) then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;
  select * into ev from game.business_events where event_id = p_event and owner_id = p_user;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if ev.status = 'offered' and ev.expires_at < now() then
    perform game.miss_event(cat, p_event);
    return jsonb_build_object('ok', false, 'error', 'event_expired');
  end if;
  if ev.status = 'offered' then
    update game.business_events set status = 'started', started_at = now() where event_id = p_event returning * into ev;
  elsif ev.status <> 'started' then
    return jsonb_build_object('ok', false, 'error', 'event_expired');
  end if;
  return jsonb_build_object('ok', true, 'event_id', ev.event_id, 'tasks', ev.tasks, 'started_at', ev.started_at,
    'window_s', (cat #>> '{events,window_s}')::integer, 'min_s', ev.tasks * (cat #>> '{events,min_s_per_task}')::integer);
end $$;

-- "Bitir": completes a started event and pays its reward (§17.3).
create function game.complete_event(p_user uuid, p_event uuid, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  req jsonb := jsonb_build_object('event_id', p_event);
  st jsonb := game.begin_write(p_user, p_key, 'event', req);
  cfg jsonb;
  cat jsonb;
  ev record;
  o record;
  elapsed numeric;
  done_today integer;
  v_reward bigint;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if not coalesce((st ->> 'go')::boolean, false) then return st; end if;
  cfg := game.current_economy(); cat := cfg -> 'businesses';
  select * into ev from game.business_events where event_id = p_event and owner_id = p_user for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if ev.status = 'done' then return jsonb_build_object('ok', false, 'error', 'event_done'); end if;
  if ev.status <> 'started' then return jsonb_build_object('ok', false, 'error', 'event_not_ready'); end if;
  elapsed := extract(epoch from (now() - ev.started_at));
  if elapsed < ev.tasks * (cat #>> '{events,min_s_per_task}')::integer then
    return jsonb_build_object('ok', false, 'error', 'too_fast', 'min_s', ev.tasks * (cat #>> '{events,min_s_per_task}')::integer);
  end if;
  if elapsed > (cat #>> '{events,window_s}')::integer + (cat #>> '{events,grace_s}')::integer then
    perform game.miss_event(cat, p_event);
    return jsonb_build_object('ok', false, 'error', 'event_expired');
  end if;
  select count(*) into done_today from game.business_events
   where owner_id = p_user and status = 'done' and completed_at >= game.istanbul_day_start();
  if done_today >= (cat #>> '{events,daily_limit}')::integer then
    perform game.miss_event(cat, p_event);
    return jsonb_build_object('ok', false, 'error', 'event_limit', 'limit', (cat #>> '{events,daily_limit}')::integer);
  end if;

  select income_per_hour into o from game.ownership where property_id = ev.property_id;
  v_reward := greatest(1, game.div_round(o.income_per_hour::numeric * game.h100(cat -> 'events' -> 'reward_hours')
    * (100 + game.upgrade_sum(cat, ev.property_id, (select type from game.businesses where property_id = ev.property_id), 'event_reward_pct')), 10000));
  update game.business_events set status = 'done', completed_at = now(), reward = v_reward, tx_id = tid where event_id = p_event;
  update game.businesses set next_event_at = game.next_event_time(cat) where property_id = ev.property_id;
  res := jsonb_build_object('ok', true, 'event_id', p_event, 'property_id', ev.property_id, 'reward', v_reward,
    'balance', (st ->> 'balance')::bigint + v_reward, 'tx_id', tid, 'events_today', done_today + 1);
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, p_user, 'event', p_key, req, res, (cfg ->> 'economy_version')::integer);
  insert into game.ledger_postings (tx_id, account, amount) values
    (tid, 'player:' || p_user, v_reward), (tid, 'system:events', -v_reward);
  update game.wallets set balance = balance + v_reward, updated_at = now() where user_id = p_user;
  return res;
end $$;

revoke all on function game.next_event_time(jsonb), game.miss_event(jsonb, uuid), game.istanbul_day_start(),
  game.refresh_events(uuid), game.start_event(uuid, uuid), game.complete_event(uuid, uuid, text) from public, anon, authenticated;
grant execute on function game.refresh_events(uuid), game.start_event(uuid, uuid), game.complete_event(uuid, uuid, text),
  game.istanbul_day_start() to icitylive_api;
