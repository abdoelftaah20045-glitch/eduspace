// YouTube channel connection for one organization.
//
// The app never holds the client secret or the refresh token. This function does
// the whole device-flow handshake with Google and keeps the refresh token in
// public.youtube_oauth (deny-all table, reached only with the service role). The
// app asks for a short-lived access token when it needs to upload.
//
// Actions (POST body { action, tenant_id, device_code? }):
//   start      -> { user_code, verification_url, device_code, interval, expires_in }
//   poll       -> { ok: true, channel_title } or { pending: true } or an error code
//   token      -> { access_token, expires_in }
//   status     -> { connected, channel_title, connected_at }
//   disconnect -> { ok: true }
//
// Requires two function secrets: GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET, from an
// OAuth client of type "TVs and Limited Input devices".

import { createClient } from 'jsr:@supabase/supabase-js@2';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, content-type, apikey, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const SCOPE = 'https://www.googleapis.com/auth/youtube';

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, 'Content-Type': 'application/json' },
  });
}

async function google(url: string, form: Record<string, string>) {
  const r = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams(form).toString(),
  });
  const text = await r.text();
  let body: any = {};
  try { body = text ? JSON.parse(text) : {}; } catch { body = { raw: text }; }
  return { ok: r.ok, status: r.status, body };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return json({ error: 'method' }, 405);

  const url = Deno.env.get('SUPABASE_URL')!;
  const anon = Deno.env.get('SUPABASE_ANON_KEY')!;
  const svcKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
  const clientId = Deno.env.get('GOOGLE_CLIENT_ID');
  const clientSecret = Deno.env.get('GOOGLE_CLIENT_SECRET');
  if (!clientId || !clientSecret) return json({ error: 'not_configured' }, 500);

  const auth = req.headers.get('Authorization') ?? '';
  if (!auth.toLowerCase().startsWith('bearer ')) return json({ error: 'unauthorized' }, 401);
  const jwt = auth.slice(7);

  // Who is asking: resolve the user, then ask the database, as that user, whether
  // they administer this organization.
  const asUser = createClient(url, anon, {
    global: { headers: { Authorization: `Bearer ${jwt}` } },
    auth: { persistSession: false },
  });
  const { data: userData, error: userErr } = await asUser.auth.getUser(jwt);
  const user = userData?.user;
  if (userErr || !user) return json({ error: 'unauthorized' }, 401);

  let payload: any = {};
  try { payload = await req.json(); } catch { payload = {}; }
  const action = String(payload.action ?? '');
  const tenantId = String(payload.tenant_id ?? '');
  if (!tenantId) return json({ error: 'tenant_required' }, 400);

  const { data: isAdmin, error: adminErr } = await asUser.rpc('is_tenant_admin', { t: tenantId });
  if (adminErr) return json({ error: 'cannot_check_admin', detail: adminErr.message }, 500);
  if (isAdmin !== true) return json({ error: 'not_admin' }, 403);

  const svc = createClient(url, svcKey, { auth: { persistSession: false } });

  if (action === 'start') {
    const r = await google('https://oauth2.googleapis.com/device/code', {
      client_id: clientId,
      scope: SCOPE,
    });
    if (!r.ok) return json({ error: 'google_error', detail: r.body }, 502);
    return json({
      device_code: r.body.device_code,
      user_code: r.body.user_code,
      verification_url: r.body.verification_url,
      interval: r.body.interval ?? 5,
      expires_in: r.body.expires_in ?? 1800,
    });
  }

  if (action === 'poll') {
    const deviceCode = String(payload.device_code ?? '');
    if (!deviceCode) return json({ error: 'device_code_required' }, 400);
    const r = await google('https://oauth2.googleapis.com/token', {
      client_id: clientId,
      client_secret: clientSecret,
      device_code: deviceCode,
      grant_type: 'urn:ietf:params:oauth:grant-type:device_code',
    });
    const b = r.body ?? {};
    if (!r.ok) {
      // authorization_pending and slow_down are normal while he is typing the code.
      if (b.error === 'authorization_pending' || b.error === 'slow_down') {
        return json({ pending: true });
      }
      return json({ error: b.error ?? 'google_error', detail: b.error_description ?? '' });
    }
    if (!b.refresh_token) return json({ error: 'no_refresh_token' }, 502);

    // Which channel did he authorize? Only for the label on the admin screen.
    let channelId: string | null = null;
    let channelTitle: string | null = null;
    try {
      const ch = await fetch(
        'https://www.googleapis.com/youtube/v3/channels?part=snippet&mine=true',
        { headers: { Authorization: `Bearer ${b.access_token}` } },
      );
      const cb: any = await ch.json();
      const first = cb?.items?.[0];
      channelId = first?.id ?? null;
      channelTitle = first?.snippet?.title ?? null;
    } catch { /* the label is optional */ }

    const { error: upErr } = await svc.from('youtube_oauth').upsert({
      tenant_id: tenantId,
      refresh_token: b.refresh_token,
      channel_id: channelId,
      channel_title: channelTitle,
      connected_by: user.id,
      connected_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    }, { onConflict: 'tenant_id' });
    if (upErr) return json({ error: 'store_failed', detail: upErr.message }, 500);
    return json({ ok: true, channel_title: channelTitle });
  }

  if (action === 'token') {
    const { data: row, error } = await svc
      .from('youtube_oauth')
      .select('refresh_token')
      .eq('tenant_id', tenantId)
      .maybeSingle();
    if (error) return json({ error: 'read_failed', detail: error.message }, 500);
    if (!row?.refresh_token) return json({ error: 'not_connected' }, 409);
    const r = await google('https://oauth2.googleapis.com/token', {
      client_id: clientId,
      client_secret: clientSecret,
      refresh_token: row.refresh_token,
      grant_type: 'refresh_token',
    });
    if (!r.ok) {
      // invalid_grant means he removed access, or the project went back to Testing
      // and the token hit the 7-day limit. The app shows "reconnect".
      return json({ error: r.body?.error ?? 'google_error' }, 502);
    }
    return json({
      access_token: r.body.access_token,
      expires_in: r.body.expires_in ?? 3600,
    });
  }

  if (action === 'status') {
    const { data: row } = await svc
      .from('youtube_oauth')
      .select('channel_title, connected_at')
      .eq('tenant_id', tenantId)
      .maybeSingle();
    return json({
      connected: !!row,
      channel_title: row?.channel_title ?? null,
      connected_at: row?.connected_at ?? null,
    });
  }

  if (action === 'disconnect') {
    const { data: row } = await svc
      .from('youtube_oauth')
      .select('refresh_token')
      .eq('tenant_id', tenantId)
      .maybeSingle();
    if (!row?.refresh_token) {
      // Nothing stored: already disconnected as far as this app is concerned.
      await svc.from('youtube_oauth').delete().eq('tenant_id', tenantId);
      return json({ ok: true });
    }
    // Revoke at Google first. Deleting the row alone would leave the app's access
    // standing in his Google account, and the token can manage the whole channel.
    const rev = await fetch('https://oauth2.googleapis.com/revoke', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ token: row.refresh_token }).toString(),
    });
    const revoked = rev.ok;
    const revBody = await rev.text();
    if (!revoked) {
      // invalid_token means Google already considers it gone, which is the state
      // we wanted; anything else is a real failure and must not look successful.
      if (!revBody.includes('invalid_token')) {
        return json({ error: 'revoke_failed', detail: revBody.slice(0, 200) }, 502);
      }
    }
    const { error } = await svc.from('youtube_oauth').delete().eq('tenant_id', tenantId);
    if (error) return json({ error: 'delete_failed', detail: error.message }, 500);
    return json({ ok: true, revoked: true });
  }

  return json({ error: 'unknown_action' }, 400);
});
