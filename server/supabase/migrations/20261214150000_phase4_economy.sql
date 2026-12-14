-- iCityLive Phase 4: wallets, double-entry ledger, ownership (architecture §15.4, §15.5).
-- Money and ownership change ONLY inside the security-definer functions at the end of
-- this file. The API role may execute them and read the tables; it cannot insert,
-- update or delete wallets, ledger rows or ownership itself. anon/authenticated reach nothing.

-- ------------------------------------------------------------- economy config
-- Copy of server/economy/config.json, written by the import/curation run (step 4.3).
-- The write functions read the newest row, so the numbers come from the reviewed file,
-- never from a request.
create table game.economy_versions (
  economy_version integer primary key check (economy_version > 0),
  config          jsonb   not null,
  applied_at      timestamptz not null default now()
);

-- ------------------------------------------------------------------- prices
-- One row per for-sale (or owned) property and curation run (written in step 4.3).
create table game.property_prices (
  property_id     uuid    not null references game.properties on delete cascade,
  run_id          bigint  not null references game.curation_runs on delete cascade,
  price           bigint  not null check (price > 0),
  income_per_hour bigint  not null check (income_per_hour > 0),
  economy_version integer not null references game.economy_versions,
  primary key (property_id, run_id)
);

-- ------------------------------------------------------------------ wallets
create table game.wallets (
  user_id    uuid   primary key references game.players on delete cascade,
  balance    bigint not null default 0 check (balance >= 0),
  updated_at timestamptz not null default now()
);

-- ------------------------------------------------------------------- ledger
-- user_id is not a foreign key: the ledger outlives deleted accounts.
create table game.ledger_tx (
  tx_id           uuid primary key default gen_random_uuid(),
  user_id         uuid    not null,
  kind            text    not null check (kind in ('grant', 'purchase', 'income', 'admin')),
  idempotency_key text    not null check (length(idempotency_key) between 1 and 100),
  request         jsonb   not null default '{}'::jsonb,
  result          jsonb   not null default '{}'::jsonb,
  economy_version integer not null references game.economy_versions,
  created_at      timestamptz not null default now(),
  unique (user_id, idempotency_key)
);
create index ledger_tx_user on game.ledger_tx (user_id, created_at);

create table game.ledger_postings (
  posting_id bigint generated always as identity primary key,
  tx_id      uuid   not null references game.ledger_tx,
  account    text   not null check (account ~ '^(player:[0-9a-f-]{36}|system:(grants|sales|income|admin))$'),
  amount     bigint not null check (amount <> 0)
);
create index ledger_postings_tx on game.ledger_postings (tx_id);
create index ledger_postings_account on game.ledger_postings (account);

-- The postings of a transaction sum to zero, checked at commit.
create function game.check_tx_balanced() returns trigger
language plpgsql set search_path = '' as $$
declare s numeric;
begin
  select coalesce(sum(amount), 0) into s from game.ledger_postings where tx_id = new.tx_id;
  if s <> 0 then
    raise exception 'ledger transaction % does not balance (sum %)', new.tx_id, s using errcode = 'check_violation';
  end if;
  return null;
end $$;
create constraint trigger ledger_postings_balanced after insert on game.ledger_postings
  deferrable initially deferred for each row execute function game.check_tx_balanced();

-- The ledger and the ownership log are append-only, for everyone.
create function game.append_only() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise exception '% is append-only', tg_table_name using errcode = 'insufficient_privilege';
end $$;
create trigger ledger_tx_append_only before update or delete on game.ledger_tx
  for each row execute function game.append_only();
create trigger ledger_postings_append_only before update or delete on game.ledger_postings
  for each row execute function game.append_only();

-- ---------------------------------------------------------------- ownership
-- property_id is the primary key: one owner per property, enforced here.
create table game.ownership (
  property_id       uuid   primary key references game.properties,
  owner_id          uuid   not null references game.players on delete cascade,
  acquired_at       timestamptz not null default now(),
  price_paid        bigint not null check (price_paid > 0),
  income_per_hour   bigint not null check (income_per_hour > 0),
  last_collected_at timestamptz not null default now(),
  purchase_tx       uuid   not null references game.ledger_tx deferrable initially deferred
);
create index ownership_owner on game.ownership (owner_id);

create table game.ownership_events (
  event_id    bigint generated always as identity primary key,
  property_id uuid   not null,
  owner_id    uuid   not null,
  event       text   not null check (event in ('acquired', 'retired_review')),
  tx_id       uuid,
  note        text   not null default '',
  at          timestamptz not null default now()
);
create index ownership_events_property on game.ownership_events (property_id);
create trigger ownership_events_append_only before update or delete on game.ownership_events
  for each row execute function game.append_only();

-- ------------------------------------------------------------ rate counters
create table game.rate_counters (
  user_id      uuid primary key,
  window_start timestamptz not null,
  n            integer not null
);

