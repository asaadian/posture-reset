import type { SupabaseClient } from 'npm:@supabase/supabase-js@2';

export const monthlyProductId = 'core_access_monthly';

type StoreSubscription = {
  subscriptionState?: string;
  acknowledgementState?: string;
  linkedPurchaseToken?: string;
  externalAccountIdentifiers?: { obfuscatedExternalAccountId?: string };
  lineItems?: Array<{ productId?: string; expiryTime?: string }>;
};

export function monthlyAccess(subscription: StoreSubscription, now: number) {
  const expiry = Math.max(0, ...(subscription.lineItems ?? [])
    .filter((item) => item.productId === monthlyProductId)
    .map((item) => Date.parse(item.expiryTime ?? ''))
    .filter(Number.isFinite));
  const eligible = [
    'SUBSCRIPTION_STATE_ACTIVE',
    'SUBSCRIPTION_STATE_IN_GRACE_PERIOD',
    'SUBSCRIPTION_STATE_CANCELED',
  ].includes(subscription.subscriptionState ?? '');

  return {
    active: eligible && expiry > now,
    expiresAt: expiry ? new Date(expiry).toISOString() : null,
  };
}

export async function syncMonthlySubscription(args: {
  client: SupabaseClient;
  packageName: string;
  accessToken: string;
  userId: string;
  purchaseToken: string;
}) {
  const { client, packageName, accessToken, userId, purchaseToken } = args;
  const checkedAt = new Date();
  const root = 'https://androidpublisher.googleapis.com/androidpublisher/v3' +
    `/applications/${encodeURIComponent(packageName)}/purchases`;
  const token = encodeURIComponent(purchaseToken);
  const headers = { authorization: `Bearer ${accessToken}` };
  const response = await fetch(`${root}/subscriptionsv2/tokens/${token}`, { headers });

  if (response.status === 404 || response.status === 410) {
    const { data: known, error: lookupError } = await client
      .from('google_play_subscriptions').select('purchase_token')
      .eq('purchase_token', purchaseToken).eq('user_id', userId).maybeSingle();
    if (lookupError) throw lookupError;
    if (known) {
      const { error } = await client.rpc('save_google_play_monthly_subscription', {
        p_user_id: userId,
        p_token: purchaseToken,
        p_linked_token: null,
        p_checked_at: checkedAt.toISOString(),
        p_expires_at: null,
        p_active: false,
      });
      if (error) throw error;
    }
    return { ok: false, error: 'subscription_not_found', status: 404 };
  }
  if (!response.ok) throw new Error(`google_play_subscription_lookup_${response.status}`);

  const subscription: StoreSubscription = await response.json();
  if (!subscription.lineItems?.some((item) => item.productId === monthlyProductId)) {
    return { ok: false, error: 'store_product_mismatch', status: 403 };
  }

  const accountId = subscription.externalAccountIdentifiers?.obfuscatedExternalAccountId;
  const accountHash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(userId));
  const expectedAccountId = Array.from(new Uint8Array(accountHash),
    (byte) => byte.toString(16).padStart(2, '0')).join('');

  const { data: known, error: lookupError } = await client
    .from('google_play_subscriptions').select('user_id')
    .eq('purchase_token', purchaseToken).maybeSingle();
  if (lookupError) throw lookupError;
  if ((known && known.user_id !== userId) ||
      (accountId ? accountId !== expectedAccountId : !known)) {
    return { ok: false, error: 'subscription_account_mismatch', status: 409 };
  }

  const { active, expiresAt } = monthlyAccess(subscription, Date.now());
  const { data: saved, error: saveError } = await client.rpc(
    'save_google_play_monthly_subscription', {
      p_user_id: userId,
      p_token: purchaseToken,
      p_linked_token: subscription.linkedPurchaseToken ?? null,
      p_checked_at: checkedAt.toISOString(),
      p_expires_at: expiresAt,
      p_active: active,
    },
  );
  if (saveError) throw saveError;
  if (!saved) return { ok: false, error: 'purchase_token_already_used', status: 409 };
  if (!active) return { ok: false, error: 'subscription_inactive', status: 403 };

  if (subscription.acknowledgementState === 'ACKNOWLEDGEMENT_STATE_PENDING') {
    const acknowledgement = await fetch(
      `${root}/subscriptions/${monthlyProductId}/tokens/${token}:acknowledge`,
      { method: 'POST', headers: { ...headers, 'content-type': 'application/json' }, body: '{}' },
    );
    if (!acknowledgement.ok) {
      // Google can receive concurrent acknowledgement requests for the same purchase.
      const recheck = await fetch(`${root}/subscriptionsv2/tokens/${token}`, { headers });
      if (!recheck.ok ||
          (await recheck.json()).acknowledgementState !== 'ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED') {
        throw new Error(`google_play_subscription_acknowledge_${acknowledgement.status}`);
      }
    }
  }

  return { ok: true, expiresAt, status: 200 };
}
