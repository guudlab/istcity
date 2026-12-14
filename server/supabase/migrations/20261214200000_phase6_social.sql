-- iCityLive Phase 6: social multiplayer (architecture §18). Names and levels, likes with a
-- capped owner tip, offers with escrow, a player market, district chat and reports.
-- Same rules as Phases 4–5: money and ownership change only inside the security-definer
-- functions below; the API role executes them and reads the tables. Numbers come from the
-- `social` key of the newest game.economy_versions row (economy/config.json), with the same
-- defaults here so the functions work before the next import stores them.

-- ------------------------------------------------------------------ players
alter table game.players
  add column xp bigint not null default 0 check (xp >= 0),
  add column linked boolean not null default false,
  add column name_changed_at timestamptz;
create unique index players_name_lower on game.players (lower(display_name)) where display_name is not null;
-- The API stores whether the verified token belongs to a linked (email) account (§18.1).
grant update (linked) on game.players to icitylive_api;

-- -------------------------------------------------------- ledger extensions
alter table game.ledger_tx drop constraint ledger_tx_kind_check,
  add constraint ledger_tx_kind_check check (kind in ('grant', 'purchase', 'income', 'admin', 'business', 'upgrade', 'event',
    'offer', 'refund', 'trade', 'like_tip'));
alter table game.ledger_postings drop constraint ledger_postings_account_check,
  add constraint ledger_postings_account_check
  check (account ~ '^(player:[0-9a-f-]{36}|escrow:[0-9a-f-]{36}|system:(grants|sales|income|admin|business|events|fees|visits))$');
alter table game.ownership_events drop constraint ownership_events_event_check,
  add constraint ownership_events_event_check check (event in ('acquired', 'retired_review', 'traded'));

-- ------------------------------------------------------------------- tables
create table game.likes (
  property_id uuid not null references game.properties,
  user_id     uuid not null references game.players on delete cascade,
  owner_id    uuid not null,
  day         date not null,
  tip         bigint not null default 0 check (tip >= 0),
  tip_tx      uuid references game.ledger_tx deferrable initially deferred,
  created_at  timestamptz not null default now(),
  primary key (property_id, user_id, day)
);
create index likes_owner_day on game.likes (owner_id, day);
create index likes_property on game.likes (property_id);

create table game.offers (
  offer_id    uuid primary key default gen_random_uuid(),
  property_id uuid   not null references game.properties,
  buyer_id    uuid   not null references game.players on delete cascade,
  seller_id   uuid   not null references game.players on delete cascade,
  amount      bigint not null check (amount > 0),
  status      text   not null default 'open'
              check (status in ('open', 'accepted', 'rejected', 'withdrawn', 'expired', 'superseded')),
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null,
  closed_at   timestamptz,
  escrow_tx   uuid not null references game.ledger_tx deferrable initially deferred,
  settle_tx   uuid references game.ledger_tx deferrable initially deferred
);
create unique index offers_one_open on game.offers (property_id, buyer_id) where status = 'open';
create index offers_buyer on game.offers (buyer_id, status);
create index offers_seller on game.offers (seller_id, status);

create table game.listings (
  listing_id  uuid primary key default gen_random_uuid(),
  property_id uuid   not null references game.properties,
  seller_id   uuid   not null references game.players on delete cascade,
  price       bigint not null check (price > 0),
  status      text   not null default 'active' check (status in ('active', 'sold', 'cancelled')),
  created_at  timestamptz not null default now(),
  closed_at   timestamptz,
  sold_tx     uuid references game.ledger_tx deferrable initially deferred
);
create unique index listings_one_active on game.listings (property_id) where status = 'active';
create index listings_active on game.listings (created_at desc) where status = 'active';

create table game.chat_messages (
  id         bigint generated always as identity primary key,
  channel    text   not null check (channel ~ '^[a-z][a-z0-9_]{1,31}$'),
  user_id    uuid   not null references game.players on delete cascade,
  body       text   not null check (char_length(body) between 1 and 200),
  created_at timestamptz not null default now(),
  hidden     boolean not null default false
);
create index chat_channel on game.chat_messages (channel, id desc);
create index chat_user on game.chat_messages (user_id, created_at desc);

