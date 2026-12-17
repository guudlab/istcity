-- iCityLive Phase 8, part 2: share listings, invitations and buyout (architecture §21.2, §21.3,
-- §21.5). Same rules as before: money and shares move only inside these security-definer
-- functions; every function that touches a shared building takes game.lock_holders first.

-- ------------------------------------------------------------------ table
create table game.share_listings (
  listing_id  uuid primary key default gen_random_uuid(),
  property_id uuid not null references game.ownership on delete cascade,
  seller_id   uuid not null references game.players on delete cascade,
  units       smallint not null check (units between 1 and 99),
  unit_price  bigint not null check (unit_price > 0),
  invitee_id  uuid references game.players on delete cascade,
  status      text not null default 'active'
              check (status in ('active', 'sold', 'cancelled', 'expired', 'declined', 'superseded')),
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null,
  closed_at   timestamptz,
  buyer_id    uuid,
  sold_tx     uuid references game.ledger_tx deferrable initially deferred,
  check (invitee_id is distinct from seller_id)
);
create index share_listings_property on game.share_listings (property_id) where status = 'active';
create index share_listings_public on game.share_listings (created_at desc) where status = 'active' and invitee_id is null;
create index share_listings_invitee on game.share_listings (invitee_id) where status = 'active';

alter table game.share_listings enable row level security;
revoke all on game.share_listings from public, anon, authenticated;
grant select on game.share_listings to icitylive_api;
create policy api_read on game.share_listings for select to icitylive_api using (true);

-- ---------------------------------------------------------------- helpers
-- Units p_user holds in p_property: the manager everything partners do not hold, a partner their
-- row, anyone else 0.
create function game.units_of(p_property uuid, p_user uuid) returns integer
language sql stable security definer set search_path = '' as $$
  select case when o.owner_id = p_user
    then game.partnership('units', 10)::integer - coalesce((select sum(units) from game.shares where property_id = p_property), 0)::integer
    else coalesce((select units from game.shares where property_id = p_property and user_id = p_user), 0)::integer end
  from game.ownership o where o.property_id = p_property
$$;

