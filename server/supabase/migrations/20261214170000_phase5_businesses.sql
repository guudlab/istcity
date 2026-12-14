-- iCityLive Phase 5: businesses, levels and upgrades (architecture §17.1, §17.2, §17.5).
-- Same rules as Phase 4: money and ownership change only inside the security-definer
-- functions below; the API role executes them and reads the tables. The catalog is the
-- `businesses` key of the newest game.economy_versions row (economy/businesses.json).

-- ---------------------------------------------------------- ownership columns
alter table game.ownership add column base_income_per_hour bigint;
update game.ownership set base_income_per_hour = income_per_hour;
alter table game.ownership alter column base_income_per_hour set not null,
  add constraint ownership_base_income_positive check (base_income_per_hour > 0),
  add column cap_hours integer not null default 8 check (cap_hours between 1 and 72);

-- --------------------------------------------------------- ledger extensions
alter table game.ledger_tx drop constraint ledger_tx_kind_check,
  add constraint ledger_tx_kind_check check (kind in ('grant', 'purchase', 'income', 'admin', 'business', 'upgrade', 'event'));
alter table game.ledger_postings drop constraint ledger_postings_account_check,
  add constraint ledger_postings_account_check
  check (account ~ '^(player:[0-9a-f-]{36}|system:(grants|sales|income|admin|business|events))$');

-- ---------------------------------------------------------------- businesses
create table game.businesses (
  property_id     uuid    primary key references game.ownership on delete restrict,
  owner_id        uuid    not null references game.players on delete cascade,
  type            text    not null check (type ~ '^[a-z][a-z0-9_]{1,31}$'),
  name            text    not null check (char_length(name) between 1 and 40),
  level           integer not null default 1 check (level between 1 and 20),
  opened_at       timestamptz not null default now(),
  next_event_at   timestamptz not null default now(),
  open_tx         uuid    not null references game.ledger_tx deferrable initially deferred,
  economy_version integer not null references game.economy_versions
);
create index businesses_owner on game.businesses (owner_id);

create table game.business_upgrades (
  property_id uuid not null references game.businesses on delete cascade,
  upgrade_id  text not null check (upgrade_id ~ '^[a-z][a-z0-9_]{1,31}$'),
  bought_at   timestamptz not null default now(),
  tx_id       uuid not null references game.ledger_tx deferrable initially deferred,
  primary key (property_id, upgrade_id)
);

alter table game.businesses        enable row level security;
alter table game.business_upgrades enable row level security;
revoke all on game.businesses, game.business_upgrades from public, anon, authenticated;
grant select on game.businesses, game.business_upgrades to icitylive_api;
create policy api_read on game.businesses        for select to icitylive_api using (true);
create policy api_read on game.business_upgrades for select to icitylive_api using (true);

-- ----------------------------------------------------------------- formulas
-- These mirror src/economy/business.ts exactly: factors are whole hundredths, integer
-- maths, rounding half up. Tests compare both on the same inputs.

