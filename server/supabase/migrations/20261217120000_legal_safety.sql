-- Legal safety for real buildings (architecture §22).
--
-- §22.1: buildings players can buy never show a real OSM name (shops, hotels, banks, apartment
-- blocks). New imports drop them in server/src/import/load.ts and in the pipeline; this clears
-- the names already imported. Landmarks and other unsellable buildings keep theirs.
update map.buildings set name = null where eligible and name is not null;

-- §22.3: anyone signed in can report a building ("I own this building in real life, remove it",
-- or a business name that uses a real brand). Kind 'property' targets a property_id. Staff act
-- through server/curation/overrides.csv (exclude) and a re-run of curation; nothing is automatic.
alter table game.reports drop constraint if exists reports_kind_check;
alter table game.reports add constraint reports_kind_check check (kind in ('chat', 'name', 'business', 'property'));

create or replace function game.report(p_user uuid, p_kind text, p_target text, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  if p_kind not in ('chat', 'name', 'business', 'property') or p_target is null or char_length(p_target) not between 1 and 64 then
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
