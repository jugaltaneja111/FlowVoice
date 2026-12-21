create table public.flowvoice_probe (
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  platform text not null check (platform in ('ios','windows')),
  sample uuid not null,
  primary key (owner_id,platform)
);
alter table public.flowvoice_probe enable row level security;
revoke all on public.flowvoice_probe from public, anon, authenticated;
grant select, insert, update on public.flowvoice_probe to authenticated;
create policy own_probe on public.flowvoice_probe for all to authenticated
using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()));