-- Whole hundredths of a factor with at most two decimals (1.55 → 155).
create function game.h100(v jsonb) returns bigint
language sql immutable set search_path = '' as $$ select round((v #>> '{}')::numeric * 100)::bigint $$;

-- Integer n / d rounded half up (n, d ≥ 0).
create function game.div_round(n numeric, d numeric) returns bigint
language sql immutable set search_path = '' as $$ select floor((2 * n + d) / (2 * d))::bigint $$;

-- price_paid × share, rounded to 3 significant digits, at least 1 (shareCost).
create function game.share_cost(p_price bigint, p_share jsonb) returns bigint
language plpgsql immutable set search_path = '' as $$
declare
  n numeric := p_price::numeric * game.h100(p_share);   -- value × 100
  whole bigint := floor(n / 100);
  step bigint;
begin
  if whole < 1 then return 1; end if;
  step := power(10, greatest(0, length(whole::text) - 3))::bigint;
  return greatest(1, game.div_round(n, step * 100) * step);
end $$;

-- Newest catalog, or null before the first Phase 5 import.
create function game.business_catalog() returns jsonb
language sql stable set search_path = '' as $$ select game.current_economy() -> 'businesses' $$;

-- Catalog entry of a business type, or null.
create function game.business_type(p_cat jsonb, p_type text) returns jsonb
language sql immutable set search_path = '' as $$
  select t from jsonb_array_elements(p_cat -> 'types') t where t ->> 'id' = p_type
$$;

-- Σ value of a property's bought upgrades with `effect`, in hundredths (cap_hours: whole hours).
create function game.upgrade_sum(p_cat jsonb, p_property uuid, p_type text, p_effect text) returns bigint
language sql stable set search_path = '' as $$
  select coalesce(sum(case when p_effect = 'cap_hours' then (u ->> 'value')::bigint else game.h100(u -> 'value') end), 0)::bigint
  from jsonb_array_elements(game.business_type(p_cat, p_type) -> 'upgrades') u
  join game.business_upgrades b on b.property_id = p_property and b.upgrade_id = u ->> 'id'
  where u ->> 'effect' = p_effect
$$;

-- Recomputes a property's stored income_per_hour and cap_hours from its business (§17.1).
create function game.recompute_income(p_cat jsonb, p_property uuid) returns void
language plpgsql set search_path = '' as $$
declare
  o record;
  b record;
  t jsonb;
  lvl integer;
begin
  select base_income_per_hour into o from game.ownership where property_id = p_property;
  select type, level into b from game.businesses where property_id = p_property;
  t := case when b.type is null then null else game.business_type(p_cat, b.type) end;
  if t is null then
    update game.ownership set income_per_hour = base_income_per_hour, cap_hours = (p_cat ->> 'base_cap_hours')::integer
     where property_id = p_property;
    return;
  end if;
  lvl := least(greatest(b.level, 1), (p_cat #>> '{levels,max}')::integer);
  update game.ownership set
    income_per_hour = greatest(1, game.div_round(
      o.base_income_per_hour::numeric * game.h100(t -> 'income_factor') * game.h100(p_cat -> 'levels' -> 'income_mult' -> (lvl - 1))
        * (100 + game.upgrade_sum(p_cat, p_property, b.type, 'income_pct')), 1000000)),
    cap_hours = (p_cat ->> 'base_cap_hours')::integer + (lvl - 1) * (p_cat #>> '{levels,cap_hours_per_level}')::integer
      + game.upgrade_sum(p_cat, p_property, b.type, 'cap_hours')::integer
   where property_id = p_property;
end $$;

-- Pending income of one ownership row at now() (same maths as pendingIncome / game.collect).
create function game.pending_of(p_rate bigint, p_last timestamptz, p_cap_hours integer) returns bigint
language sql stable set search_path = '' as $$
  select (p_rate * least(greatest(floor(extract(epoch from (now() - p_last))), 0), p_cap_hours * 3600)::bigint) / 3600
$$;

-- Shared start of every business write: config, key, wallet lock, replay, rate limit.
-- Returns {ok:true, balance} to go on, or the final answer (error or replayed result).
create function game.begin_write(p_user uuid, p_key text, p_kind text, p_request jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  cfg jsonb := game.current_economy();
  bal bigint;
  prev record;
begin
  if cfg is null or cfg -> 'businesses' is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  if p_key is null or length(p_key) not between 1 and 100 or p_key = 'starting_grant' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  select balance into bal from game.wallets where user_id = p_user for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_wallet'); end if;
  select kind, request, result into prev from game.ledger_tx where user_id = p_user and idempotency_key = p_key;
  if found then
    if prev.kind = p_kind and prev.request = p_request then return prev.result || jsonb_build_object('replayed', true); end if;
    return jsonb_build_object('ok', false, 'error', 'idempotency_conflict');
  end if;
  if not game.bump_rate(p_user, (cfg #>> '{rate_limit,writes_per_minute}')::integer) then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;
  return jsonb_build_object('ok', true, 'go', true, 'balance', bal);
end $$;

-- Books a business write (§17.2): one ledger transaction with the charge (sink system:business)
-- and the property's settled income at its old rate, the wallet update, and the store reset.
-- The caller has already applied the business change and built the answer, so the ledger row
-- is written once, complete (it is append-only).
create function game.book_business_write(p_user uuid, p_property uuid, p_tx uuid, p_kind text, p_key text,
  p_request jsonb, p_result jsonb, p_cost bigint, p_settled bigint, p_version integer) returns void
language plpgsql set search_path = '' as $$
begin
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (p_tx, p_user, p_kind, p_key, p_request, p_result, p_version);
  insert into game.ledger_postings (tx_id, account, amount) values
    (p_tx, 'player:' || p_user, -p_cost), (p_tx, 'system:business', p_cost);
  if p_settled > 0 then
    insert into game.ledger_postings (tx_id, account, amount) values
      (p_tx, 'player:' || p_user, p_settled), (p_tx, 'system:income', -p_settled);
  end if;
  update game.wallets set balance = balance - p_cost + p_settled, updated_at = now() where user_id = p_user;
  update game.ownership set last_collected_at = now() where property_id = p_property;
end $$;

-- Answer shared by open/upgrade: the property's new numbers and the wallet.
create function game.business_answer(p_property uuid, p_cost bigint, p_settled bigint, p_tx uuid, p_balance bigint) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('ok', true, 'property_id', p_property, 'cost', p_cost, 'settled', p_settled, 'tx_id', p_tx,
    'business', jsonb_build_object('type', b.type, 'name', b.name, 'level', b.level,
      'upgrades', coalesce((select jsonb_agg(u.upgrade_id order by u.upgrade_id) from game.business_upgrades u where u.property_id = p_property), '[]'::jsonb)),
    'income_per_hour', o.income_per_hour, 'cap_hours', o.cap_hours, 'balance', p_balance)
  from game.ownership o join game.businesses b using (property_id) where o.property_id = p_property
$$;

-- Opens a business in an owned building (§17.1). p_name is already cleaned by the API
-- (cleanBusinessName); the database only bounds its length.
create function game.open_business(p_user uuid, p_property uuid, p_type text, p_name text, p_expected bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  req jsonb := jsonb_build_object('property_id', p_property, 'type', p_type, 'name', p_name, 'expected_cost', p_expected);
  st jsonb := game.begin_write(p_user, p_key, 'business', req);
  cfg jsonb;
  cat jsonb;
  t jsonb;
  o record;
  bld record;
  cost bigint;
  settled bigint;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if not coalesce((st ->> 'go')::boolean, false) then return st; end if;
  cfg := game.current_economy(); cat := cfg -> 'businesses';
  select * into o from game.ownership where property_id = p_property;
  if not found or o.owner_id <> p_user then return jsonb_build_object('ok', false, 'error', 'not_owner'); end if;
  if exists (select 1 from game.businesses where property_id = p_property) then
    return jsonb_build_object('ok', false, 'error', 'business_exists');
  end if;
  if p_name is null or char_length(p_name) not between (cat #>> '{name,min}')::integer and (cat #>> '{name,max}')::integer
     or p_name ~ '[<>"\\[:cntrl:]]' then
    return jsonb_build_object('ok', false, 'error', 'bad_name');
  end if;
  t := game.business_type(cat, p_type);
  select b.category, b.area_m2 into bld
    from game.properties p
    join map.snapshots s on s.region = p.region and s.is_current
    join game.property_buildings pb on pb.property_id = p.property_id and pb.snapshot_id = s.snapshot_id
    join map.buildings b on b.snapshot_id = pb.snapshot_id and b.building_id = pb.building_id
   where p.property_id = p_property;
  if t is null or bld.category is null or not (t -> 'categories') ? bld.category or bld.area_m2 < (t ->> 'min_area_m2')::numeric then
    return jsonb_build_object('ok', false, 'error', 'type_not_allowed');
  end if;
  cost := game.share_cost(o.price_paid, cat -> 'open_cost');
  if cost <> p_expected then return jsonb_build_object('ok', false, 'error', 'price_changed', 'price', cost); end if;
  if (st ->> 'balance')::bigint < cost then
    return jsonb_build_object('ok', false, 'error', 'insufficient_funds', 'price', cost, 'balance', (st ->> 'balance')::bigint);
  end if;

  settled := game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours);   -- old rate (§17.2)
  insert into game.businesses (property_id, owner_id, type, name, open_tx, economy_version, next_event_at)
  values (p_property, p_user, p_type, p_name, tid, (cfg ->> 'economy_version')::integer, now());
  perform game.recompute_income(cat, p_property);
  res := game.business_answer(p_property, cost, settled, tid, (st ->> 'balance')::bigint - cost + settled);
  perform game.book_business_write(p_user, p_property, tid, 'business', p_key, req, res, cost, settled, (cfg ->> 'economy_version')::integer);
  return res;
end $$;

-- Buys an upgrade, or the next level when p_upgrade = 'level' (§17.1).
create function game.buy_upgrade(p_user uuid, p_property uuid, p_upgrade text, p_expected bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  req jsonb := jsonb_build_object('property_id', p_property, 'upgrade', p_upgrade, 'expected_cost', p_expected);
  st jsonb := game.begin_write(p_user, p_key, 'upgrade', req);
  cfg jsonb;
  cat jsonb;
  o record;
  b record;
  u jsonb;
  cost bigint;
  settled bigint;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if not coalesce((st ->> 'go')::boolean, false) then return st; end if;
  cfg := game.current_economy(); cat := cfg -> 'businesses';
  select * into o from game.ownership where property_id = p_property;
  if not found or o.owner_id <> p_user then return jsonb_build_object('ok', false, 'error', 'not_owner'); end if;
  select * into b from game.businesses where property_id = p_property for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_business'); end if;
  if p_upgrade = 'level' then
    if b.level >= (cat #>> '{levels,max}')::integer then return jsonb_build_object('ok', false, 'error', 'max_level'); end if;
    cost := game.share_cost(o.price_paid, cat -> 'levels' -> 'cost' -> (b.level - 1));
  else
    select x into u from jsonb_array_elements(game.business_type(cat, b.type) -> 'upgrades') x where x ->> 'id' = p_upgrade;
    if u is null then return jsonb_build_object('ok', false, 'error', 'unknown_upgrade'); end if;
    if exists (select 1 from game.business_upgrades where property_id = p_property and upgrade_id = p_upgrade) then
      return jsonb_build_object('ok', false, 'error', 'already_bought');
    end if;
    cost := game.share_cost(o.price_paid, u -> 'cost');
  end if;
  if cost <> p_expected then return jsonb_build_object('ok', false, 'error', 'price_changed', 'price', cost); end if;
  if (st ->> 'balance')::bigint < cost then
    return jsonb_build_object('ok', false, 'error', 'insufficient_funds', 'price', cost, 'balance', (st ->> 'balance')::bigint);
  end if;

  settled := game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours);   -- old rate (§17.2)
  if p_upgrade = 'level' then
    update game.businesses set level = level + 1 where property_id = p_property;
  else
    insert into game.business_upgrades (property_id, upgrade_id, tx_id) values (p_property, p_upgrade, tid);
  end if;
  perform game.recompute_income(cat, p_property);
  res := game.business_answer(p_property, cost, settled, tid, (st ->> 'balance')::bigint - cost + settled);
  perform game.book_business_write(p_user, p_property, tid, 'upgrade', p_key, req, res, cost, settled, (cfg ->> 'economy_version')::integer);
  return res;
end $$;

-- "Topla" (§15.3), now with each property's own cap (§17.1) and optionally one property (§17.4).
drop function game.collect(uuid, text);
create function game.collect(p_user uuid, p_key text, p_property uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb := game.current_economy();
  bal bigint;
  prev record;
  total bigint;
  n integer;
  tid uuid := gen_random_uuid();
  req jsonb := case when p_property is null then '{}'::jsonb else jsonb_build_object('property_id', p_property) end;
  res jsonb;
begin
  if cfg is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  if p_key is null or length(p_key) not between 1 and 100 or p_key = 'starting_grant' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  select balance into bal from game.wallets where user_id = p_user for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_wallet'); end if;

  select kind, request, result into prev from game.ledger_tx where user_id = p_user and idempotency_key = p_key;
  if found then
    if prev.kind = 'income' and prev.request = req then return prev.result || jsonb_build_object('replayed', true); end if;
    return jsonb_build_object('ok', false, 'error', 'idempotency_conflict');
  end if;
  if not game.bump_rate(p_user, (cfg #>> '{rate_limit,writes_per_minute}')::integer) then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;
  if p_property is not null and not exists (select 1 from game.ownership where property_id = p_property and owner_id = p_user) then
    return jsonb_build_object('ok', false, 'error', 'not_owner');
  end if;

  -- now() is fixed for the transaction, so the update below sees the same amounts.
  select coalesce(sum(e), 0), count(*) filter (where e > 0) into total, n
    from (select game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours) as e
            from game.ownership o where o.owner_id = p_user and (p_property is null or o.property_id = p_property)) x;
  if total = 0 then
    return jsonb_build_object('ok', true, 'collected', 0, 'properties', 0, 'balance', bal);
  end if;

  res := jsonb_build_object('ok', true, 'collected', total, 'properties', n, 'balance', bal + total, 'tx_id', tid);
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, p_user, 'income', p_key, req, res, (cfg ->> 'economy_version')::integer);
  insert into game.ledger_postings (tx_id, account, amount) values
    (tid, 'player:' || p_user, total), (tid, 'system:income', -total);
  update game.wallets set balance = balance + total, updated_at = now() where user_id = p_user;
  update game.ownership o set last_collected_at = now()
   where o.owner_id = p_user and (p_property is null or o.property_id = p_property)
     and game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours) > 0;
  return res;
end $$;

-- A purchase now also stores the base rent and the base cap.
create or replace function game.ownership_defaults() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.base_income_per_hour is null then new.base_income_per_hour := new.income_per_hour; end if;
  return new;
end $$;
create trigger ownership_defaults before insert on game.ownership
  for each row execute function game.ownership_defaults();

revoke all on function game.h100(jsonb), game.div_round(numeric, numeric), game.share_cost(bigint, jsonb),
  game.business_catalog(), game.business_type(jsonb, text), game.upgrade_sum(jsonb, uuid, text, text),
  game.recompute_income(jsonb, uuid), game.pending_of(bigint, timestamptz, integer),
  game.begin_write(uuid, text, text, jsonb),
  game.book_business_write(uuid, uuid, uuid, text, text, jsonb, jsonb, bigint, bigint, integer),
  game.business_answer(uuid, bigint, bigint, uuid, bigint), game.ownership_defaults(),
  game.open_business(uuid, uuid, text, text, bigint, text), game.buy_upgrade(uuid, uuid, text, bigint, text),
  game.collect(uuid, text, uuid) from public, anon, authenticated;
grant execute on function game.open_business(uuid, uuid, text, text, bigint, text), game.buy_upgrade(uuid, uuid, text, bigint, text),
  game.collect(uuid, text, uuid) to icitylive_api;
-- share_cost and pending_of are pure; the API uses them to quote costs that match the write functions exactly.
grant execute on function game.share_cost(bigint, jsonb), game.h100(jsonb), game.div_round(numeric, numeric),
  game.pending_of(bigint, timestamptz, integer) to icitylive_api;