-- ---------------------------------------------------------------- lock-down
alter table game.economy_versions enable row level security;
alter table game.property_prices  enable row level security;
alter table game.wallets          enable row level security;
alter table game.ledger_tx        enable row level security;
alter table game.ledger_postings  enable row level security;
alter table game.ownership        enable row level security;
alter table game.ownership_events enable row level security;
alter table game.rate_counters    enable row level security;

revoke all on all tables    in schema game from public, anon, authenticated;
revoke all on all sequences in schema game from public, anon, authenticated;

-- The API role reads (GET endpoints); it writes only through the functions below.
grant select on game.economy_versions, game.property_prices, game.wallets, game.ledger_tx,
  game.ledger_postings, game.ownership, game.ownership_events to icitylive_api;
create policy api_read on game.economy_versions for select to icitylive_api using (true);
create policy api_read on game.property_prices  for select to icitylive_api using (true);
create policy api_read on game.wallets          for select to icitylive_api using (true);
create policy api_read on game.ledger_tx        for select to icitylive_api using (true);
create policy api_read on game.ledger_postings  for select to icitylive_api using (true);
create policy api_read on game.ownership        for select to icitylive_api using (true);
create policy api_read on game.ownership_events for select to icitylive_api using (true);

-- ---------------------------------------------------------------- functions
-- All return jsonb {ok: true, ...} or {ok: false, error: <code>, ...}; the API maps
-- error codes to HTTP statuses (§15.6). Business failures return instead of raising,
-- so rate counters persist; nothing about money is written on a failure.

-- Newest economy config, or null.
create function game.current_economy() returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_set(config, '{economy_version}', to_jsonb(economy_version))
  from game.economy_versions order by economy_version desc limit 1
$$;

-- Counts one write call; false when the player is over the per-minute limit.
create function game.bump_rate(p_user uuid, p_limit integer) returns boolean
language plpgsql set search_path = '' as $$
declare cnt integer;
begin
  insert into game.rate_counters as r (user_id, window_start, n) values (p_user, now(), 1)
  on conflict (user_id) do update set
    window_start = case when r.window_start < now() - interval '1 minute' then now() else r.window_start end,
    n            = case when r.window_start < now() - interval '1 minute' then 1 else r.n + 1 end
  returning n into cnt;
  return cnt <= p_limit;
end $$;