create table game.reports (
  report_id   bigint generated always as identity primary key,
  reporter_id uuid not null references game.players on delete cascade,
  kind        text not null check (kind in ('chat', 'name', 'business')),
  target      text not null check (char_length(target) between 1 and 64),
  reason      text not null default '' check (char_length(reason) <= 200),
  created_at  timestamptz not null default now(),
  unique (reporter_id, kind, target)
);

alter table game.likes         enable row level security;
alter table game.offers        enable row level security;
alter table game.listings      enable row level security;
alter table game.chat_messages enable row level security;
alter table game.reports       enable row level security;
revoke all on game.likes, game.offers, game.listings, game.chat_messages, game.reports from public, anon, authenticated;
grant select on game.likes, game.offers, game.listings, game.chat_messages to icitylive_api;
create policy api_read on game.likes         for select to icitylive_api using (true);
create policy api_read on game.offers        for select to icitylive_api using (true);
create policy api_read on game.listings      for select to icitylive_api using (true);
create policy api_read on game.chat_messages for select to icitylive_api using (true);

-- ------------------------------------------------------------------ helpers
-- A social number from config (§18), or its default.
create function game.social(p_key text, p_default numeric) returns numeric
language sql stable set search_path = '' as $$
  select coalesce((game.current_economy() #>> array['social', p_key])::numeric, p_default)
$$;

-- Player level from XP (§18.2): floor(sqrt(xp / 50)) + 1. Mirrors src/economy/social.ts levelOf.
create function game.level_of(p_xp bigint) returns integer
language sql immutable set search_path = '' as $$ select floor(sqrt(greatest(p_xp, 0) / 50.0))::integer + 1 $$;

-- XP is booked from the ledger itself (§18.2): 1 XP per 100 Akçe a player spends on buildings,
-- businesses, levels and upgrades, 10 XP per completed event.
create function game.book_xp() returns trigger
language plpgsql security definer set search_path = '' as $$
declare k text; gain bigint := 0;
begin
  if new.account not like 'player:%' then return null; end if;
  select kind into k from game.ledger_tx where tx_id = new.tx_id;
  if k in ('purchase', 'business', 'upgrade') and new.amount < 0 then gain := (-new.amount) / 100;
  elsif k = 'event' and new.amount > 0 then gain := 10;
  end if;
  if gain > 0 then
    update game.players set xp = xp + gain where user_id = substr(new.account, 8)::uuid;
  end if;
  return null;
end $$;
create trigger ledger_postings_xp after insert on game.ledger_postings
  for each row execute function game.book_xp();

-- Net worth (§18.2): wallet + what the player paid for their buildings + what they spent on
-- the businesses in them (open, levels, upgrades booked against those buildings).
create view game.net_worth with (security_invoker = true) as
  select p.user_id, p.display_name, p.xp, game.level_of(p.xp) as level,
    coalesce(w.balance, 0)
      + coalesce((select sum(o.price_paid) from game.ownership o where o.owner_id = p.user_id), 0)
      + coalesce((select sum(-lp.amount) from game.ledger_tx t join game.ledger_postings lp using (tx_id)
                   where t.user_id = p.user_id and t.kind in ('business', 'upgrade') and lp.account = 'player:' || p.user_id and lp.amount < 0
                     and exists (select 1 from game.ownership o where o.owner_id = p.user_id and o.property_id::text = t.request ->> 'property_id')), 0)
      as worth,
    (select count(*) from game.ownership o where o.owner_id = p.user_id)::integer as buildings
  from game.players p left join game.wallets w using (user_id);
grant select on game.net_worth to icitylive_api;

-- Display name (§18.1). p_name is already cleaned by the API (cleanDisplayName).
create function game.set_profile(p_user uuid, p_name text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare pl record;
begin
  select * into pl from game.players where user_id = p_user for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'no_player'); end if;
  if p_name is null or char_length(p_name) not between 3 and 20 or p_name !~ '^[[:alnum:] _.]+$' then
    return jsonb_build_object('ok', false, 'error', 'bad_name');
  end if;
  if pl.display_name = p_name then return jsonb_build_object('ok', true, 'display_name', p_name); end if;
  if pl.name_changed_at is not null and pl.name_changed_at > now() - make_interval(days => game.social('name_cooldown_days', 7)::integer) then
    return jsonb_build_object('ok', false, 'error', 'name_cooldown',
      'until', pl.name_changed_at + make_interval(days => game.social('name_cooldown_days', 7)::integer));
  end if;
  if exists (select 1 from game.players where lower(display_name) = lower(p_name) and user_id <> p_user) then
    return jsonb_build_object('ok', false, 'error', 'name_taken');
  end if;
  -- The first name is free and starts no cooldown; later changes do.
  update game.players set display_name = p_name,
    name_changed_at = case when pl.display_name is null then null else now() end
   where user_id = p_user;
  return jsonb_build_object('ok', true, 'display_name', p_name);
exception when unique_violation then
  return jsonb_build_object('ok', false, 'error', 'name_taken');
end $$;

-- Shared checks for trading (§18.1): a name and a linked account.
create function game.trade_gate(p_user uuid) returns text
language sql stable set search_path = '' as $$
  select case when p.display_name is null then 'needs_name' when not p.linked then 'needs_link' end
  from game.players p where p.user_id = p_user
$$;

-- --------------------------------------------------------------- likes §18.3
create function game.like_property(p_user uuid, p_property uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  cfg jsonb := game.current_economy();
  o record;
  today date := (now() at time zone 'Europe/Istanbul')::date;
  tips_today integer;
  v_tip bigint := 0;
  tid uuid;
  likes bigint;
begin
  if cfg is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  if (select display_name from game.players where user_id = p_user) is null then
    return jsonb_build_object('ok', false, 'error', 'needs_name');
  end if;
  select * into o from game.ownership where property_id = p_property;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if o.owner_id = p_user then return jsonb_build_object('ok', false, 'error', 'own_building'); end if;
  if exists (select 1 from game.likes where property_id = p_property and user_id = p_user and day = today) then
    select count(*) into likes from game.likes where property_id = p_property;
    return jsonb_build_object('ok', true, 'liked', true, 'tip', 0, 'likes', likes, 'replayed', true);
  end if;
  perform 1 from game.wallets where user_id = o.owner_id for update;
  select count(*) into tips_today from game.likes where owner_id = o.owner_id and day = today and tip > 0;
  if tips_today < game.social('tips_per_owner_day', 20) then
    v_tip := greatest(1, game.div_round(o.income_per_hour::numeric * game.social('like_tip_pct', 0.01) * 100, 100));
    tid := gen_random_uuid();
    insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
    values (tid, o.owner_id, 'like_tip', 'like:' || p_property || ':' || p_user || ':' || today,
      jsonb_build_object('property_id', p_property, 'from', p_user), jsonb_build_object('tip', v_tip), (cfg ->> 'economy_version')::integer);
    insert into game.ledger_postings (tx_id, account, amount) values
      (tid, 'player:' || o.owner_id, v_tip), (tid, 'system:visits', -v_tip);
    update game.wallets set balance = balance + v_tip, updated_at = now() where user_id = o.owner_id;
  end if;
  insert into game.likes (property_id, user_id, owner_id, day, tip, tip_tx) values (p_property, p_user, o.owner_id, today, v_tip, tid);
  select count(*) into likes from game.likes where property_id = p_property;
  return jsonb_build_object('ok', true, 'liked', true, 'tip', v_tip, 'likes', likes);
end $$;

-- ----------------------------------------------------------- transfers §18.4
-- Refunds an open offer from its escrow and closes it with p_status. Caller holds the locks.
create function game.close_offer(p_offer uuid, p_status text) returns void
language plpgsql set search_path = '' as $$
declare
  ofr record;
  tid uuid := gen_random_uuid();
begin
  select * into ofr from game.offers where offer_id = p_offer and status = 'open' for update;
  if not found then return; end if;
  perform 1 from game.wallets where user_id = ofr.buyer_id for update;
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, ofr.buyer_id, 'refund', 'refund:' || p_offer, jsonb_build_object('offer_id', p_offer),
    jsonb_build_object('ok', true, 'offer_id', p_offer, 'amount', ofr.amount, 'status', p_status),
    (select economy_version from game.economy_versions order by economy_version desc limit 1));
  insert into game.ledger_postings (tx_id, account, amount) values
    (tid, 'escrow:' || p_offer, -ofr.amount), (tid, 'player:' || ofr.buyer_id, ofr.amount);
  update game.wallets set balance = balance + ofr.amount, updated_at = now() where user_id = ofr.buyer_id;
  update game.offers set status = p_status, closed_at = now(), settle_tx = tid where offer_id = p_offer;
end $$;

-- Refunds every expired open offer of a buyer, a seller or a property (lazy expiry, §18.4).
create function game.expire_offers(p_user uuid default null, p_property uuid default null) returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0;
begin
  for r in select offer_id from game.offers
            where status = 'open' and expires_at <= now()
              and (p_user is null or buyer_id = p_user or seller_id = p_user)
              and (p_property is null or property_id = p_property)
            order by offer_id loop
    perform game.close_offer(r.offer_id, 'expired');
    n := n + 1;
  end loop;
  return n;
end $$;

-- Moves a building, with its business, from its owner to p_buyer (§18.4, §18.8): pays the
-- seller's pending income at the old rate first, books p_price as price_paid, cancels the
-- listing and refunds all other open offers. The caller holds the ownership lock and books
-- the payment in transaction p_tx.
create function game.transfer_property(p_property uuid, p_buyer uuid, p_price bigint, p_tx uuid, p_except_offer uuid) returns bigint
language plpgsql set search_path = '' as $$
declare
  o record;
  settled bigint;
  r record;
begin
  select * into o from game.ownership where property_id = p_property for update;
  settled := game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours);
  if settled > 0 then
    insert into game.ledger_postings (tx_id, account, amount) values
      (p_tx, 'player:' || o.owner_id, settled), (p_tx, 'system:income', -settled);
    update game.wallets set balance = balance + settled, updated_at = now() where user_id = o.owner_id;
  end if;
  update game.ownership set owner_id = p_buyer, acquired_at = now(), last_collected_at = now(), price_paid = p_price
   where property_id = p_property;
  update game.businesses set owner_id = p_buyer where property_id = p_property;
  update game.business_events set status = 'missed' where property_id = p_property and status in ('offered', 'started');
  update game.listings set status = 'cancelled', closed_at = now() where property_id = p_property and status = 'active';
  insert into game.ownership_events (property_id, owner_id, event, tx_id, note)
  values (p_property, p_buyer, 'traded', p_tx, 'from ' || o.owner_id);
  for r in select offer_id from game.offers where property_id = p_property and status = 'open'
             and offer_id is distinct from p_except_offer order by offer_id loop
    perform game.close_offer(r.offer_id, 'superseded');
  end loop;
  return settled;
end $$;

-- Pays the seller p_amount − fee, the fee to system:fees (§18.4), from p_from (an escrow or the buyer).
create function game.pay_seller(p_tx uuid, p_from text, p_seller uuid, p_amount bigint) returns bigint
language plpgsql set search_path = '' as $$
declare fee bigint := game.div_round(p_amount::numeric * round(game.social('trade_fee', 0.05) * 100), 100);
begin
  insert into game.ledger_postings (tx_id, account, amount) values
    (p_tx, p_from, -p_amount), (p_tx, 'player:' || p_seller, p_amount - fee);
  if fee > 0 then
    insert into game.ledger_postings (tx_id, account, amount) values (p_tx, 'system:fees', fee);
  end if;
  update game.wallets set balance = balance + p_amount - fee, updated_at = now() where user_id = p_seller;
  return fee;
end $$;

-- Offer bounds (§18.4): at least min_offer × and at most max_offer × the price the owner paid.
create function game.price_bounds(p_paid bigint) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('min', greatest(1, ceil(p_paid * game.social('min_offer', 0.5)))::bigint,
                            'max', floor(p_paid * game.social('max_offer', 10))::bigint)
$$;

create function game.make_offer(p_user uuid, p_property uuid, p_amount bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  req jsonb := jsonb_build_object('property_id', p_property, 'amount', p_amount);
  st jsonb := game.begin_write(p_user, p_key, 'offer', req);
  cfg jsonb;
  gate text;
  o record;
  b jsonb;
  oid uuid := gen_random_uuid();
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if not coalesce((st ->> 'go')::boolean, false) then return st; end if;
  cfg := game.current_economy();
  gate := game.trade_gate(p_user);
  if gate is not null then return jsonb_build_object('ok', false, 'error', gate); end if;
  perform game.expire_offers(p_user);
  select * into o from game.ownership where property_id = p_property;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if o.owner_id = p_user then return jsonb_build_object('ok', false, 'error', 'own_building'); end if;
  b := game.price_bounds(o.price_paid);
  if p_amount is null or p_amount < (b ->> 'min')::bigint or p_amount > (b ->> 'max')::bigint then
    return jsonb_build_object('ok', false, 'error', 'bad_amount', 'min', (b ->> 'min')::bigint, 'max', (b ->> 'max')::bigint);
  end if;
  if exists (select 1 from game.offers where property_id = p_property and buyer_id = p_user and status = 'open') then
    return jsonb_build_object('ok', false, 'error', 'offer_exists');
  end if;
  if (select count(*) from game.offers where buyer_id = p_user and status = 'open') >= game.social('max_open_offers', 5) then
    return jsonb_build_object('ok', false, 'error', 'too_many_offers', 'limit', game.social('max_open_offers', 5)::integer);
  end if;
  if (select count(*) from game.ownership where owner_id = p_user) >= (cfg ->> 'max_properties_per_player')::integer then
    return jsonb_build_object('ok', false, 'error', 'limit_reached', 'limit', (cfg ->> 'max_properties_per_player')::integer);
  end if;
  if (st ->> 'balance')::bigint < p_amount then
    return jsonb_build_object('ok', false, 'error', 'insufficient_funds', 'price', p_amount, 'balance', (st ->> 'balance')::bigint);
  end if;
  res := jsonb_build_object('ok', true, 'offer_id', oid, 'property_id', p_property, 'amount', p_amount,
    'expires_at', now() + make_interval(hours => game.social('offer_hours', 48)::integer),
    'balance', (st ->> 'balance')::bigint - p_amount, 'tx_id', tid);
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, p_user, 'offer', p_key, req, res, (cfg ->> 'economy_version')::integer);
  insert into game.ledger_postings (tx_id, account, amount) values
    (tid, 'player:' || p_user, -p_amount), (tid, 'escrow:' || oid, p_amount);
  update game.wallets set balance = balance - p_amount, updated_at = now() where user_id = p_user;
  insert into game.offers (offer_id, property_id, buyer_id, seller_id, amount, expires_at, escrow_tx)
  values (oid, p_property, p_user, o.owner_id, p_amount, now() + make_interval(hours => game.social('offer_hours', 48)::integer), tid);
  return res;
end $$;

-- The owner accepts (§18.4). Settles in one transaction; the key is the seller's.
create function game.accept_offer(p_user uuid, p_offer uuid, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  req jsonb := jsonb_build_object('offer_id', p_offer, 'action', 'accept');
  st jsonb := game.begin_write(p_user, p_key, 'trade', req);
  cfg jsonb;
  gate text;
  ofr record;
  o record;
  fee bigint;
  settled bigint;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if not coalesce((st ->> 'go')::boolean, false) then return st; end if;
  cfg := game.current_economy();
  gate := game.trade_gate(p_user);
  if gate is not null then return jsonb_build_object('ok', false, 'error', gate); end if;
  select * into ofr from game.offers where offer_id = p_offer for update;
  if not found or ofr.seller_id <> p_user then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  select * into o from game.ownership where property_id = ofr.property_id for update;
  if ofr.status = 'open' and ofr.expires_at <= now() then
    perform game.close_offer(p_offer, 'expired');
    return jsonb_build_object('ok', false, 'error', 'offer_closed', 'status', 'expired');
  end if;
  if ofr.status <> 'open' then return jsonb_build_object('ok', false, 'error', 'offer_closed', 'status', ofr.status); end if;
  if o.owner_id is distinct from p_user then
    perform game.close_offer(p_offer, 'superseded');
    return jsonb_build_object('ok', false, 'error', 'not_owner');
  end if;
  if (select count(*) from game.ownership where owner_id = ofr.buyer_id) >= (cfg ->> 'max_properties_per_player')::integer then
    return jsonb_build_object('ok', false, 'error', 'buyer_limit');
  end if;
  -- The ledger row is append-only, so the answer is built first with the same maths.
  fee := game.div_round(ofr.amount::numeric * round(game.social('trade_fee', 0.05) * 100), 100);
  settled := game.pending_of(o.income_per_hour, o.last_collected_at, o.cap_hours);
  res := jsonb_build_object('ok', true, 'offer_id', p_offer, 'property_id', ofr.property_id, 'amount', ofr.amount,
    'fee', fee, 'settled', settled, 'balance', (st ->> 'balance')::bigint + ofr.amount - fee + settled, 'tx_id', tid);
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, p_user, 'trade', p_key, req, res, (cfg ->> 'economy_version')::integer);
  perform game.pay_seller(tid, 'escrow:' || p_offer, p_user, ofr.amount);
  perform game.transfer_property(ofr.property_id, ofr.buyer_id, ofr.amount, tid, p_offer);
  update game.offers set status = 'accepted', closed_at = now(), settle_tx = tid where offer_id = p_offer;
  return res;
end $$;

-- Reject (owner) or withdraw (buyer) (§18.4). No ledger key: closing is idempotent by state.
create function game.close_offer_by(p_user uuid, p_offer uuid, p_action text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ofr record;
begin
  select * into ofr from game.offers where offer_id = p_offer for update;
  if not found or (p_action = 'reject' and ofr.seller_id <> p_user) or (p_action = 'withdraw' and ofr.buyer_id <> p_user)
     or p_action not in ('reject', 'withdraw') then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if ofr.status <> 'open' then
    return jsonb_build_object('ok', false, 'error', 'offer_closed', 'status', ofr.status);
  end if;
  perform game.close_offer(p_offer, case when p_action = 'reject' then 'rejected' else 'withdrawn' end);
  return jsonb_build_object('ok', true, 'offer_id', p_offer, 'status', case when p_action = 'reject' then 'rejected' else 'withdrawn' end,
    'balance', (select balance from game.wallets where user_id = p_user));
end $$;

-- ------------------------------------------------------------- market §18.5
create function game.set_listing(p_user uuid, p_property uuid, p_price bigint) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  gate text := game.trade_gate(p_user);
  o record;
  b jsonb;
  lid uuid;
begin
  if gate is not null then return jsonb_build_object('ok', false, 'error', gate); end if;
  select * into o from game.ownership where property_id = p_property for update;
  if not found or o.owner_id <> p_user then return jsonb_build_object('ok', false, 'error', 'not_owner'); end if;
  if p_price is null then
    update game.listings set status = 'cancelled', closed_at = now() where property_id = p_property and status = 'active';
    return jsonb_build_object('ok', true, 'listing', null);
  end if;
  b := game.price_bounds(o.price_paid);
  if p_price < (b ->> 'min')::bigint or p_price > (b ->> 'max')::bigint then
    return jsonb_build_object('ok', false, 'error', 'bad_amount', 'min', (b ->> 'min')::bigint, 'max', (b ->> 'max')::bigint);
  end if;
  update game.listings set price = p_price where property_id = p_property and status = 'active' returning listing_id into lid;
  if lid is null then
    insert into game.listings (property_id, seller_id, price) values (p_property, p_user, p_price) returning listing_id into lid;
  end if;
  return jsonb_build_object('ok', true, 'listing', jsonb_build_object('listing_id', lid, 'price', p_price));
end $$;

create function game.buy_listing(p_user uuid, p_listing uuid, p_expected bigint, p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  req jsonb := jsonb_build_object('listing_id', p_listing, 'expected_price', p_expected);
  st jsonb := game.begin_write(p_user, p_key, 'trade', req);
  cfg jsonb;
  gate text;
  l record;
  o record;
  fee bigint;
  settled bigint;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if not coalesce((st ->> 'go')::boolean, false) then return st; end if;
  cfg := game.current_economy();
  gate := game.trade_gate(p_user);
  if gate is not null then return jsonb_build_object('ok', false, 'error', gate); end if;
  select * into l from game.listings where listing_id = p_listing for update;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  select * into o from game.ownership where property_id = l.property_id for update;
  if l.status <> 'active' or o.owner_id is distinct from l.seller_id then
    return jsonb_build_object('ok', false, 'error', 'listing_closed');
  end if;
  if l.seller_id = p_user then return jsonb_build_object('ok', false, 'error', 'own_building'); end if;
  if l.price <> p_expected then return jsonb_build_object('ok', false, 'error', 'price_changed', 'price', l.price); end if;
  if (select count(*) from game.ownership where owner_id = p_user) >= (cfg ->> 'max_properties_per_player')::integer then
    return jsonb_build_object('ok', false, 'error', 'limit_reached', 'limit', (cfg ->> 'max_properties_per_player')::integer);
  end if;
  if (st ->> 'balance')::bigint < l.price then
    return jsonb_build_object('ok', false, 'error', 'insufficient_funds', 'price', l.price, 'balance', (st ->> 'balance')::bigint);
  end if;
  res := jsonb_build_object('ok', true, 'listing_id', p_listing, 'property_id', l.property_id, 'price', l.price,
    'balance', (st ->> 'balance')::bigint - l.price, 'tx_id', tid);
  insert into game.ledger_tx (tx_id, user_id, kind, idempotency_key, request, result, economy_version)
  values (tid, p_user, 'trade', p_key, req, res, (cfg ->> 'economy_version')::integer);
  update game.wallets set balance = balance - l.price, updated_at = now() where user_id = p_user;
  perform 1 from game.wallets where user_id = l.seller_id for update;
  fee := game.pay_seller(tid, 'player:' || p_user, l.seller_id, l.price);
  update game.listings set status = 'sold', closed_at = now(), sold_tx = tid where listing_id = p_listing;
  settled := game.transfer_property(l.property_id, p_user, l.price, tid, null);
  return res;
end $$;

-- --------------------------------------------------------------- chat §18.6
-- p_body is already cleaned and filtered by the API.
create function game.post_chat(p_user uuid, p_channel text, p_body text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  last_at timestamptz;
  recent integer;
  mid bigint;
  keep integer := game.social('chat_keep', 200)::integer;
begin
  if (select display_name from game.players where user_id = p_user) is null then
    return jsonb_build_object('ok', false, 'error', 'needs_name');
  end if;
  if p_channel !~ '^[a-z][a-z0-9_]{1,31}$' or p_body is null or char_length(p_body) not between 1 and 200 then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  perform 1 from game.players where user_id = p_user for update;   -- one message at a time per player
  select max(created_at), count(*) filter (where created_at > now() - interval '10 minutes')
    into last_at, recent from game.chat_messages where user_id = p_user and created_at > now() - interval '10 minutes';
  if last_at is not null and last_at > now() - make_interval(secs => game.social('chat_gap_s', 3)) then
    return jsonb_build_object('ok', false, 'error', 'chat_slow');
  end if;
  if recent >= game.social('chat_per_10min', 20) then return jsonb_build_object('ok', false, 'error', 'chat_slow'); end if;
  insert into game.chat_messages (channel, user_id, body) values (p_channel, p_user, p_body) returning id into mid;
  delete from game.chat_messages where channel = p_channel
    and id < (select min(id) from (select id from game.chat_messages where channel = p_channel order by id desc limit keep) k);
  return jsonb_build_object('ok', true, 'id', mid);
end $$;

-- Reports (§18.6): stored for staff; 3 distinct reporters hide a chat message.
create function game.report(p_user uuid, p_kind text, p_target text, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  if p_kind not in ('chat', 'name', 'business') or p_target is null or char_length(p_target) not between 1 and 64 then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  insert into game.reports (reporter_id, kind, target, reason) values (p_user, p_kind, p_target, left(coalesce(p_reason, ''), 200))
  on conflict (reporter_id, kind, target) do nothing;
  if p_kind = 'chat' and p_target ~ '^[0-9]{1,18}$' then
    select count(*) into n from game.reports where kind = 'chat' and target = p_target;
    if n >= game.social('reports_to_hide', 3) then
      update game.chat_messages set hidden = true where id = p_target::bigint;
    end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function game.social(text, numeric), game.level_of(bigint), game.book_xp(), game.set_profile(uuid, text),
  game.trade_gate(uuid), game.like_property(uuid, uuid), game.close_offer(uuid, text), game.expire_offers(uuid, uuid),
  game.transfer_property(uuid, uuid, bigint, uuid, uuid), game.pay_seller(uuid, text, uuid, bigint), game.price_bounds(bigint),
  game.make_offer(uuid, uuid, bigint, text), game.accept_offer(uuid, uuid, text), game.close_offer_by(uuid, uuid, text),
  game.set_listing(uuid, uuid, bigint), game.buy_listing(uuid, uuid, bigint, text), game.post_chat(uuid, text, text),
  game.report(uuid, text, text, text) from public, anon, authenticated;
grant execute on function game.set_profile(uuid, text), game.like_property(uuid, uuid), game.expire_offers(uuid, uuid),
  game.make_offer(uuid, uuid, bigint, text), game.accept_offer(uuid, uuid, text), game.close_offer_by(uuid, uuid, text),
  game.set_listing(uuid, uuid, bigint), game.buy_listing(uuid, uuid, bigint, text), game.post_chat(uuid, text, text),
  game.report(uuid, text, text, text), game.level_of(bigint), game.price_bounds(bigint), game.social(text, numeric),
  game.trade_gate(uuid) to icitylive_api;
