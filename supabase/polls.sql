-- Bijelo Polje sajt: ankete
create extension if not exists pgcrypto;

create table if not exists public.polls (
  id uuid primary key default gen_random_uuid(),
  question text not null check (length(trim(question)) > 0),
  options jsonb not null check (
    jsonb_typeof(options) = 'array'
    and jsonb_array_length(options) between 2 and 6
  ),
  is_active boolean not null default true,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.poll_votes (
  id uuid primary key default gen_random_uuid(),
  poll_id uuid not null references public.polls(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  option_index integer not null check (option_index >= 0),
  created_at timestamptz not null default now(),
  constraint poll_votes_one_per_user unique (poll_id, user_id)
);

alter table public.polls enable row level security;
alter table public.poll_votes enable row level security;

drop policy if exists "Active polls and admins can read polls" on public.polls;
create policy "Active polls and admins can read polls"
on public.polls for select to anon, authenticated
using (
  is_active = true
  or exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin' and p.is_approved = true
  )
);

drop policy if exists "Admins can create polls" on public.polls;
create policy "Admins can create polls"
on public.polls for insert to authenticated
with check (
  created_by = auth.uid()
  and exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin' and p.is_approved = true
  )
);

drop policy if exists "Admins can update polls" on public.polls;
create policy "Admins can update polls"
on public.polls for update to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin' and p.is_approved = true
  )
)
with check (
  exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin' and p.is_approved = true
  )
);

drop policy if exists "Admins can delete polls" on public.polls;
create policy "Admins can delete polls"
on public.polls for delete to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin' and p.is_approved = true
  )
);

drop policy if exists "Anyone can read poll vote totals" on public.poll_votes;
drop policy if exists "Users can read own poll vote" on public.poll_votes;
create policy "Users can read own poll vote"
on public.poll_votes for select to authenticated
using (
  user_id = auth.uid()
  or exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin' and p.is_approved = true
  )
);

create or replace function public.get_poll_results(target_poll_id uuid)
returns table(option_index integer, vote_count bigint)
language sql
stable
security definer
set search_path = public
as $$
  select v.option_index, count(*)::bigint
  from public.poll_votes v
  where v.poll_id = target_poll_id
    and exists (
      select 1 from public.polls p
      where p.id = target_poll_id
        and (p.is_active = true or exists (
          select 1 from public.profiles pr
          where pr.id = auth.uid() and pr.role = 'admin' and pr.is_approved = true
        ))
    )
  group by v.option_index
  order by v.option_index;
$$;

revoke all on function public.get_poll_results(uuid) from public;
grant execute on function public.get_poll_results(uuid) to anon, authenticated;

drop policy if exists "Signed-in users can vote once in active polls" on public.poll_votes;
create policy "Signed-in users can vote once in active polls"
on public.poll_votes for insert to authenticated
with check (
  user_id = auth.uid()
  and exists (
    select 1 from public.polls p
    where p.id = poll_id
      and p.is_active = true
      and option_index < jsonb_array_length(p.options)
  )
);

grant select on public.polls to anon, authenticated;
grant insert, update, delete on public.polls to authenticated;
grant select on public.poll_votes to anon, authenticated;
grant insert on public.poll_votes to authenticated;