-- Wallet with the starting grant, once per player (§15.1). The player row must exist.
create function game.grant_starting(p_user uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb := game.current_economy();
  amt bigint;
  tid uuid;
  bal bigint;
begin
  if cfg is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  if not exists (select 1 from game.players where user_id = p_user) then
    return jsonb_build_object('ok', false, 'error', 'no_player');
  end if;
  insert into game.wallets (user_id) values (p_user) on conflict (user_id) do nothing;
  perform 1 from game.wallets where user_id = p_user for update;
  amt := (cfg ->> 'starting_grant')::bigint;
  insert into game.ledger_tx (user_id, kind, idempotency_key, request, result, economy_version)
  values (p_user, 'grant', 'starting_grant', '{}'::jsonb, jsonb_build_object('amount', amt), (cfg ->> 'economy_version')::integer)
  on conflict (user_id, idempotency_key) do nothing
  returning tx_id into tid;
  if tid is not null then
    insert into game.ledger_postings (tx_id, account, amount) values
      (tid, 'player:' || p_user, amt), (tid, 'system:grants', -amt);
    update game.wallets set balance = balance + amt, updated_at = now() where user_id = p_user;
  end if;
  select balance into bal from game.wallets where user_id = p_user;
  return jsonb_build_object('ok', true, 'granted', tid is not null, 'balance', bal);
end $$;

-- Buys a for-sale property at its list price (§15.5).
create function game.purchase(p_user uuid, p_property uuid, p_expected bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb := game.current_economy();
  bal bigint;
  prev record;
  cur record;
  pr  record;
  owned integer;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if cfg is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  if p_key is null or length(p_key) not between 1 and 100 or p_key = 'starting_grant' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  -- One player's writes run one after another from here on.
  select balance into bal from game.wallets where user_id = p_user for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_wallet'); end if;

  select kind, request, result into prev from game.ledger_tx where user_id = p_user and idempotency_key = p_key;
  if found then
    if prev.kind = 'purchase' and prev.request ->> 'property_id' = p_property::text then
      return prev.result || jsonb_build_object('replayed', true);
    end if;
    return jsonb_build_object('ok', false, 'error', 'idempotency_conflict');
  end if;
  if not game.bump_rate(p_user, (cfg #>> '{rate_limit,writes_per_minute}')::integer) then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;

  select c.listing, c.run_id, z.state as zone_state, p.retired_snapshot
    into cur
    from game.properties p
    left join game.property_curation c using (property_id)
    left join game.zones z on z.zone_id = c.zone_id
   where p.property_id = p_property;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if exists (select 1 from game.ownership where property_id = p_property) then
    return jsonb_build_object('ok', false, 'error', 'already_owned');
  end if;
  if cur.listing is distinct from 'for_sale' or cur.zone_state is distinct from 'open' or cur.retired_snapshot is not null then
    return jsonb_build_object('ok', false, 'error', 'not_for_sale');
  end if;
  select price, income_per_hour into pr from game.property_prices where property_id = p_property and run_id = cur.run_id;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_for_sale'); end if;
  if pr.price <> p_expected then
    return jsonb_build_object('ok', false, 'error', 'price_changed', 'price', pr.price);
  end if;
  select count(*) into owned from game.ownership where owner_id = p_user;
  if owned >= (cfg ->> 'max_properties_per_player')::integer then
    return jsonb_build_object('ok', false, 'error', 'limit_reached', 'limit', (cfg ->> 'max_properties_per_player')::integer);
  end if;
  if bal < pr.price then
    return jsonb_build_object('ok', false, 'error', 'insufficient_funds', 'price', pr.price, 'balance', bal);
  end if;

  -- Two buyers at once: the second waits on the primary key, then inserts nothing.
  insert into game.ownership (property_id, owner_id, price_paid, income_per_hour, purchase_tx)
  values (p_property, p_user, pr.price, pr.income_per_hour, tid)
  on conflict (property_id) do nothing;
  if not found then return jsonb_build_object('ok', false, 'error', 'already_owned'); end if;

  res := jsonb_build_object('ok', true, 'property_id', p_property, 'price', pr.price,
    'income_per_hour', pr.income_per_hour, 'balance', bal - pr.price, 'tx_id', tid);
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, p_user, 'purchase', p_key,
    jsonb_build_object('property_id', p_property, 'expected_price', p_expected), res, (cfg ->> 'economy_version')::integer);
  insert into game.ledger_postings (tx_id, account, amount) values
    (tid, 'player:' || p_user, -pr.price), (tid, 'system:sales', pr.price);
  update game.wallets set balance = balance - pr.price, updated_at = now() where user_id = p_user;
  insert into game.ownership_events (property_id, owner_id, event, tx_id) values (p_property, p_user, 'acquired', tid);
  return res;
end $$;

-- Collects the income of all of a player's properties ("Topla", §15.3).
create function game.collect(p_user uuid, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb := game.current_economy();
  cap_s bigint;
  bal bigint;
  prev record;
  total bigint;
  n integer;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if cfg is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  if p_key is null or length(p_key) not between 1 and 100 or p_key = 'starting_grant' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  select balance into bal from game.wallets where user_id = p_user for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_wallet'); end if;

  select kind, result into prev from game.ledger_tx where user_id = p_user and idempotency_key = p_key;
  if found then
    if prev.kind = 'income' then return prev.result || jsonb_build_object('replayed', true); end if;
    return jsonb_build_object('ok', false, 'error', 'idempotency_conflict');
  end if;
  if not game.bump_rate(p_user, (cfg #>> '{rate_limit,writes_per_minute}')::integer) then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;

  cap_s := round((cfg #>> '{income,cap_hours}')::numeric * 3600);
  -- Same maths as src/economy/price.ts pendingIncome: whole seconds, capped, rounded down.
  -- now() is fixed for the transaction, so the update below sees the same amounts.
  select coalesce(sum(e), 0), count(*) filter (where e > 0) into total, n
    from (select (o.income_per_hour * least(greatest(floor(extract(epoch from (now() - o.last_collected_at))), 0), cap_s)::bigint) / 3600 as e
            from game.ownership o where o.owner_id = p_user) x;
  if total = 0 then
    return jsonb_build_object('ok', true, 'collected', 0, 'properties', 0, 'balance', bal);
  end if;

  res := jsonb_build_object('ok', true, 'collected', total, 'properties', n, 'balance', bal + total, 'tx_id', tid);
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, p_user, 'income', p_key, '{}'::jsonb, res, (cfg ->> 'economy_version')::integer);
  insert into game.ledger_postings (tx_id, account, amount) values
    (tid, 'player:' || p_user, total), (tid, 'system:income', -total);
  update game.wallets set balance = balance + total, updated_at = now() where user_id = p_user;
  update game.ownership o set last_collected_at = now()
   where o.owner_id = p_user
     and (o.income_per_hour * least(greatest(floor(extract(epoch from (now() - o.last_collected_at))), 0), cap_s)::bigint) / 3600 > 0;
  return res;
end $$;

revoke all on function game.check_tx_balanced(), game.append_only(), game.current_economy(), game.bump_rate(uuid, integer),
  game.grant_starting(uuid), game.purchase(uuid, uuid, bigint, text), game.collect(uuid, text) from public, anon, authenticated;
grant execute on function game.grant_starting(uuid), game.purchase(uuid, uuid, bigint, text), game.collect(uuid, text) to icitylive_api;
