-- Minimal Glowly onboarding profile. Ingredient preferences and compiled flags
-- are intentionally out of scope until the catalog has reviewed safety data.

create table if not exists public.skin_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  first_name text not null,
  skin_type text not null,
  sensitivity text not null,
  age_bracket text not null,
  onboarding_completed_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint skin_profiles_first_name_nonblank
    check (length(btrim(first_name)) between 1 and 80),
  constraint skin_profiles_skin_type_valid
    check (skin_type in ('dry', 'oily', 'combination', 'normal')),
  constraint skin_profiles_sensitivity_valid
    check (sensitivity in ('not_sensitive', 'sometimes_reactive', 'very_reactive')),
  constraint skin_profiles_age_bracket_valid
    check (age_bracket in ('under_18', 'age_18_24', 'age_25_34', 'age_35_44', 'age_45_plus'))
);

create or replace function public.set_skin_profiles_updated_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists set_skin_profiles_updated_at on public.skin_profiles;
create trigger set_skin_profiles_updated_at
before update on public.skin_profiles
for each row execute function public.set_skin_profiles_updated_at();

alter table public.skin_profiles enable row level security;

drop policy if exists "users_read_own_skin_profile" on public.skin_profiles;
create policy "users_read_own_skin_profile"
on public.skin_profiles for select
to authenticated
using ((select auth.uid()) = user_id);

drop policy if exists "users_insert_own_skin_profile" on public.skin_profiles;
create policy "users_insert_own_skin_profile"
on public.skin_profiles for insert
to authenticated
with check ((select auth.uid()) = user_id);

drop policy if exists "users_update_own_skin_profile" on public.skin_profiles;
create policy "users_update_own_skin_profile"
on public.skin_profiles for update
to authenticated
using ((select auth.uid()) = user_id)
with check ((select auth.uid()) = user_id);

revoke all on table public.skin_profiles from public, anon;
grant select, insert, update on table public.skin_profiles to authenticated;
grant all on table public.skin_profiles to service_role;

revoke all on function public.set_skin_profiles_updated_at() from public, anon, authenticated;
grant execute on function public.set_skin_profiles_updated_at() to service_role;
