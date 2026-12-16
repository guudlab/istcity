-- iCityLive Phase 7, step 7.3: achievements and badges (architecture §20.4).
-- Progress is computed on read from rows the game already writes; each tier is claimed once, in
-- order, as one ledger transaction against system:rewards (key `ach:<id>:<tier>`). The catalog is
-- the `engagement.achievements` block of the newest economy version (economy/engagement.json).

create table game.achievement_claims (
  user_id     uuid    not null references game.players on delete cascade,
  achievement text    not null check (achievement ~ '^[a-z][a-z_]{1,23}$'),
  tier        integer not null check (tier between 1 and 5),
  claim_tx    uuid    not null references game.ledger_tx deferrable initially deferred,
  claimed_at  timestamptz not null default now(),
  primary key (user_id, achievement, tier)
);
alter table game.achievement_claims enable row level security;
revoke all on game.achievement_claims from public, anon, authenticated;
grant select on game.achievement_claims to icitylive_api;
create policy api_read on game.achievement_claims for select to icitylive_api using (true);

create index if not exists likes_user on game.likes (user_id);
create index if not exists business_events_owner_status on game.business_events (owner_id, status);

-- Progress of every achievement kind for a player (§20.4 table). Unknown ids count 0.
create function game.achievement_progress(p_user uuid) returns jsonb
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
    'rich',     (select coalesce(max(worth), 0) from game.net_worth where user_id = p_user))
$$;

-- Every achievement with its progress, claimed tiers and whether the next tier can be claimed.
create function game.achievements_state(p_user uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  eng jsonb := game.engagement();
  prog jsonb;
begin
  if eng is null then return jsonb_build_object('ok', false, 'error', 'economy_unavailable'); end if;
  prog := game.achievement_progress(p_user);
  return jsonb_build_object('ok', true, 'tiers', eng #> '{achievements,tiers}', 'achievements', (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', a ->> 'id', 'name', a ->> 'name', 'targets', a -> 'targets',
             'progress', coalesce((prog ->> (a ->> 'id'))::bigint, 0),
             'claimed', c.n,
             'next_target', a -> 'targets' -> c.n,
             'claimable', c.n < jsonb_array_length(a -> 'targets')
                          and coalesce((prog ->> (a ->> 'id'))::bigint, 0) >= (a -> 'targets' ->> c.n)::bigint)
           order by ord), '[]'::jsonb)
      from jsonb_array_elements(eng #> '{achievements,list}') with ordinality as x(a, ord)
      cross join lateral (select count(*)::int as n from game.achievement_claims ac
                           where ac.user_id = p_user and ac.achievement = a ->> 'id') c));
end $$;

-- Claims tier p_tier (1 = bronze) of achievement p_id: reached, not claimed, next in order.
create function game.claim_achievement(p_user uuid, p_id text, p_tier integer) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  eng jsonb := game.engagement();
  k text := 'ach:' || p_id || ':' || p_tier;
  st jsonb := game.begin_claim(p_user, 'ach:' || p_id || ':' || p_tier);
  a jsonb;
  tier jsonb;
  n integer;
  prog bigint;
  target bigint;
  amt bigint;
  xp integer;
  tid uuid := gen_random_uuid();
  res jsonb;
begin
  if st is not null then return st; end if;
  select x into a from jsonb_array_elements(eng #> '{achievements,list}') x where x ->> 'id' = p_id;
  if a is null or p_tier < 1 or p_tier > jsonb_array_length(a -> 'targets') then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select count(*) into n from game.achievement_claims where user_id = p_user and achievement = p_id;
  prog := coalesce((game.achievement_progress(p_user) ->> p_id)::bigint, 0);
  target := (a -> 'targets' ->> (p_tier - 1))::bigint;
  if p_tier <> n + 1 or prog < target then
    return jsonb_build_object('ok', false, 'error', 'not_ready', 'progress', prog, 'target', target, 'claimed', n);
  end if;
  tier := eng -> 'achievements' -> 'tiers' -> (p_tier - 1);
  amt := (tier ->> 'akce')::bigint;
  xp := (tier ->> 'xp')::integer;
  res := jsonb_build_object('ok', true, 'achievement', p_id, 'tier', p_tier, 'tier_id', tier ->> 'id', 'amount', amt, 'xp', xp,
    'balance', (select balance from game.wallets where user_id = p_user) + amt, 'tx_id', tid);
  perform game.book_reward(p_user, tid, 'achievement_reward', k, jsonb_build_object('achievement', p_id, 'tier', p_tier), res, amt, xp);
  insert into game.achievement_claims (user_id, achievement, tier, claim_tx) values (p_user, p_id, p_tier, tid);
  return res;
end $$;

-- Badges another player sees (§18.9 player card): count and the three best (highest tier first).
create function game.badges(p_user uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'count', (select count(*) from game.achievement_claims where user_id = p_user),
    'top', coalesce((select jsonb_agg(jsonb_build_object('id', t.achievement, 'tier', t.tier) order by t.tier desc, t.claimed_at)
                       from (select b.achievement, b.tier, b.claimed_at
                               from (select distinct on (achievement) achievement, tier, claimed_at from game.achievement_claims
                                      where user_id = p_user order by achievement, tier desc) b
                              order by b.tier desc, b.claimed_at limit 3) t), '[]'::jsonb))
$$;

revoke all on function game.achievement_progress(uuid), game.achievements_state(uuid), game.claim_achievement(uuid, text, integer),
  game.badges(uuid) from public, anon, authenticated;
grant execute on function game.achievement_progress(uuid), game.achievements_state(uuid), game.claim_achievement(uuid, text, integer),
  game.badges(uuid) to icitylive_api;
