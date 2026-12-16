-- iCityLive Phase 7, step 7.4: in-game notifications (architecture §20.5).
-- Rows are written by triggers on the tables the Phase 6 functions already change, so they land in
-- the same transaction as the event and no money function had to change. Kept 30 days and at most
-- 100 per player (engagement.notifications), trimmed on insert. The API reads them and marks them
-- read only through game.mark_notifications_read.

create table game.notifications (
  id         bigint generated always as identity primary key,
  user_id    uuid   not null references game.players on delete cascade,
  kind       text   not null check (kind in ('offer_received', 'offer_accepted', 'offer_rejected', 'offer_expired',
                                             'offer_superseded', 'listing_sold', 'likes')),
  payload    jsonb  not null default '{}'::jsonb,
  -- One row per building and day for likes (the count is updated); null for everything else.
  dedupe     text,
  created_at timestamptz not null default now(),
  read_at    timestamptz
);
create index notifications_user on game.notifications (user_id, id desc);
create unique index notifications_dedupe on game.notifications (user_id, dedupe) where dedupe is not null;
alter table game.notifications enable row level security;
revoke all on game.notifications from public, anon, authenticated;
grant select on game.notifications to icitylive_api;
create policy api_read on game.notifications for select to icitylive_api using (true);

-- Adds a notification and trims the player's list (§20.5). A likes row is updated in place.
create function game.notify(p_user uuid, p_kind text, p_payload jsonb, p_dedupe text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  keep integer := coalesce((game.engagement() #>> '{notifications,keep}')::integer, 100);
  days integer := coalesce((game.engagement() #>> '{notifications,keep_days}')::integer, 30);
  cut bigint;
begin
  if p_dedupe is not null then
    insert into game.notifications (user_id, kind, payload, dedupe) values (p_user, p_kind, p_payload, p_dedupe)
    on conflict (user_id, dedupe) where dedupe is not null
    do update set payload = excluded.payload, created_at = now(), read_at = null;
  else
    insert into game.notifications (user_id, kind, payload) values (p_user, p_kind, p_payload);
  end if;
  select id into cut from game.notifications where user_id = p_user order by id desc offset keep limit 1;
  delete from game.notifications where user_id = p_user and (id <= cut or created_at < now() - make_interval(days => days));
end $$;

-- Offers: the seller hears about a new offer; the buyer hears how it closed (withdrawals are the
-- buyer's own action and make no row).
create function game.notify_offer() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    perform game.notify(new.seller_id, 'offer_received',
      jsonb_build_object('offer_id', new.offer_id, 'property_id', new.property_id, 'amount', new.amount, 'from', new.buyer_id));
  elsif old.status = 'open' and new.status in ('accepted', 'rejected', 'expired', 'superseded') then
    perform game.notify(new.buyer_id, 'offer_' || new.status,
      jsonb_build_object('offer_id', new.offer_id, 'property_id', new.property_id, 'amount', new.amount, 'from', new.seller_id));
  end if;
  return null;
end $$;
create trigger offers_notify after insert or update of status on game.offers
  for each row execute function game.notify_offer();

-- Market: the seller hears that a listing sold, and to whom.
create function game.notify_listing() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.status = 'active' and new.status = 'sold' then
    perform game.notify(new.seller_id, 'listing_sold',
      jsonb_build_object('listing_id', new.listing_id, 'property_id', new.property_id, 'amount', new.price,
        'from', (select user_id from game.ledger_tx where tx_id = new.sold_tx)));
  end if;
  return null;
end $$;
create trigger listings_notify after update of status on game.listings
  for each row execute function game.notify_listing();

-- Likes: one row per building and Istanbul day for the owner, with today's count and the last liker.
create function game.notify_like() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform game.notify(new.owner_id, 'likes',
    jsonb_build_object('property_id', new.property_id, 'day', new.day, 'from', new.user_id,
      'count', (select count(*) from game.likes where property_id = new.property_id and day = new.day)),
    'likes:' || new.property_id || ':' || new.day);
  return null;
end $$;
create trigger likes_notify after insert on game.likes
  for each row execute function game.notify_like();

-- Marks the player's notifications up to p_up_to as read; returns how many changed.
create function game.mark_notifications_read(p_user uuid, p_up_to bigint) returns integer
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  update game.notifications set read_at = now() where user_id = p_user and id <= p_up_to and read_at is null;
  get diagnostics n = row_count;
  return n;
end $$;

-- The heartbeat's dots (§20.5): unread notifications and rewards waiting to be claimed (streak,
-- finished tasks, the bonus, achievement tiers).
create function game.me_counts(p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  today date := game.istanbul_today();
  claimable integer := 0;
  st jsonb;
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
  return jsonb_build_object(
    'unread', (select count(*) from game.notifications where user_id = p_user and read_at is null),
    'claimable', claimable);
end $$;

revoke all on function game.notify(uuid, text, jsonb, text), game.notify_offer(), game.notify_listing(), game.notify_like(),
  game.mark_notifications_read(uuid, bigint), game.me_counts(uuid) from public, anon, authenticated;
grant execute on function game.mark_notifications_read(uuid, bigint), game.me_counts(uuid) to icitylive_api;
