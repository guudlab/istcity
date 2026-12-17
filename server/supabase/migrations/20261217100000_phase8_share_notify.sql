-- iCityLive Phase 8, part 3 (ROADMAP 8.4): inbox rows for share trades and the "Ortak"
-- achievement (architecture §21.7). Written by triggers, like §20.5, so no money function changes.

alter table game.notifications drop constraint notifications_kind_check,
  add constraint notifications_kind_check check (kind in ('offer_received', 'offer_accepted', 'offer_rejected', 'offer_expired',
    'offer_superseded', 'listing_sold', 'likes',
    'share_invite', 'share_sold', 'share_bought_back', 'share_invite_declined'));

-- Share listings: the invitee hears about an invitation; the seller hears that a listing sold
-- (and to whom) or that an invitation was declined.
create function game.notify_share_listing() returns trigger
language plpgsql security definer set search_path = '' as $$
declare pl jsonb := jsonb_build_object('listing_id', new.listing_id, 'property_id', new.property_id,
  'units', new.units, 'amount', new.units * new.unit_price);
begin
  if tg_op = 'INSERT' then
    if new.invitee_id is not null then
      perform game.notify(new.invitee_id, 'share_invite', pl || jsonb_build_object('from', new.seller_id));
    end if;
  elsif old.status = 'active' and new.status = 'sold' then
    perform game.notify(new.seller_id, 'share_sold', pl || jsonb_build_object('from', new.buyer_id));
  elsif old.status = 'active' and new.status = 'declined' then
    perform game.notify(new.seller_id, 'share_invite_declined', pl || jsonb_build_object('from', new.invitee_id));
  end if;
  return null;
end $$;
create trigger share_listings_notify after insert or update of status on game.share_listings
  for each row execute function game.notify_share_listing();

-- Buyout: the partner hears that the manager bought their shares back, and for how much.
create function game.notify_share_event() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.event = 'bought_back' then
    perform game.notify(new.user_id, 'share_bought_back', jsonb_build_object('property_id', new.property_id, 'units', new.units,
      'amount', (select (result ->> 'price')::bigint from game.ledger_tx where tx_id = new.tx_id),
      'from', (select owner_id from game.ownership where property_id = new.property_id)));
  end if;
  return null;
end $$;
create trigger share_events_notify after insert on game.share_events
  for each row execute function game.notify_share_event();

-- Achievement progress gains `partner` (§21.7): share trades on either side, buyouts included.
create or replace function game.achievement_progress(p_user uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'owner',    (select count(*) from game.ownership_events where owner_id = p_user and event in ('acquired', 'traded')),
    'merchant', (select count(*) from game.ledger_tx where user_id = p_user and kind = 'business'),
    'master',   (select coalesce(max(level), 0) from game.businesses where owner_id = p_user),
    'events',   (select count(*) from game.business_events where owner_id = p_user and status = 'done'),
    'loved',    (select count(*) from game.likes where owner_id = p_user),
    'explorer', (select count(*) from game.likes where user_id = p_user),
    'trader',   (select count(*) from game.ledger_tx where user_id = p_user and kind = 'trade')
              + (select count(*) from game.offers where buyer_id = p_user and status = 'accepted')
              + (select count(*) from game.listings where seller_id = p_user and status = 'sold'),
    'loyal',    (select coalesce(max(longest), 0) from game.streaks where user_id = p_user),
    'rich',     (select coalesce(max(worth), 0) from game.net_worth where user_id = p_user),
    'partner',  (select count(distinct tx_id) from game.share_events where user_id = p_user))
$$;

-- Fix of 8.3: the listing is marked sold before the units move; before, move_units cancelled a
-- partner's listing that sold all their units, so the seller got no share_sold row.
-- Buys a whole share listing (§21.3). The manager may buy a partner's listing (the units go back
-- to the manager), never their own.
create or replace function game.buy_share_listing(p_user uuid, p_listing uuid, p_expected bigint, p_key text) returns jsonb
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
  -- Sold before the units move, so move_units does not cancel this very listing.
  update game.share_listings set status = 'sold', closed_at = now(), buyer_id = p_user, sold_tx = tid where listing_id = p_listing;
  perform game.move_units(pid, l.seller_id, p_user, l.units, price, tid, 'sold', 'bought');
  if first_partner and p_user <> o.owner_id then
    -- A shared building cannot be sold whole (§21.3): open offers are refunded, the listing ends.
    update game.listings set status = 'cancelled', closed_at = now() where property_id = pid and status = 'active';
    for r in select offer_id from game.offers where property_id = pid and status = 'open' order by offer_id loop
      perform game.close_offer(r.offer_id, 'superseded');
    end loop;
  end if;
  return res;
end $$;

revoke all on function game.notify_share_listing(), game.notify_share_event() from public, anon, authenticated;
