-- iCityLive Phase 8, part 1: shares and the split payout (architecture §21.1, §21.4, §21.6, §21.7).
-- A building has `units` shares (10); the owner in game.ownership is the manager and holds every
-- unit no partner holds. Income collected from a building is split: the manager's cut first, then
-- each partner floor(pool × units / 10), the manager the rest. With no partners every function
-- below pays exactly what Phase 5 paid.
-- Share listings, invitations and buyouts are part 2 (ROADMAP 8.3); until then no function
-- creates shares.

-- ------------------------------------------------------------------ config
-- A number from the `partnership` block of the newest economy config, or the default
-- (economy v4 databases have no block; nothing can create shares there).
create function game.partnership(p_key text, p_default numeric) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce((game.current_economy() #>> array['partnership', p_key])::numeric, p_default)
$$;

-- ------------------------------------------------------------------ tables
create table game.shares (
  property_id uuid not null references game.ownership on delete restrict,
  user_id     uuid not null references game.players on delete cascade,
  units       smallint not null check (units between 1 and 99),
  paid        bigint not null default 0 check (paid >= 0),
  acquired_at timestamptz not null default now(),
  primary key (property_id, user_id)
);
create index shares_user on game.shares (user_id);

create table game.share_events (
  id          bigint generated always as identity primary key,
  property_id uuid not null,
  user_id     uuid not null,
  event       text not null check (event in ('bought', 'sold', 'bought_back', 'settled_retired')),
  units       smallint not null check (units > 0),
  tx_id       uuid references game.ledger_tx deferrable initially deferred,
  at          timestamptz not null default now()
);
create index share_events_property on game.share_events (property_id, id);
create trigger share_events_append_only before update or delete on game.share_events
  for each row execute function game.append_only();

alter table game.shares       enable row level security;
alter table game.share_events enable row level security;
revoke all on game.shares, game.share_events from public, anon, authenticated;
grant select on game.shares, game.share_events to icitylive_api;
create policy api_read on game.shares       for select to icitylive_api using (true);
create policy api_read on game.share_events for select to icitylive_api using (true);

alter table game.ledger_tx drop constraint ledger_tx_kind_check,
  add constraint ledger_tx_kind_check check (kind in ('grant', 'purchase', 'income', 'admin', 'business', 'upgrade', 'event',
    'offer', 'refund', 'trade', 'like_tip', 'streak_reward', 'task_reward', 'achievement_reward', 'share_trade', 'buyout'));

-- Cap table of one building (§21.6): partner units ≤ max_sold_units, ≤ max_partners partners,
-- the manager is never also a partner. Deferred, so a function may move units in any order.
create function game.check_cap_table() returns trigger
language plpgsql set search_path = '' as $$
declare
  pid uuid := coalesce(new.property_id, old.property_id);
  sold integer;
  n integer;
begin
  select coalesce(sum(units), 0), count(*) into sold, n from game.shares where property_id = pid;
  if sold > game.partnership('max_sold_units', 5) or n > game.partnership('max_partners', 4) then
    raise exception 'cap table of % broken: % units sold to % partners', pid, sold, n using errcode = 'check_violation';
  end if;
  if exists (select 1 from game.shares s join game.ownership o using (property_id) where s.property_id = pid and s.user_id = o.owner_id) then
    raise exception 'manager of % is also a partner', pid using errcode = 'check_violation';
  end if;
  return null;
end $$;
create constraint trigger shares_cap_table after insert or update on game.shares
  deferrable initially deferred for each row execute function game.check_cap_table();
create constraint trigger ownership_cap_table after update of owner_id on game.ownership
  deferrable initially deferred for each row execute function game.check_cap_table();

-- ---------------------------------------------------------------- formulas
-- Split of p_amount Akçe of one building (§21.1), one row per holder; mirrors splitIncome in
-- src/economy/partnership.ts. With no partners: one row, the manager, p_amount.
create function game.split(p_property uuid, p_amount bigint) returns table (user_id uuid, amount bigint)
language sql stable security definer set search_path = '' as $$
  with c as (
    select game.partnership('units', 10)::bigint as u,
           round(game.partnership('manager_cut', 0.10) * 100)::bigint as cut
  ), parts as (
    select s.user_id, ((p_amount - (p_amount * c.cut) / 100) * s.units) / c.u as amount
      from game.shares s, c where s.property_id = p_property
  )
  select user_id, amount from parts
  union all
  select o.owner_id, p_amount - coalesce((select sum(amount) from parts), 0)::bigint
    from game.ownership o where o.property_id = p_property
$$;

-- Book value of a building (§21.1): what its current owner paid plus the Akçe they spent on its
-- business (open, levels, upgrades) since they acquired it.
create function game.book_value(p_property uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select o.price_paid + coalesce((
    select sum(-lp.amount) from game.ledger_tx t join game.ledger_postings lp using (tx_id)
     where t.user_id = o.owner_id and t.kind in ('business', 'upgrade') and t.created_at >= o.acquired_at
       and t.request ->> 'property_id' = o.property_id::text
       and lp.account = 'player:' || o.owner_id and lp.amount < 0), 0)::bigint
  from game.ownership o where o.property_id = p_property
$$;

-- What one player holds and earns (§21.4): every building they manage or have shares in, with
-- their own units, their part of the pending income and of the hourly rate.
create function game.my_income(p_user uuid) returns table (
  property_id uuid, is_manager boolean, units integer, pending bigint, income_per_hour bigint, full_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select o.property_id, o.owner_id = p_user,
    case when o.owner_id = p_user
      then game.partnership('units', 10)::integer - coalesce((select sum(x.units) from game.shares x where x.property_id = o.property_id), 0)::integer
      else s.units::integer end,
    (select sp.amount from game.split(o.property_id, game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours)) sp where sp.user_id = p_user),
    (select sp.amount from game.split(o.property_id, o.income_per_hour) sp where sp.user_id = p_user),
    o.last_collected_at + make_interval(hours => o.cap_hours)
  from game.ownership o left join game.shares s on s.property_id = o.property_id and s.user_id = p_user
  where o.owner_id = p_user or s.user_id is not null
$$;

-- ------------------------------------------------------------------ locking
-- Locks (§21.6) the ownership rows of p_properties in property_id order, then the wallets of
-- p_user and every holder of those buildings in user_id order. Every write that can pay into
-- another player's wallet calls this before anything else, so two of them never wait on each
-- other in opposite orders.
create function game.lock_holders(p_user uuid, p_properties uuid[]) returns void
language plpgsql set search_path = '' as $$
begin
  perform 1 from game.ownership where property_id = any(p_properties) order by property_id for update;
  perform 1 from game.wallets
   where user_id = p_user
      or user_id in (select owner_id from game.ownership where property_id = any(p_properties))
      or user_id in (select s.user_id from game.shares s where s.property_id = any(p_properties))
   order by user_id for update;
end $$;

-- Pays the split of p_earned of one building inside ledger transaction p_tx (already inserted):
-- one posting per holder with a share > 0, the matching system:income posting, the wallets.
-- Returns what p_user got.
create function game.pay_split(p_tx uuid, p_property uuid, p_earned bigint, p_user uuid) returns bigint
language plpgsql set search_path = '' as $$
declare
  r record;
  mine bigint := 0;
begin
  if p_earned <= 0 then return 0; end if;
  for r in select user_id, amount from game.split(p_property, p_earned) where amount > 0 order by user_id loop
    insert into game.ledger_postings (tx_id, account, amount) values (p_tx, 'player:' || r.user_id, r.amount);
    update game.wallets set balance = balance + r.amount, updated_at = now() where user_id = r.user_id;
    if r.user_id = p_user then mine := r.amount; end if;
  end loop;
  insert into game.ledger_postings (tx_id, account, amount) values (p_tx, 'system:income', -p_earned);
  return mine;
end $$;

-- ------------------------------------------------- business writes (§17.2 + §21.4)
-- Same as Phase 5, but the settled income is split; p_settled is the whole building's.
drop function game.book_business_write(uuid, uuid, uuid, text, text, jsonb, jsonb, bigint, bigint, integer);
create function game.book_business_write(p_user uuid, p_property uuid, p_tx uuid, p_kind text, p_key text,
  p_request jsonb, p_result jsonb, p_cost bigint, p_settled bigint, p_version integer) returns void
language plpgsql set search_path = '' as $$
begin
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (p_tx, p_user, p_kind, p_key, p_request, p_result, p_version);
  insert into game.ledger_postings (tx_id, account, amount) values
    (p_tx, 'player:' || p_user, -p_cost), (p_tx, 'system:business', p_cost);
  update game.wallets set balance = balance - p_cost, updated_at = now() where user_id = p_user;
  perform game.pay_split(p_tx, p_property, p_settled, p_user);
  update game.ownership set last_collected_at = now() where property_id = p_property;
end $$;

-- The manager's part of a settle, for the answer (the whole amount without partners).
create function game.split_of(p_property uuid, p_amount bigint, p_user uuid) returns bigint
language sql stable set search_path = '' as $$
  select coalesce((select amount from game.split(p_property, p_amount) where user_id = p_user), 0)::bigint
$$;

drop function game.open_business(uuid, uuid, text, text, bigint, text);
create function game.open_business(p_user uuid, p_property uuid, p_type text, p_name text, p_expected bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  req jsonb := jsonb_build_object('property_id', p_property, 'type', p_type, 'name', p_name, 'expected_cost', p_expected);
  st jsonb;
  cfg jsonb;
  cat jsonb;
  t jsonb;
  o record;
  bld record;
  cost bigint;
  settled bigint;
  mine bigint;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  perform game.lock_holders(p_user, array[p_property]);
  st := game.begin_write(p_user, p_key, 'business', req);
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
  mine := game.split_of(p_property, settled, p_user);                                  -- manager's part (§21.4)
  insert into game.businesses (property_id, owner_id, type, name, open_tx, economy_version, next_event_at)
  values (p_property, p_user, p_type, p_name, tid, (cfg ->> 'economy_version')::integer, now());
  perform game.recompute_income(cat, p_property);
  res := game.business_answer(p_property, cost, mine, tid, (st ->> 'balance')::bigint - cost + mine);
  perform game.book_business_write(p_user, p_property, tid, 'business', p_key, req, res, cost, settled, (cfg ->> 'economy_version')::integer);
  return res;
end $$;

drop function game.buy_upgrade(uuid, uuid, text, bigint, text);
create function game.buy_upgrade(p_user uuid, p_property uuid, p_upgrade text, p_expected bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  req jsonb := jsonb_build_object('property_id', p_property, 'upgrade', p_upgrade, 'expected_cost', p_expected);
  st jsonb;
  cfg jsonb;
  cat jsonb;
  o record;
  b record;
  u jsonb;
  cost bigint;
  settled bigint;
  mine bigint;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  perform game.lock_holders(p_user, array[p_property]);
  st := game.begin_write(p_user, p_key, 'upgrade', req);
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
  mine := game.split_of(p_property, settled, p_user);
  if p_upgrade = 'level' then
    update game.businesses set level = level + 1 where property_id = p_property;
  else
    insert into game.business_upgrades (property_id, upgrade_id, tx_id) values (p_property, p_upgrade, tid);
  end if;
  perform game.recompute_income(cat, p_property);
  res := game.business_answer(p_property, cost, mine, tid, (st ->> 'balance')::bigint - cost + mine);
  perform game.book_business_write(p_user, p_property, tid, 'upgrade', p_key, req, res, cost, settled, (cfg ->> 'economy_version')::integer);
  return res;
end $$;

-- --------------------------------------------------------- "Topla" (§15.3 + §21.4)
-- Collects every building the player manages or has shares in (or one of them) and pays each
-- holder their split. `collected` is the caller's own part; `paid_out` the whole amount.
drop function game.collect(uuid, text, uuid);
create function game.collect(p_user uuid, p_key text, p_property uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb := game.current_economy();
  props uuid[];
  bal bigint;
  prev record;
  total bigint := 0;
  mine bigint := 0;
  n integer;
  e record;
  tid uuid := gen_random_uuid();
  req jsonb := case when p_property is null then '{}'::jsonb else jsonb_build_object('property_id', p_property) end;
  res jsonb;
begin
  if cfg is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  if p_key is null or length(p_key) not between 1 and 100 or p_key = 'starting_grant' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  props := array(
    select o.property_id from game.ownership o where o.owner_id = p_user and (p_property is null or o.property_id = p_property)
    union
    select s.property_id from game.shares s where s.user_id = p_user and (p_property is null or s.property_id = p_property));
  perform game.lock_holders(p_user, props);
  select balance into bal from game.wallets where user_id = p_user;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_wallet'); end if;

  select kind, request, result into prev from game.ledger_tx where user_id = p_user and idempotency_key = p_key;
  if found then
    if prev.kind = 'income' and prev.request = req then return prev.result || jsonb_build_object('replayed', true); end if;
    return jsonb_build_object('ok', false, 'error', 'idempotency_conflict');
  end if;
  if not game.bump_rate(p_user, (cfg #>> '{rate_limit,writes_per_minute}')::integer) then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;
  -- After the lock: a share sold meanwhile is no longer the caller's to collect.
  props := array(
    select o.property_id from game.ownership o where o.property_id = any(props)
       and (o.owner_id = p_user or exists (select 1 from game.shares s where s.property_id = o.property_id and s.user_id = p_user)));
  if p_property is not null and cardinality(props) = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_owner');
  end if;

  -- now() is fixed for the transaction, so the amounts below do not move.
  select coalesce(sum(x.e), 0), count(*) filter (where x.e > 0),
         coalesce(sum((select sp.amount from game.split(x.property_id, x.e) sp where sp.user_id = p_user)), 0)
    into total, n, mine
    from (select o.property_id, game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours) as e
            from game.ownership o where o.property_id = any(props)) x;
  if total = 0 then
    return jsonb_build_object('ok', true, 'collected', 0, 'paid_out', 0, 'properties', 0, 'balance', bal);
  end if;

  res := jsonb_build_object('ok', true, 'collected', mine, 'paid_out', total, 'properties', n, 'balance', bal + mine, 'tx_id', tid);
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, p_user, 'income', p_key, req, res, (cfg ->> 'economy_version')::integer);
  for e in select o.property_id, game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours) as amt
             from game.ownership o where o.property_id = any(props) order by o.property_id loop
    if e.amt > 0 then
      perform game.pay_split(tid, e.property_id, e.amt, p_user);
      update game.ownership set last_collected_at = now() where property_id = e.property_id;
    end if;
  end loop;
  return res;
end $$;

-- --------------------------------------------------------------- net worth (§21.5)
-- wallet + book value × own units / units over managed and partnered buildings.
create or replace view game.net_worth with (security_invoker = true) as
  select p.user_id, p.display_name, p.xp, game.level_of(p.xp) as level,
    coalesce(w.balance, 0)
      + coalesce((select sum(game.book_value(m.property_id) * m.units / game.partnership('units', 10)::bigint)
                    from game.my_income(p.user_id) m), 0)
      as worth,
    (select count(*) from game.ownership o where o.owner_id = p.user_id)::integer as buildings
  from game.players p left join game.wallets w using (user_id);

revoke all on function game.partnership(text, numeric), game.check_cap_table(), game.split(uuid, bigint),
  game.book_value(uuid), game.my_income(uuid), game.lock_holders(uuid, uuid[]), game.pay_split(uuid, uuid, bigint, uuid),
  game.book_business_write(uuid, uuid, uuid, text, text, jsonb, jsonb, bigint, bigint, integer), game.split_of(uuid, bigint, uuid),
  game.open_business(uuid, uuid, text, text, bigint, text), game.buy_upgrade(uuid, uuid, text, bigint, text),
  game.collect(uuid, text, uuid) from public, anon, authenticated;
grant execute on function game.open_business(uuid, uuid, text, text, bigint, text), game.buy_upgrade(uuid, uuid, text, bigint, text),
  game.collect(uuid, text, uuid) to icitylive_api;
-- Read-only helpers the API (and the security-invoker net_worth view) use.
grant execute on function game.partnership(text, numeric), game.split(uuid, bigint), game.book_value(uuid),
  game.my_income(uuid) to icitylive_api;
