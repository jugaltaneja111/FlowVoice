-- Account sync. Each row is one item, encrypted on the device before upload.
-- The server sees the item kind, an opaque id, the size and when it changed.
-- The exception is vault/key, which holds the key itself so that signing in is enough on a new device.
create sequence public.flowvoice_rev;
revoke all on sequence public.flowvoice_rev from public, anon, authenticated;
grant usage on sequence public.flowvoice_rev to authenticated;

create table public.flowvoice_items (
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  id text not null check (id ~ '^[a-z]{2,10}/[A-Za-z0-9_-]{1,80}$'),
  body text not null default '' check (length(body) <= 2000000),
  deleted boolean not null default false,
  rev bigint not null default nextval('public.flowvoice_rev'),
  updated_at timestamptz not null default now(),
  primary key (owner_id, id)
);
create index flowvoice_items_changes on public.flowvoice_items (owner_id, rev);

alter table public.flowvoice_items enable row level security;
revoke all on public.flowvoice_items from public, anon, authenticated;
grant select, insert, update, delete on public.flowvoice_items to authenticated;
create policy own_items on public.flowvoice_items for all to authenticated
using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));

-- Saves an item only when the device has seen its latest version. Otherwise the device
-- must read the newer version first, so no device can silently overwrite another.
create function public.flowvoice_push(items jsonb) returns jsonb
language plpgsql security invoker set search_path = '' as $$
declare
  me uuid := (select auth.uid());
  item jsonb;
  seen bigint;
  saved bigint;
  result jsonb := '[]'::jsonb;
begin
  if me is null then raise exception 'Sign in first'; end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) > 200 then raise exception 'Too many items'; end if;
  -- One writer per account, so versions become visible in order.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(me::text, 7));
  for item in select value from jsonb_array_elements(items) loop
    seen := null; saved := null;
    select i.rev into seen from public.flowvoice_items i where i.owner_id = me and i.id = item->>'id';
    if coalesce(seen, 0) = (item->>'base')::bigint then
      insert into public.flowvoice_items as t (owner_id, id, body, deleted)
      values (me, item->>'id', item->>'body', (item->>'deleted')::boolean)
      on conflict (owner_id, id) do update
        set body = excluded.body, deleted = excluded.deleted, rev = excluded.rev, updated_at = pg_catalog.now()
      returning t.rev into saved;
    end if;
    result := result || jsonb_build_object('id', item->>'id', 'rev', saved);
  end loop;
  return result;
end $$;
revoke all on function public.flowvoice_push(jsonb) from public, anon;
grant execute on function public.flowvoice_push(jsonb) to authenticated;
