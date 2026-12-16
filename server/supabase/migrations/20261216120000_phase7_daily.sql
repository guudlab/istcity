-- iCityLive Phase 7, step 7.2: login streak and daily tasks (architecture §20.2, §20.3).
-- Same rules as Phases 4–6: money changes only inside the security-definer functions below;
-- the API role executes them and reads the tables. Numbers come from the `engagement` key of
-- the newest game.economy_versions row (economy/engagement.json, economy v4); without it the
-- functions answer `economy_unavailable`. Every reward is one ledger transaction against
-- system:rewards with a deterministic idempotency key, so a repeated claim replays the first.

-- -------------------------------------------------------- ledger extensions
alter table game.ledger_tx drop constraint ledger_tx_kind_check,
  add constraint ledger_tx_kind_check check (kind in ('grant', 'purchase', 'income', 'admin', 'business', 'upgrade', 'event',
    'offer', 'refund', 'trade', 'like_tip', 'streak_reward', 'task_reward', 'achievement_reward'));
alter table game.ledger_postings drop constraint ledger_postings_account_check,
  add constraint ledger_postings_account_check
  check (account ~ '^(player:[0-9a-f-]{36}|escrow:[0-9a-f-]{36}|system:(grants|sales|income|admin|business|events|fees|visits|rewards))$');

-- ------------------------------------------------------------------- tables
create table game.streaks (
  user_id  uuid    primary key references game.players on delete cascade,
  current  integer not null check (current >= 1),
  longest  integer not null check (longest >= current),
  last_day date    not null
);

create table game.streak_claims (
  user_id    uuid    not null references game.players on delete cascade,
  day        date    not null,
  streak_day integer not null check (streak_day >= 1),
  amount     bigint  not null check (amount > 0),
  claim_tx   uuid    not null references game.ledger_tx deferrable initially deferred,
  primary key (user_id, day)
);

create table game.daily_tasks (
  user_id  uuid    not null references game.players on delete cascade,
  day      date    not null,
  slot     integer not null check (slot between 1 and 10),
  kind     text    not null check (kind ~ '^[a-z][a-z_]{1,23}$'),
  target   integer not null check (target between 1 and 100),
  claim_tx uuid    references game.ledger_tx deferrable initially deferred,
  primary key (user_id, day, slot)
);

create table game.daily_bonus (
  user_id  uuid not null references game.players on delete cascade,
  day      date not null,
  claim_tx uuid not null references game.ledger_tx deferrable initially deferred,
  primary key (user_id, day)
);

alter table game.streaks       enable row level security;
alter table game.streak_claims enable row level security;
alter table game.daily_tasks   enable row level security;
alter table game.daily_bonus   enable row level security;
revoke all on game.streaks, game.streak_claims, game.daily_tasks, game.daily_bonus from public, anon, authenticated;
grant select on game.streaks, game.streak_claims, game.daily_tasks, game.daily_bonus to icitylive_api;
create policy api_read on game.streaks       for select to icitylive_api using (true);
create policy api_read on game.streak_claims for select to icitylive_api using (true);
create policy api_read on game.daily_tasks   for select to icitylive_api using (true);
create policy api_read on game.daily_bonus   for select to icitylive_api using (true);

-- Indexes for counting a day's actions (§20.3).
create index if not exists likes_user_day on game.likes (user_id, day);
create index if not exists offers_buyer_created on game.offers (buyer_id, created_at);
create index if not exists ownership_events_owner_at on game.ownership_events (owner_id, at);

-- ---------------------------------------------------------------- helpers
-- The engagement block of the newest economy version, or null before economy v4 is imported.
create function game.engagement() returns jsonb
language sql stable set search_path = '' as $$
  select game.current_economy() -> 'engagement'
$$;

-- Today in Istanbul (§17.3 calendar days).
create function game.istanbul_today() returns date
language sql stable set search_path = '' as $$ select (now() at time zone 'Europe/Istanbul')::date $$;

-- The player's hourly income: Σ ownership.income_per_hour (the rate the top bar shows).
create function game.income_rate(p_user uuid) returns bigint
language sql stable set search_path = '' as $$
  select coalesce(sum(income_per_hour), 0)::bigint from game.ownership where owner_id = p_user
$$;

-- max(floor, hours × rate), whole Akçe, rounded half up. Mirrors engagement.ts hoursOfIncome.
create function game.hours_reward(p_rate bigint, p_hours numeric, p_floor bigint) returns bigint
language sql immutable set search_path = '' as $$
  select greatest(p_floor, game.div_round(greatest(p_rate, 0)::numeric * round(p_hours * 100), 100))
