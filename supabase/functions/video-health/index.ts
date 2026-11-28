// Daily video health check (oEmbed, no API key).
//  403/404  -> lesson hidden (is_hidden + auto_hidden), can come back
//  200      -> if the system hid it before, it is restored
//  401      -> embedding disabled: not touched, only counted
// Works in chunks and calls itself until every lesson was checked in this run.
// Deploy with JWT verification OFF (the x-health-secret header protects it):
//   supabase functions deploy video-health --no-verify-jwt
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const CHUNK = 300;
const ytId = (u: string) =>
  /(?:youtu\.be\/|v=|\/embed\/|\/live\/|\/shorts\/)([A-Za-z0-9_-]{11})/.exec(u ?? '')?.[1];

async function check(id: string): Promise<'ok' | 'embed' | 'gone' | 'unknown'> {
  for (let i = 0; i < 2; i++) {
    try {
      const r = await fetch(
        `https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=${id}&format=json`,
        { signal: AbortSignal.timeout(10000) });
      await r.body?.cancel();
      if (r.status === 200) return 'ok';
      if (r.status === 401) return 'embed';
      if (r.status === 403 || r.status === 404) return 'gone';
      if (r.status === 429) await new Promise((x) => setTimeout(x, 3000));
    } catch (_) { /* retry */ }
  }
  return 'unknown'; // network trouble: never hide on doubt
}

Deno.serve(async (req) => {
  try {
    const db = createClient(
      Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
    const { data: sec } = await db.from('quiz_auto_secret').select('secret').limit(1).maybeSingle();
    const given = req.headers.get('x-health-secret');
    if (!sec?.secret || given !== sec.secret) return new Response('forbidden', { status: 403 });

    const body = await req.json().catch(() => ({}));
    let runId: string | undefined = body.run_id;
    let started: string;
    if (!runId) {
      const { data: run, error } = await db.from('video_health_runs').insert({}).select('id, started_at').single();
      if (error) throw error;
      runId = run.id; started = run.started_at;
    } else {
      const { data: run } = await db.from('video_health_runs').select('started_at').eq('id', runId).single();
      started = run!.started_at;
    }

    const { data: lessons, error: le } = await db.from('lessons')
      .select('id, media_url, is_hidden, auto_hidden')
      .ilike('media_url', '%youtu%')
      .or(`health_checked_at.is.null,health_checked_at.lt.${started}`)
      .order('id').limit(CHUNK);
    if (le) throw le;

    const byVid = new Map<string, typeof lessons>();
    for (const l of lessons ?? []) {
      const id = ytId(l.media_url);
      if (!id) continue;
      if (!byVid.has(id)) byVid.set(id, []);
      byVid.get(id)!.push(l);
    }
    const ids = [...byVid.keys()];
    const gone: string[] = [], restore: string[] = [], seen: string[] = [];
    let embed = 0, next = 0;
    // lessons without a parsable id still need to be marked as seen
    for (const l of lessons ?? []) if (!ytId(l.media_url)) seen.push(l.id);
    const worker = async () => {
      while (next < ids.length) {
        const id = ids[next++];
        const st = await check(id);
        for (const l of byVid.get(id)!) {
          if (st === 'unknown') continue; // retried in the next run
          seen.push(l.id);
          if (st === 'gone' && !l.is_hidden) gone.push(l.id);
          if (st === 'ok' && l.auto_hidden) restore.push(l.id);
          if (st === 'embed') embed++;
        }
      }
    };
    await Promise.all(Array.from({ length: 6 }, worker));

    const now = new Date().toISOString();
    if (gone.length) await db.from('lessons').update({ is_hidden: true, auto_hidden: true }).in('id', gone);
    if (restore.length) await db.from('lessons').update({ is_hidden: false, auto_hidden: false }).in('id', restore);
    if (seen.length) await db.from('lessons').update({ health_checked_at: now }).in('id', seen);

    const { data: cur } = await db.from('video_health_runs').select('*').eq('id', runId).single();
    const more = (lessons?.length ?? 0) >= CHUNK && seen.length > 0;
    await db.from('video_health_runs').update({
      checked: (cur?.checked ?? 0) + seen.length,
      hidden: (cur?.hidden ?? 0) + gone.length,
      restored: (cur?.restored ?? 0) + restore.length,
      embed_blocked: (cur?.embed_blocked ?? 0) + embed,
      finished_at: more ? null : now,
    }).eq('id', runId);

    if (more) {
      const p = fetch(`${Deno.env.get('SUPABASE_URL')}/functions/v1/video-health`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'x-health-secret': sec.secret },
        body: JSON.stringify({ run_id: runId }),
      }).catch(() => {});
      // deno-lint-ignore no-explicit-any
      const rt = (globalThis as any).EdgeRuntime;
      if (rt?.waitUntil) rt.waitUntil(p); else await p;
    }
    return new Response(JSON.stringify({ ok: true, run_id: runId, chunk: seen.length, more }), {
      headers: { 'Content-Type': 'application/json' },
    });
  } catch (e) {
    return new Response(String(e), { status: 500 });
  }
});
