create table public.google_play_subscriptions (
  purchase_token text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  checked_at timestamptz not null,
  expires_at timestamptz,
  active boolean not null
);

create index google_play_subscriptions_user_id_idx
  on public.google_play_subscriptions (user_id);

alter table public.google_play_subscriptions enable row level security;
revoke all on public.google_play_subscriptions from public, anon, authenticated;
grant select, insert, update on public.google_play_subscriptions to service_role;

create function public.save_google_play_monthly_subscription(
  p_user_id uuid,
  p_token text,
  p_linked_token text,
  p_checked_at timestamptz,
  p_expires_at timestamptz,
  p_active boolean
) returns boolean
language plpgsql
security invoker
set search_path = ''
as $$
declare
  current_expiry timestamptz;
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_user_id::text, 0));

  if exists (
    select 1 from public.google_play_subscriptions
    where purchase_token in (p_token, p_linked_token) and user_id <> p_user_id
  ) then
    return false;
  end if;

  insert into public.google_play_subscriptions
    as subscriptions (purchase_token, user_id, checked_at, expires_at, active)
    values (p_token, p_user_id, p_checked_at, p_expires_at, p_active)
  on conflict (purchase_token) do update
    set checked_at = excluded.checked_at,
        expires_at = excluded.expires_at,
        active = excluded.active
  where subscriptions.user_id = excluded.user_id
    and subscriptions.checked_at <= excluded.checked_at;

  if not found then
    return exists (
      select 1 from public.google_play_subscriptions
      where purchase_token = p_token and user_id = p_user_id
    );
  end if;

  select max(expires_at) into current_expiry
    from public.google_play_subscriptions
    where user_id = p_user_id and active and expires_at > now();

  if current_expiry is not null then
    insert into public.user_entitlements as entitlements (
      user_id, entitlement_key, status, purchase_source, product_id,
      granted_at, updated_at, expires_at
    ) values (
      p_user_id, 'core_access', 'active', 'google_play', 'core_access_monthly',
      now(), now(), current_expiry
    )
    on conflict (user_id, entitlement_key) do update
      set status = excluded.status,
          purchase_source = excluded.purchase_source,
          product_id = excluded.product_id,
          updated_at = excluded.updated_at,
          expires_at = excluded.expires_at
    where entitlements.product_id = 'core_access_monthly'
       or entitlements.status not in ('active', 'granted')
       or entitlements.expires_at <= now();
  else
    update public.user_entitlements
    set status = 'expired', updated_at = now()
    where user_id = p_user_id and entitlement_key = 'core_access'
      and product_id = 'core_access_monthly';
  end if;

  return true;
end;
$$;

revoke all on function public.save_google_play_monthly_subscription(
  uuid, text, text, timestamptz, timestamptz, boolean
) from public, anon, authenticated;
grant execute on function public.save_google_play_monthly_subscription(
  uuid, text, text, timestamptz, timestamptz, boolean
) to service_role;
