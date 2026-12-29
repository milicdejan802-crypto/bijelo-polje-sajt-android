-- Push notification device tokens for Bijelo Polje sajt
create table if not exists public.device_tokens (
  token text primary key,
  platform text not null default 'android',
  updated_at timestamptz not null default now()
);

alter table public.device_tokens enable row level security;

drop policy if exists "Allow app to register push tokens" on public.device_tokens;
create policy "Allow app to register push tokens"
  on public.device_tokens for insert to anon, authenticated
  with check (platform = 'android');

drop policy if exists "Allow app to refresh push tokens" on public.device_tokens;
create policy "Allow app to refresh push tokens"
  on public.device_tokens for update to anon, authenticated
  using (true) with check (platform = 'android');

-- Intentionally no SELECT policy: app users cannot read other devices' tokens.