-- Value of one share (§21.1): book value / units, rounded down; price bounds around it.
create function game.unit_value(p_property uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select game.book_value(p_property) / game.partnership('units', 10)::bigint
$$;
create function game.unit_price_bounds(p_property uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  with v as (select game.unit_value(p_property) as u)
  select jsonb_build_object(
    'unit_value', u,
    'min', greatest(1, ceil(u * round(game.partnership('min_unit_price', 0.5) * 100) / 100.0))::bigint,
    'max', greatest(greatest(1, ceil(u * round(game.partnership('min_unit_price', 0.5) * 100) / 100.0)),
                    floor(u * round(game.partnership('max_unit_price', 3) * 100) / 100.0))::bigint)
  from v
$$;

-- Fee on a share trade (§21.1), half up, same as shareFee.
create function game.share_fee(p_amount bigint) returns bigint
language sql stable set search_path = '' as $$
  select game.div_round(p_amount::numeric * round(game.partnership('trade_fee', 0.05) * 100), 100)
$$;

-- Closes active listings of a building that are past their time (lazy expiry).
create function game.expire_share_listings(p_property uuid) returns void
language sql security definer set search_path = '' as $$
  update game.share_listings set status = 'expired', closed_at = now()
   where property_id = p_property and status = 'active' and expires_at <= now()
$$;

-- Pays out a building's pending income with the current split and resets its store (§21.4).
-- Used before any change of the cap table. Books into p_tx (already inserted).
create function game.settle_shared(p_tx uuid, p_property uuid, p_user uuid) returns bigint
language plpgsql set search_path = '' as $$
declare
  o record;
  e bigint;
  mine bigint;
begin
  select * into o from game.ownership where property_id = p_property;
  e := game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours);
  mine := game.pay_split(p_tx, p_property, e, p_user);
  update game.ownership set last_collected_at = now() where property_id = p_property;
  return mine;
end $$;

-- Pays a share seller p_amount − fee from the buyer's player account, the fee to system:fees.
create function game.pay_share_seller(p_tx uuid, p_buyer uuid, p_seller uuid, p_amount bigint) returns bigint
language plpgsql set search_path = '' as $$
declare fee bigint := game.share_fee(p_amount);
begin
  insert into game.ledger_postings (tx_id, account, amount) values
    (p_tx, 'player:' || p_buyer, -p_amount), (p_tx, 'player:' || p_seller, p_amount - fee);
  if fee > 0 then insert into game.ledger_postings (tx_id, account, amount) values (p_tx, 'system:fees', fee); end if;
  update game.wallets set balance = balance - p_amount, updated_at = now() where user_id = p_buyer;
  update game.wallets set balance = balance + p_amount - fee, updated_at = now() where user_id = p_seller;
  return fee;
end $$;

-- Moves p_units of p_property from p_from to p_to (either may be the manager, whose units are
-- implicit). Writes the share events.
create function game.move_units(p_property uuid, p_from uuid, p_to uuid, p_units integer, p_paid bigint, p_tx uuid,
  p_from_event text, p_to_event text) returns void
language plpgsql set search_path = '' as $$
declare mgr uuid := (select owner_id from game.ownership where property_id = p_property);
begin
  if p_from <> mgr then
    delete from game.shares where property_id = p_property and user_id = p_from and units <= p_units;
    update game.shares set units = units - p_units where property_id = p_property and user_id = p_from;
    -- A partner's listings can never offer more than they still hold.
    update game.share_listings set status = 'cancelled', closed_at = now()
     where property_id = p_property and seller_id = p_from and status = 'active'
       and units > coalesce((select units from game.shares where property_id = p_property and user_id = p_from), 0);
  end if;
  if p_to <> mgr then
    insert into game.shares (property_id, user_id, units, paid) values (p_property, p_to, p_units, p_paid)
    on conflict (property_id, user_id) do update set units = game.shares.units + p_units, paid = game.shares.paid + p_paid;
  end if;
  insert into game.share_events (property_id, user_id, event, units, tx_id) values
    (p_property, p_from, p_from_event, p_units, p_tx), (p_property, p_to, p_to_event, p_units, p_tx);
end $$;

-- ------------------------------------------------------- listings (§21.3)
-- A manager or partner offers p_units at p_unit_price each, publicly or to p_invitee.
create function game.create_share_listing(p_user uuid, p_property uuid, p_units integer, p_unit_price bigint, p_invitee uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb := game.current_economy();
  gate text;
  o record;
  mine integer;
  listed integer;
  sellable integer;
  b jsonb;
  lid uuid;
  exp timestamptz;
begin
  if cfg is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  gate := game.trade_gate(p_user);
  if gate is not null then return jsonb_build_object('ok', false, 'error', gate); end if;
  select * into o from game.ownership where property_id = p_property for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if not game.bump_rate(p_user, (cfg #>> '{rate_limit,writes_per_minute}')::integer) then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;
  perform game.expire_share_listings(p_property);
  mine := game.units_of(p_property, p_user);
  if mine = 0 then return jsonb_build_object('ok', false, 'error', 'not_partner'); end if;
  if p_units is null or p_units < 1 or p_units > game.partnership('max_sold_units', 5) then
    return jsonb_build_object('ok', false, 'error', 'bad_units');
  end if;
  select coalesce(sum(units), 0) into listed from game.share_listings
   where property_id = p_property and seller_id = p_user and status = 'active';
  if o.owner_id = p_user then
    -- The manager keeps units − max_sold_units (≥ half) after every active listing sells.
    sellable := mine - (game.partnership('units', 10) - game.partnership('max_sold_units', 5))::integer - listed;
    if p_units > sellable then return jsonb_build_object('ok', false, 'error', 'manager_must_keep', 'sellable', greatest(sellable, 0)); end if;
  else
    if p_units > mine - listed then return jsonb_build_object('ok', false, 'error', 'not_enough_units', 'sellable', greatest(mine - listed, 0)); end if;
  end if;
  if (select count(*) from game.share_listings where property_id = p_property and status = 'active')
     >= game.partnership('max_listings_per_building', 3) then
    return jsonb_build_object('ok', false, 'error', 'too_many_listings');
  end if;
  b := game.unit_price_bounds(p_property);
  if p_unit_price is null or p_unit_price < (b ->> 'min')::bigint or p_unit_price > (b ->> 'max')::bigint then
    return jsonb_build_object('ok', false, 'error', 'bad_amount', 'min', (b ->> 'min')::bigint, 'max', (b ->> 'max')::bigint,
      'unit_value', (b ->> 'unit_value')::bigint);
  end if;
  if p_invitee is not null then
    if p_invitee = p_user then return jsonb_build_object('ok', false, 'error', 'own_listing'); end if;
    if not exists (select 1 from game.players where user_id = p_invitee) then
      return jsonb_build_object('ok', false, 'error', 'not_found');
    end if;
  end if;
  exp := now() + case when p_invitee is null
    then make_interval(days => game.partnership('listing_days', 7)::integer)
    else make_interval(hours => game.partnership('invite_hours', 48)::integer) end;
  insert into game.share_listings (property_id, seller_id, units, unit_price, invitee_id, expires_at)
  values (p_property, p_user, p_units, p_unit_price, p_invitee, exp) returning listing_id into lid;
  return jsonb_build_object('ok', true, 'listing_id', lid, 'property_id', p_property, 'units', p_units,
    'unit_price', p_unit_price, 'price', p_units * p_unit_price, 'invitee_id', p_invitee, 'expires_at', exp);
end $$;

-- Seller cancels, or the invitee declines. Idempotent by state; no money moves.
create function game.close_share_listing(p_user uuid, p_listing uuid, p_action text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare l record;
begin
  select * into l from game.share_listings where listing_id = p_listing for update;
  if not found or p_action not in ('cancel', 'decline')
     or (p_action = 'cancel' and l.seller_id <> p_user)
     or (p_action = 'decline' and l.invitee_id is distinct from p_user) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if l.status <> 'active' then return jsonb_build_object('ok', false, 'error', 'listing_closed', 'status', l.status); end if;
  update game.share_listings set status = case when p_action = 'cancel' then 'cancelled' else 'declined' end, closed_at = now()
   where listing_id = p_listing;
  return jsonb_build_object('ok', true, 'listing_id', p_listing, 'status', case when p_action = 'cancel' then 'cancelled' else 'declined' end);
end $$;

-- Buys a whole share listing (§21.3). The manager may buy a partner's listing (the units go back
-- to the manager), never their own.
create function game.buy_share_listing(p_user uuid, p_listing uuid, p_expected bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  req jsonb := jsonb_build_object('listing_id', p_listing, 'expected_price', p_expected);
  pid uuid := (select property_id from game.share_listings where listing_id = p_listing);
  st jsonb;
  cfg jsonb;
  gate text;
  l record;
  o record;
  price bigint;
  fee bigint;
  settled bigint;
  first_partner boolean;
  is_partner boolean;
  n_after integer;
  r record;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if pid is null then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  perform game.lock_holders(p_user, array[pid]);
  st := game.begin_write(p_user, p_key, 'share_trade', req);
  if not coalesce((st ->> 'go')::boolean, false) then return st; end if;
  cfg := game.current_economy();
  gate := game.trade_gate(p_user);
  if gate is not null then return jsonb_build_object('ok', false, 'error', gate); end if;
  select * into l from game.share_listings where listing_id = p_listing for update;
  select * into o from game.ownership where property_id = pid;
  if l.status = 'active' and l.expires_at <= now() then
    update game.share_listings set status = 'expired', closed_at = now() where listing_id = p_listing;
    return jsonb_build_object('ok', false, 'error', 'listing_closed', 'status', 'expired');
  end if;
  if l.status <> 'active' then return jsonb_build_object('ok', false, 'error', 'listing_closed', 'status', l.status); end if;
  if l.seller_id = p_user then return jsonb_build_object('ok', false, 'error', 'own_listing'); end if;
  if l.invitee_id is not null and l.invitee_id <> p_user then return jsonb_build_object('ok', false, 'error', 'not_invited'); end if;
  if game.units_of(pid, l.seller_id) < l.units
     or (l.seller_id = o.owner_id and game.units_of(pid, l.seller_id) - l.units
         < game.partnership('units', 10) - game.partnership('max_sold_units', 5)) then
    update game.share_listings set status = 'cancelled', closed_at = now() where listing_id = p_listing;
    return jsonb_build_object('ok', false, 'error', 'listing_closed', 'status', 'cancelled');
  end if;
  price := l.units * l.unit_price;
  if price <> p_expected then return jsonb_build_object('ok', false, 'error', 'price_changed', 'price', price); end if;
  is_partner := exists (select 1 from game.shares where property_id = pid and user_id = p_user);
  if p_user <> o.owner_id and not is_partner then
    if (select count(*) from game.shares where user_id = p_user) >= game.partnership('max_partnerships', 10) then
      return jsonb_build_object('ok', false, 'error', 'partnership_limit', 'limit', game.partnership('max_partnerships', 10)::integer);
    end if;
    -- Partners after the sale: everyone now, minus a partner seller who sells out, plus the buyer.
    n_after := (select count(*) from game.shares where property_id = pid)::integer + 1;
    if l.seller_id <> o.owner_id and game.units_of(pid, l.seller_id) = l.units then n_after := n_after - 1; end if;
    if n_after > game.partnership('max_partners', 4) then
      return jsonb_build_object('ok', false, 'error', 'too_many_partners', 'limit', game.partnership('max_partners', 4)::integer);
    end if;
  end if;
  if (st ->> 'balance')::bigint < price then
    return jsonb_build_object('ok', false, 'error', 'insufficient_funds', 'price', price, 'balance', (st ->> 'balance')::bigint);
  end if;

  first_partner := not exists (select 1 from game.shares where property_id = pid);
  fee := game.share_fee(price);
  -- The ledger row is append-only, so the answer is built first: settle with the old split.
  settled := game.split_of(pid, game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours), p_user);
  res := jsonb_build_object('ok', true, 'listing_id', p_listing, 'property_id', pid, 'units', l.units, 'price', price,
    'fee', fee, 'settled', settled, 'balance', (st ->> 'balance')::bigint - price + settled, 'tx_id', tid);
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, p_user, 'share_trade', p_key, req, res, (cfg ->> 'economy_version')::integer);
  perform game.settle_shared(tid, pid, p_user);
  perform game.pay_share_seller(tid, p_user, l.seller_id, price);
  perform game.move_units(pid, l.seller_id, p_user, l.units, price, tid, 'sold', 'bought');
  update game.share_listings set status = 'sold', closed_at = now(), buyer_id = p_user, sold_tx = tid where listing_id = p_listing;
  if first_partner and p_user <> o.owner_id then
    -- A shared building cannot be sold whole (§21.3): open offers are refunded, the listing ends.
    update game.listings set status = 'cancelled', closed_at = now() where property_id = pid and status = 'active';
    for r in select offer_id from game.offers where property_id = pid and status = 'open' order by offer_id loop
      perform game.close_offer(r.offer_id, 'superseded');
    end loop;
  end if;
  return res;
end $$;

-- ---------------------------------------------------------- buyout (§21.5)
-- The manager buys all of a partner's units at unit value; the partner pays the fee.
create function game.buyout_partner(p_user uuid, p_property uuid, p_partner uuid, p_expected bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  req jsonb := jsonb_build_object('property_id', p_property, 'partner_id', p_partner, 'expected_price', p_expected);
  st jsonb;
  cfg jsonb;
  o record;
  units integer;
  price bigint;
  fee bigint;
  settled bigint;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  perform game.lock_holders(p_user, array[p_property]);
  st := game.begin_write(p_user, p_key, 'buyout', req);
  if not coalesce((st ->> 'go')::boolean, false) then return st; end if;
  cfg := game.current_economy();
  select * into o from game.ownership where property_id = p_property;
  if not found or o.owner_id <> p_user then return jsonb_build_object('ok', false, 'error', 'not_owner'); end if;
  select s.units into units from game.shares s where s.property_id = p_property and s.user_id = p_partner;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_partner'); end if;
  price := units * game.unit_value(p_property);
  if price <> p_expected then return jsonb_build_object('ok', false, 'error', 'price_changed', 'price', price); end if;
  if (st ->> 'balance')::bigint < price then
    return jsonb_build_object('ok', false, 'error', 'insufficient_funds', 'price', price, 'balance', (st ->> 'balance')::bigint);
  end if;
  fee := game.share_fee(price);
  settled := game.split_of(p_property, game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours), p_user);
  res := jsonb_build_object('ok', true, 'property_id', p_property, 'partner_id', p_partner, 'units', units, 'price', price,
    'fee', fee, 'settled', settled, 'balance', (st ->> 'balance')::bigint - price + settled, 'tx_id', tid);
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, p_user, 'buyout', p_key, req, res, (cfg ->> 'economy_version')::integer);
  perform game.settle_shared(tid, p_property, p_user);
  perform game.pay_share_seller(tid, p_user, p_partner, price);
  perform game.move_units(p_property, p_partner, p_user, units, 0, tid, 'bought_back', 'bought');
  update game.share_listings set status = 'cancelled', closed_at = now()
   where property_id = p_property and seller_id = p_partner and status = 'active';
  return res;
end $$;

-- ------------------------------------- whole-building trades need no partners (§21.5)
-- The Phase 6 functions are kept as they are under new names; the public names lock the
-- building first and refuse with has_partners.
alter function game.make_offer(uuid, uuid, bigint, text) rename to make_offer_whole;
alter function game.accept_offer(uuid, uuid, text) rename to accept_offer_whole;
alter function game.set_listing(uuid, uuid, bigint) rename to set_listing_whole;
alter function game.buy_listing(uuid, uuid, bigint, text) rename to buy_listing_whole;
revoke all on function game.make_offer_whole(uuid, uuid, bigint, text), game.accept_offer_whole(uuid, uuid, text),
  game.set_listing_whole(uuid, uuid, bigint), game.buy_listing_whole(uuid, uuid, bigint, text)
  from public, anon, authenticated, icitylive_api;

-- Locks the building's ownership row; true when it has partners.
create function game.has_partners(p_property uuid) returns boolean
language plpgsql set search_path = '' as $$
begin
  perform 1 from game.ownership where property_id = p_property for update;
  return exists (select 1 from game.shares where property_id = p_property);
end $$;

create function game.make_offer(p_user uuid, p_property uuid, p_amount bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if game.has_partners(p_property) then return jsonb_build_object('ok', false, 'error', 'has_partners'); end if;
  return game.make_offer_whole(p_user, p_property, p_amount, p_key);
end $$;

create function game.accept_offer(p_user uuid, p_offer uuid, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if game.has_partners((select property_id from game.offers where offer_id = p_offer)) then
    return jsonb_build_object('ok', false, 'error', 'has_partners');
  end if;
  return game.accept_offer_whole(p_user, p_offer, p_key);
end $$;

create function game.set_listing(p_user uuid, p_property uuid, p_price bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if p_price is not null and game.has_partners(p_property) then return jsonb_build_object('ok', false, 'error', 'has_partners'); end if;
  return game.set_listing_whole(p_user, p_property, p_price);
end $$;

create function game.buy_listing(p_user uuid, p_listing uuid, p_expected bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if game.has_partners((select property_id from game.listings where listing_id = p_listing)) then
    return jsonb_build_object('ok', false, 'error', 'has_partners');
  end if;
  return game.buy_listing_whole(p_user, p_listing, p_expected, p_key);
end $$;

revoke all on function game.units_of(uuid, uuid), game.unit_value(uuid), game.unit_price_bounds(uuid), game.share_fee(bigint),
  game.expire_share_listings(uuid), game.settle_shared(uuid, uuid, uuid), game.pay_share_seller(uuid, uuid, uuid, bigint),
  game.move_units(uuid, uuid, uuid, integer, bigint, uuid, text, text),
  game.create_share_listing(uuid, uuid, integer, bigint, uuid), game.close_share_listing(uuid, uuid, text),
  game.buy_share_listing(uuid, uuid, bigint, text), game.buyout_partner(uuid, uuid, uuid, bigint, text),
  game.has_partners(uuid), game.make_offer(uuid, uuid, bigint, text), game.accept_offer(uuid, uuid, text),
  game.set_listing(uuid, uuid, bigint), game.buy_listing(uuid, uuid, bigint, text)
  from public, anon, authenticated;
grant execute on function game.create_share_listing(uuid, uuid, integer, bigint, uuid), game.close_share_listing(uuid, uuid, text),
  game.buy_share_listing(uuid, uuid, bigint, text), game.buyout_partner(uuid, uuid, uuid, bigint, text),
  game.expire_share_listings(uuid),
  game.make_offer(uuid, uuid, bigint, text), game.accept_offer(uuid, uuid, text),
  game.set_listing(uuid, uuid, bigint), game.buy_listing(uuid, uuid, bigint, text),
  -- read-only quotes for the API
  game.units_of(uuid, uuid), game.unit_value(uuid), game.unit_price_bounds(uuid), game.share_fee(bigint)
  to icitylive_api;