$$;

-- What the server knows when the day's tasks are picked (engagement.ts TaskFacts).
create function game.task_facts(p_user uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'buildings', (select count(*) from game.ownership where owner_id = p_user),
    'businesses', (select count(*) from game.businesses where owner_id = p_user),
    'empty_buildings', (select count(*) from game.ownership o where o.owner_id = p_user
                          and not exists (select 1 from game.businesses b where b.property_id = o.property_id)),
    'max_properties', (game.current_economy() ->> 'max_properties_per_player')::integer,
    'has_name', (select display_name is not null from game.players where user_id = p_user),
    'linked', (select linked from game.players where user_id = p_user))
$$;

-- Progress of a task kind on an Istanbul day, counted from rows the game already writes (§20.3).
create function game.task_progress(p_user uuid, p_kind text, p_day date) returns integer
language plpgsql stable security definer set search_path = '' as $$
declare
  t0 timestamptz := p_day::timestamp at time zone 'Europe/Istanbul';
  t1 timestamptz := (p_day + 1)::timestamp at time zone 'Europe/Istanbul';
begin
  return case p_kind
    when 'collect' then (select count(*) from game.ledger_tx where user_id = p_user and kind = 'income' and created_at >= t0 and created_at < t1)
    when 'event'   then (select count(*) from game.business_events where owner_id = p_user and status = 'done' and completed_at >= t0 and completed_at < t1)
    when 'upgrade' then (select count(*) from game.ledger_tx where user_id = p_user and kind = 'upgrade' and created_at >= t0 and created_at < t1)
    when 'open'    then (select count(*) from game.ledger_tx where user_id = p_user and kind = 'business' and created_at >= t0 and created_at < t1)
    when 'buy'     then (select count(*) from game.ownership_events where owner_id = p_user and event in ('acquired', 'traded') and at >= t0 and at < t1)
    when 'like'    then (select count(*) from game.likes where user_id = p_user and day = p_day)
    when 'chat'    then (select count(*) from game.chat_messages where user_id = p_user and not hidden and created_at >= t0 and created_at < t1)
    when 'offer'   then (select count(*) from game.offers where buyer_id = p_user and created_at >= t0 and created_at < t1)
    else 0 end;
end $$;

-- One reward: ledger transaction (player +, system:rewards −), wallet, XP. Caller holds the wallet lock.
create function game.book_reward(p_user uuid, p_tx uuid, p_kind text, p_key text, p_request jsonb, p_result jsonb,
  p_amount bigint, p_xp integer) returns void
language plpgsql set search_path = '' as $$
begin
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (p_tx, p_user, p_kind, p_key, p_request, p_result,
    (select economy_version from game.economy_versions order by economy_version desc limit 1));
  insert into game.ledger_postings (tx_id, account, amount) values
    (p_tx, 'player:' || p_user, p_amount), (p_tx, 'system:rewards', -p_amount);
  update game.wallets set balance = balance + p_amount, updated_at = now() where user_id = p_user;
  if p_xp > 0 then update game.players set xp = xp + p_xp where user_id = p_user; end if;
end $$;

-- Locks the player's wallet (one write at a time per player) and replays a claim already booked
-- under p_key. Returns null to go on, or the answer to return.
create function game.begin_claim(p_user uuid, p_key text) returns jsonb
language plpgsql set search_path = '' as $$
declare bal bigint; prev jsonb;
begin
  if game.engagement() is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  select balance into bal from game.wallets where user_id = p_user for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_wallet'); end if;
  select result into prev from game.ledger_tx where user_id = p_user and idempotency_key = p_key;
  if found then return prev || jsonb_build_object('replayed', true); end if;
  if not game.bump_rate(p_user, (game.current_economy() #>> '{rate_limit,writes_per_minute}')::integer) then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;
  return null;
end $$;

-- ---------------------------------------------------------------- streak §20.2
create function game.claim_streak(p_user uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  eng jsonb := game.engagement();
  today date := game.istanbul_today();
  k text := 'streak:' || game.istanbul_today();
  st jsonb := game.begin_claim(p_user, 'streak:' || game.istanbul_today());
  s_cur integer;
  s_longest integer;
  s_last date;
  cur integer;
  v_longest integer;
  cal integer;
  amt bigint;
  xp integer;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if st is not null then return st; end if;
  select current, longest, last_day into s_cur, s_longest, s_last from game.streaks where user_id = p_user for update;
  cur := case when s_last = today - 1 then s_cur + 1 else 1 end;
  v_longest := greatest(cur, coalesce(s_longest, 0));
  cal := ((cur - 1) % jsonb_array_length(eng #> '{streak,rewards}')) + 1;
  amt := (eng #>> array['streak', 'rewards', (cal - 1)::text])::bigint;
  xp := (eng #>> '{streak,xp}')::integer;
  res := jsonb_build_object('ok', true, 'day', today, 'current', cur, 'longest', v_longest, 'calendar_day', cal,
    'amount', amt, 'xp', xp, 'balance', (select balance from game.wallets where user_id = p_user) + amt, 'tx_id', tid);
  perform game.book_reward(p_user, tid, 'streak_reward', k, jsonb_build_object('day', today), res, amt, xp);
  insert into game.streaks (user_id, current, longest, last_day) values (p_user, cur, v_longest, today)
  on conflict (user_id) do update set current = excluded.current, longest = excluded.longest, last_day = excluded.last_day;
  insert into game.streak_claims (user_id, day, streak_day, amount, claim_tx) values (p_user, today, cur, amt, tid);
  return res;
end $$;

-- ------------------------------------------------------------ daily tasks §20.3
-- Stores the day's tasks the API picked (engagement.ts pickTasks) unless the day already has
-- some: the first pick wins, so parallel first reads agree. Returns the stored tasks.
create function game.ensure_daily_tasks(p_user uuid, p_kinds text[], p_targets integer[]) returns integer
language plpgsql security definer set search_path = '' as $$
declare today date := game.istanbul_today(); n integer;
begin
  if game.engagement() is null then return 0; end if;
  if coalesce(array_length(p_kinds, 1), 0) <> coalesce(array_length(p_targets, 1), 0)
     or coalesce(array_length(p_kinds, 1), 0) > (game.engagement() #>> '{tasks,per_day}')::integer then
    raise exception 'bad task pick' using errcode = 'invalid_parameter_value';
  end if;
  perform 1 from game.players where user_id = p_user for update;
  select count(*) into n from game.daily_tasks where user_id = p_user and day = today;
  if n = 0 and coalesce(array_length(p_kinds, 1), 0) > 0 then
    insert into game.daily_tasks (user_id, day, slot, kind, target)
    select p_user, today, i, p_kinds[i], p_targets[i] from generate_subscripts(p_kinds, 1) i;
    n := array_length(p_kinds, 1);
  end if;
  return n;
end $$;

-- Today's streak, tasks with progress and rewards, and the bonus, for GET /v1/me/daily.
create function game.daily_state(p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  eng jsonb := game.engagement();
  today date := game.istanbul_today();
  rate bigint := game.income_rate(p_user);
  s_cur integer;
  s_longest integer;
  s_last date;
  live integer := 0;
  claimed boolean := false;
  next_cal integer;
  tasks jsonb;
  n integer;
  n_claimed integer;
  bonus_tx uuid;
begin
  if eng is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  select current, longest, last_day into s_cur, s_longest, s_last from game.streaks where user_id = p_user;
  if s_last is not null then
    claimed := s_last = today;
    live := case when s_last >= today - 1 then s_cur else 0 end;
  end if;
  next_cal := case when claimed then ((live - 1) % jsonb_array_length(eng #> '{streak,rewards}')) + 1
                   else (live % jsonb_array_length(eng #> '{streak,rewards}')) + 1 end;
  select coalesce(jsonb_agg(jsonb_build_object('slot', t.slot, 'kind', t.kind, 'target', t.target,
           'progress', least(game.task_progress(p_user, t.kind, today), t.target),
           'reward', coalesce((x.result ->> 'amount')::bigint,
                       game.hours_reward(rate, (eng #>> '{tasks,reward_hours}')::numeric, (eng #>> '{tasks,reward_min}')::bigint)),
           'xp', (eng #>> '{tasks,xp}')::integer, 'claimed', t.claim_tx is not null) order by t.slot), '[]'::jsonb),
         count(*), count(t.claim_tx)
    into tasks, n, n_claimed
    from game.daily_tasks t left join game.ledger_tx x on x.tx_id = t.claim_tx
   where t.user_id = p_user and t.day = today;
  select b.claim_tx into bonus_tx from game.daily_bonus b where b.user_id = p_user and b.day = today;
  return jsonb_build_object('ok', true, 'day', today,
    'day_ends_at', (today + 1)::timestamp at time zone 'Europe/Istanbul',
    'streak', jsonb_build_object('current', live, 'longest', coalesce(s_longest, 0), 'claimed_today', claimed,
      'calendar_day', next_cal, 'rewards', eng #> '{streak,rewards}', 'xp', (eng #>> '{streak,xp}')::integer),
    'tasks', tasks,
    'bonus', jsonb_build_object('ready', n > 0 and n_claimed = n and bonus_tx is null, 'claimed', bonus_tx is not null,
      'reward', game.hours_reward(rate, (eng #>> '{tasks,bonus_hours}')::numeric, (eng #>> '{tasks,bonus_min}')::bigint),
      'xp', (eng #>> '{tasks,bonus_xp}')::integer));
end $$;

create function game.claim_task(p_user uuid, p_slot integer) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  eng jsonb := game.engagement();
  today date := game.istanbul_today();
  k text := 'task:' || game.istanbul_today() || ':' || p_slot;
  st jsonb := game.begin_claim(p_user, 'task:' || game.istanbul_today() || ':' || p_slot);
  t record;
  prog integer;
  amt bigint;
  xp integer;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if st is not null then return st; end if;
  select * into t from game.daily_tasks where user_id = p_user and day = today and slot = p_slot for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  prog := game.task_progress(p_user, t.kind, today);
  if prog < t.target then
    return jsonb_build_object('ok', false, 'error', 'not_ready', 'progress', prog, 'target', t.target);
  end if;
  amt := game.hours_reward(game.income_rate(p_user), (eng #>> '{tasks,reward_hours}')::numeric, (eng #>> '{tasks,reward_min}')::bigint);
  xp := (eng #>> '{tasks,xp}')::integer;
  res := jsonb_build_object('ok', true, 'day', today, 'slot', p_slot, 'kind', t.kind, 'amount', amt, 'xp', xp,
    'balance', (select balance from game.wallets where user_id = p_user) + amt, 'tx_id', tid);
  perform game.book_reward(p_user, tid, 'task_reward', k, jsonb_build_object('day', today, 'slot', p_slot), res, amt, xp);
  update game.daily_tasks set claim_tx = tid where user_id = p_user and day = today and slot = p_slot;
  return res;
end $$;

create function game.claim_bonus(p_user uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  eng jsonb := game.engagement();
  today date := game.istanbul_today();
  k text := 'bonus:' || game.istanbul_today();
  st jsonb := game.begin_claim(p_user, 'bonus:' || game.istanbul_today());
  n integer;
  n_claimed integer;
  amt bigint;
  xp integer;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if st is not null then return st; end if;
  select count(*), count(claim_tx) into n, n_claimed from game.daily_tasks where user_id = p_user and day = today;
  if n = 0 or n_claimed < n then
    return jsonb_build_object('ok', false, 'error', 'not_ready', 'progress', n_claimed, 'target', n);
  end if;
  amt := game.hours_reward(game.income_rate(p_user), (eng #>> '{tasks,bonus_hours}')::numeric, (eng #>> '{tasks,bonus_min}')::bigint);
  xp := (eng #>> '{tasks,bonus_xp}')::integer;
  res := jsonb_build_object('ok', true, 'day', today, 'amount', amt, 'xp', xp,
    'balance', (select balance from game.wallets where user_id = p_user) + amt, 'tx_id', tid);
  perform game.book_reward(p_user, tid, 'task_reward', k, jsonb_build_object('day', today, 'bonus', true), res, amt, xp);
  insert into game.daily_bonus (user_id, day, claim_tx) values (p_user, today, tid);
  return res;
end $$;

revoke all on function game.engagement(), game.istanbul_today(), game.income_rate(uuid), game.hours_reward(bigint, numeric, bigint),
  game.task_facts(uuid), game.task_progress(uuid, text, date), game.book_reward(uuid, uuid, text, text, jsonb, jsonb, bigint, integer),
  game.begin_claim(uuid, text), game.claim_streak(uuid), game.ensure_daily_tasks(uuid, text[], integer[]),
  game.daily_state(uuid), game.claim_task(uuid, integer), game.claim_bonus(uuid) from public, anon, authenticated;
grant execute on function game.engagement(), game.istanbul_today(), game.task_facts(uuid), game.task_progress(uuid, text, date),
  game.claim_streak(uuid), game.ensure_daily_tasks(uuid, text[], integer[]), game.daily_state(uuid),
  game.claim_task(uuid, integer), game.claim_bonus(uuid) to icitylive_api;
