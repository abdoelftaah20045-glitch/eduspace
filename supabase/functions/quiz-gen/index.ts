// Deki practice-quiz generator (Google Gemini free tier). One lesson per call.
// Runs with the CALLER's login, so database policies decide: only an admin of
// the lesson's organization can read the lesson and create the exam.
// Grounding: lesson title + description (+ chapters in it) + course title and
// field. The model is given the video itself when the video is public.
// Google's model refuses unlisted videos, and every video this app uploads is
// unlisted, so in that one case the caption track of the video (which this
// organization's channel owns) is read with the channel's token and the
// questions are written from the transcript instead.
//
// Secret needed (same as ai-assistant): GEMINI_API_KEY
// SUPABASE_URL and SUPABASE_ANON_KEY are provided automatically.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};
const json = (o: unknown) =>
  new Response(JSON.stringify(o), { headers: { ...cors, 'Content-Type': 'application/json' } });
const BASE = 'https://generativelanguage.googleapis.com/v1beta';
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

// Models that answered 403 (no access for this key) or ran out of daily quota are skipped for a while.
const badUntil = new Map<string, number>();
const isBad = (m: string) => (badUntil.get(m) ?? 0) > Date.now();

async function pickModels(key: string): Promise<string[]> {
  const fixed = ['gemini-flash-lite-latest', 'gemini-flash-latest'];
  try {
    const listed0: any[] = [];
    let token = '';
    for (let i = 0; i < 4; i++) {
      const r = await fetch(`${BASE}/models?pageSize=200${token ? `&pageToken=${token}` : ''}&key=${key}`, { signal: AbortSignal.timeout(8000) });
      const j = await r.json();
      listed0.push(...(j?.models ?? []));
      token = j?.nextPageToken ?? '';
      if (!token) break;
    }
    const ver = (n: string) => parseFloat((n.match(/gemini-(\d+(?:\.\d+)?)/) ?? [])[1] ?? '0');
    // Video input needs Gemini models (not Gemma). Includes preview names: they may be the only ones open to new keys.
    const listed: string[] = listed0
      .filter((m: any) => (m.supportedGenerationMethods ?? []).includes('generateContent'))
      .map((m: any) => String(m.name).replace('models/', ''))
      .filter((n: string) => /gemini/.test(n) && /(flash|lite|latest)/.test(n) && !/(image|tts|live|audio|embed|robotics|computer|vision|imagen|veo|aqa)/.test(n));
    const rank = (n: string) => (/lite|8b/.test(n) ? 0 : 1);
    const all = [...new Set(listed)].sort((a, b) => rank(a) - rank(b) || ver(b) - ver(a) || a.length - b.length);
    if (!all.length) return fixed;
    const ok = all.filter((m) => !isBad(m));
    return (ok.length ? ok : all).slice(0, 6);
  } catch (_) {
    return fixed;
  }
}

// Reads Google's 429 body: per-day quota (stop using that model today) or per-minute (wait the given delay).
function quotaInfo(j: any): { perDay: boolean; waitMs: number } {
  const details: any[] = j?.error?.details ?? [];
  let perDay = /per ?day|daily/i.test(String(j?.error?.message ?? '')) || /limit:\s*0\b/.test(JSON.stringify(j?.error ?? {}));
  let waitMs = 20000;
  for (const d of details) {
    for (const v of d?.violations ?? []) if (/PerDay/i.test(String(v?.quotaId ?? ''))) perDay = true;
    const rd = String(d?.retryDelay ?? '');
    const m = rd.match(/(\d+(?:\.\d+)?)s/);
    if (m) waitMs = Math.min(45000, Math.ceil(parseFloat(m[1]) * 1000) + 1000);
  }
  return { perDay, waitMs };
}

const decode = (x: string): string => {
  let r = x ?? '';
  for (let i = 0; i < 5 && r.includes('&'); i++) {
    const n = r
      .replace(/&#(\d{1,7});/g, (_m, d) => String.fromCodePoint(parseInt(d, 10)))
      .replace(/&#[xX]([0-9a-fA-F]{1,6});/g, (_m, h) => String.fromCodePoint(parseInt(h, 16)))
      .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
      .replace(/&apos;/g, "'").replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&');
    if (n === r) break;
    r = n;
  }
  return r;
};

// ---- caption fallback: start (plain JS on purpose, so the test harness runs this exact text) ----
// Only reached after the model refused the video link. A public video never
// gets here. The channel owns the unlisted ones, so its token can list and
// download their caption track and the questions are written from the words
// actually spoken in the lesson.
function cleanCaptions(raw) {
  const out = [];
  for (const line of String(raw == null ? '' : raw).split(/\r?\n/)) {
    const t = line.trim();
    if (!t) continue;
    if (/^\d+$/.test(t)) continue;
    if (/\d{1,2}:\d{2}(:\d{2})?[.,]\d{3}\s*-->/.test(t)) continue;
    if (/^(WEBVTT|NOTE|STYLE|REGION)\b/i.test(t)) continue;
    const s = t.replace(/<[^>]+>/g, '').trim();
    if (!s) continue;
    if (out[out.length - 1] === s) continue;
    out.push(s);
  }
  return out.join('\n');
}

async function channelToken(db, tenantId, env, doFetch) {
  const id = env.get('GOOGLE_CLIENT_ID');
  const secret = env.get('GOOGLE_CLIENT_SECRET');
  if (!id || !secret) return { token: null, why: 'captions_not_configured' };
  const { data: row } = await db.from('youtube_oauth').select('refresh_token').eq('tenant_id', tenantId).maybeSingle();
  if (!row || !row.refresh_token) return { token: null, why: 'channel_not_connected' };
  const r = await doFetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: id, client_secret: secret, refresh_token: row.refresh_token, grant_type: 'refresh_token' }).toString(),
    signal: AbortSignal.timeout(15000),
  });
  if (!r.ok) return { token: null, why: 'channel_not_connected' };
  const j = await r.json().catch(function () { return null; });
  const at = j && j.access_token ? String(j.access_token) : '';
  return { token: at || null, why: at ? '' : 'channel_not_connected' };
}

// The transcript of a video this channel owns, or the plain reason there is none.
async function captionPlan(db, tenantId, videoId, env, doFetch) {
  const t = await channelToken(db, tenantId, env, doFetch);
  if (!t.token) return { transcript: null, why: t.why };
  const token = t.token;
  const l = await doFetch('https://www.googleapis.com/youtube/v3/captions?part=snippet&videoId=' + encodeURIComponent(videoId), { headers: { Authorization: 'Bearer ' + token }, signal: AbortSignal.timeout(15000) });
  if (l.status === 403 || l.status === 404) return { transcript: null, why: 'video_not_ours' };
  if (!l.ok) return { transcript: null, why: 'captions_failed' };
  const lj = await l.json().catch(function () { return null; });
  const items = (lj && lj.items) || [];
  if (!items.length) return { transcript: null, why: 'no_caption_track' };
  const manual = items.find(function (i) { return i && i.snippet && i.snippet.trackKind === 'standard'; });
  const auto = items.find(function (i) { return i && i.snippet && i.snippet.trackKind === 'ASR'; });
  const pick = manual || auto || items[0];
  const cid = String((pick && pick.id) || '');
  if (!cid) return { transcript: null, why: 'no_caption_track' };
  for (const fmt of ['srt', 'vtt']) {
    const d = await doFetch('https://www.googleapis.com/youtube/v3/captions/' + encodeURIComponent(cid) + '?tfmt=' + fmt, { headers: { Authorization: 'Bearer ' + token }, signal: AbortSignal.timeout(20000) });
    if (!d.ok) continue;
    const text = cleanCaptions(await d.text());
    if (text.length > 40) return { transcript: text.slice(0, 120000), why: "" };
  }
  return { transcript: null, why: 'captions_unreadable' };
}
// ---- caption fallback: end ----

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  try {
    const key = Deno.env.get('GEMINI_API_KEY');
    if (!key) return json({ error: 'no_key' });
    const body = await req.json();
    let db: any;
    let uid: string | null = null;
    let lessonId = String(body.lesson_id ?? '');
    let publish = body.publish === true;
    let count = Math.min(20, Math.max(10, Number(body.count ?? 10)));
    let auto = false;
    const strict = true; // questions come ONLY from the video itself, never from title/description
    let tenantId = '';
    if (body.auto === true) {
      // Called by the database timer. Authenticated by the shared secret.
      auto = true;
      db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
      const { data: sec } = await db.from('quiz_auto_secret').select('secret').limit(1).maybeSingle();
      if (!sec || sec.secret !== body.secret) return json({ error: 'auth' });
      tenantId = String(body.tenant_id ?? '');
      const nowIso = new Date().toISOString();
      const { data: claimed } = await db.from('quiz_auto_config')
        .update({ busy_until: new Date(Date.now() + 4 * 60000).toISOString(), last_run: nowIso })
        .eq('tenant_id', tenantId).eq('enabled', true)
        .or(`busy_until.is.null,busy_until.lt.${nowIso}`)
        .or(`paused_until.is.null,paused_until.lt.${nowIso}`)
        .select('*').maybeSingle();
      if (!claimed) return json({ skipped: 'not_due' });
      publish = claimed.publish === true;
      count = 10;
      const { data: nid } = await db.rpc('quiz_auto_next', { t: tenantId });
      if (!nid) {
        // Stay armed: check again in 30 min so new lessons are picked up by themselves.
        await db.from('quiz_auto_config').update({ busy_until: null, paused_until: new Date(Date.now() + 30 * 60000).toISOString(), last_error: 'idle: every lesson has a quiz. Watching for new lessons.' }).eq('tenant_id', tenantId);
        return json({ done: true });
      }
      lessonId = String(nid);
    } else {
      const auth = req.headers.get('Authorization') ?? '';
      db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_ANON_KEY')!, {
        global: { headers: { Authorization: auth } },
      });
      const { data: u } = await db.auth.getUser();
      if (!u?.user) return json({ error: 'auth' });
      uid = u.user.id;
    }
    if (!lessonId) return json({ error: 'lesson_id' });
    // Auto mode bookkeeping, then the result goes back to the caller.
    const finish = async (res: any) => {
      if (auto) {
        const { data: cur } = await db.from('quiz_auto_config').select('made,skipped').eq('tenant_id', tenantId).maybeSingle();
        const upd: any = { busy_until: null, last_run: new Date().toISOString() };
        if (res.ok) { upd.made = (cur?.made ?? 0) + 1; upd.last_error = null; }
        if (res.skipped) {
          upd.skipped = (cur?.skipped ?? 0) + 1;
          await db.from('quiz_auto_skip').upsert({ lesson_id: lessonId, tenant_id: tenantId, reason: String(res.skipped), created_at: new Date().toISOString() });
        }
        if (res.quota) {
          upd.paused_until = new Date(Date.now() + 60 * 60000).toISOString();
          upd.last_error = 'quota: paused 1h, retries by itself (free Gemini limit)';
        } else if (res.error) {
          upd.paused_until = new Date(Date.now() + 20 * 60000).toISOString();
          upd.last_error = `${res.error} ${res.detail ?? ''}`.slice(0, 300);
        }
        await db.from('quiz_auto_config').update(upd).eq('tenant_id', tenantId);
      }
      return json(res);
    };

    const { data: lesson } = await db.from('lessons')
      .select('id, title, content, course_id, media_url, duration_seconds').eq('id', lessonId).maybeSingle();
    if (!lesson) return await finish({ skipped: 'lesson_missing', error: auto ? undefined : 'lesson_not_found_or_no_access' });
    const { data: course } = await db.from('courses')
      .select('id, title, field, tenant_id').eq('id', lesson.course_id).maybeSingle();
    if (!course) return await finish({ skipped: 'course_missing' });

    const { data: have } = await db.from('exams').select('id').eq('lesson_id', lessonId).limit(1);
    if (have && have.length) return await finish({ skipped: 'has_exam' });

    const title = decode(lesson.title ?? '').trim();
    const desc = decode(lesson.content ?? '').trim().slice(0, 3500);
    const cTitle = decode(course.title ?? '').trim();
    const field = decode(course.field ?? '').trim();
    const ym = String(lesson.media_url ?? '').match(/(?:youtu\.be\/|[?&]v=|embed\/|shorts\/)([A-Za-z0-9_-]{11})/);
    const videoUrl = ym ? `https://www.youtube.com/watch?v=${ym[1]}` : null;
    const mins = Math.round(Number(lesson.duration_seconds ?? 0) / 60);
    // 10 questions minimum, +1 per 4 minutes of video, 20 maximum.
    const vcount = Math.min(20, Math.max(10, 10 + Math.round((mins || 8) / 4)));
    const acount = 3 + (mins >= 20 ? 1 : 0) + (mins >= 40 ? 1 : 0);
    const vprompt =
      `Course: ${cTitle}${field ? ' (' + field + ')' : ''}\nLesson title: ${title}\n\n` +
      `Watch this video. Write ${vcount} multiple-choice questions that test ONLY what the speaker actually explains in it, spread across the video from start to end and covering each main point. ` +
      `Write in the language of the video/lesson title (Arabic stays Arabic). Do not ask about the channel, timestamps or anything not said in the video. ` +
      `Each question has exactly 4 options, exactly one correct (index 0-3), and a one-sentence explanation based on the video. ` +
      `ALSO fill assignment_questions with ${acount} short written-answer questions (one or two sentences to answer each) that make the student apply or explain what the video taught; no multiple choice. ` +
      `ALSO fill resources with links, files or materials that the speaker explicitly names or shows on screen as study resources, with the full URL ONLY if it is clearly shown or spelled out; otherwise leave resources empty. Never invent a URL.`;
    let extra: any = null;
    let grounded = false;
    let quotaHit = false;
    const prompt =
      `Course: ${cTitle}${field ? ' (' + field + ')' : ''}\nLesson title: ${title}\nLesson description:\n${desc || '(none)'}\n\n` +
      `Write ${count} multiple-choice practice questions for a student who studied this lesson topic. ` +
      `Rules: write in the same language as the lesson title (Arabic stays Arabic). Test understanding of the topic named in the title and the outline/chapters in the description if any. ` +
      `Use only well-established, textbook-level facts. Do NOT ask what the speaker said, about timestamps, the channel, or anything you cannot know from the text. ` +
      `If the title and description are too vague to write good questions, return an empty list. ` +
      `Each question has exactly 4 options, exactly one correct (index 0-3), and a one-sentence explanation.`;
    const schema = {
      type: 'OBJECT',
      properties: {
        questions: {
          type: 'ARRAY',
          items: {
            type: 'OBJECT',
            properties: {
              question: { type: 'STRING' },
              options: { type: 'ARRAY', items: { type: 'STRING' } },
              correct: { type: 'INTEGER' },
              explanation: { type: 'STRING' },
            },
            required: ['question', 'options', 'correct', 'explanation'],
          },
        },
      },
      required: ['questions'],
    };
    (schema.properties as any).assignment_questions = { type: 'ARRAY', items: { type: 'STRING' } };
    (schema.properties as any).resources = { type: 'ARRAY', items: { type: 'OBJECT', properties: { title: { type: 'STRING' }, url: { type: 'STRING' } }, required: ['title', 'url'] } };
    let qs: any[] | null = null;
    const errs: string[] = [];
    const started = Date.now();
    const models = await pickModels(key);
    let videoErr = false;
    let accessErr = false;
    for (const mode of (videoUrl ? ['video'] : [] as string[])) {
    const isVideo = mode === 'video';
    if (qs) break;
    if (!isVideo) break;
    for (const model of models) {
      for (let attempt = 0; attempt < 2 && !qs; attempt++) {
        if (Date.now() - started > (isVideo ? 140000 : 100000)) break;
        try {
          const r = await fetch(`${BASE}/models/${model}:generateContent?key=${key}`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
              contents: [{ role: 'user', parts: isVideo ? [{ fileData: { fileUri: videoUrl!, mimeType: 'video/*' } }, { text: vprompt }] : [{ text: prompt }] }],
              generationConfig: { responseMimeType: 'application/json', responseSchema: schema, temperature: 0.3, maxOutputTokens: 12000 },
            }),
            signal: AbortSignal.timeout(isVideo ? 110000 : 60000),
          });
          const j = await r.json();
          const t = (j?.candidates?.[0]?.content?.parts ?? []).filter((p: any) => !p.thought)
            .map((p: any) => p.text ?? '').join('');
          if (t) {
            const parsed = JSON.parse(t); qs = parsed.questions ?? []; extra = parsed; grounded = isVideo;
          } else {
            const em = String(j?.error?.message ?? 'empty');
            errs.push(`${model}: ${r.status} ${em.slice(0, 80)}`);
            if (r.status === 429) {
              quotaHit = true;
              const qi = quotaInfo(j);
              if (qi.perDay) { badUntil.set(model, Date.now() + 6 * 3600000); break; }
              if (attempt === 0 && Date.now() - started + qi.waitMs < 120000) { await sleep(qi.waitMs); continue; }
              break;
            }
            if (r.status === 403 || r.status === 404) { accessErr = true; badUntil.set(model, Date.now() + 6 * 3600000); break; }
            if (r.status === 400 && /video|youtube|private|unavailable|could not (fetch|access|process)/i.test(em)) { videoErr = true; break; }
            if (r.status === 503 || r.status === 500) { await sleep(1500); continue; }
            break;
          }
        } catch (e) {
          errs.push(`${model}: ${String(e).slice(0, 60)}`);
          break;
        }
      }
      if (qs) break;
    }
    }
    if (qs === null) {
      if (!videoUrl) return await finish({ skipped: 'no_youtube_link' });
      if (quotaHit && !videoErr) return await finish({ quota: true, retry: true, detail: errs.join(' | ').slice(0, 300) });
      if (videoErr) {
        // Google's model takes only public videos, so it refused this one. Read
        // the transcript the channel owns and write the questions from that,
        // instead of skipping a lesson whose video plays fine in the app.
        const vid = ym ? String(ym[1]) : '';
        const ownerTenant = tenantId || String(course.tenant_id ?? '');
        const plan = vid ? await captionPlan(db, ownerTenant, vid, Deno.env, fetch) : { transcript: null, why: 'video_unavailable' };
        if (plan.transcript) {
          const tprompt =
            `Course: ${cTitle}${field ? ' (' + field + ')' : ''}\nLesson title: ${title}\n\n` +
            `Transcript of the lesson video:\n${plan.transcript}\n\n` +
            `Write ${vcount} multiple-choice questions that test ONLY what this transcript teaches, spread across it from start to end and covering each main point. ` +
            `Write in the language of the transcript and lesson title (Arabic stays Arabic). Do not ask about the channel, timestamps, or anything not said in it. ` +
            `Each question has exactly 4 options, exactly one correct (index 0-3), and a one-sentence explanation taken from the transcript. ` +
            `ALSO fill assignment_questions with ${acount} short written-answer questions (one or two sentences to answer each) that make the student apply or explain what was taught; no multiple choice. ` +
            `ALSO fill resources with links, files or materials the speaker explicitly names or shows on screen, with the full URL only if it is clearly shown or spelled out; otherwise leave resources empty. Never invent a URL.`;
          for (const model of models) {
            for (let attempt = 0; attempt < 2 && !qs; attempt++) {
              try {
                const r = await fetch(`${BASE}/models/${model}:generateContent?key=${key}`, {
                  method: 'POST',
                  headers: { 'Content-Type': 'application/json' },
                  body: JSON.stringify({
                    contents: [{ role: 'user', parts: [{ text: tprompt }] }],
                    generationConfig: { responseMimeType: 'application/json', responseSchema: schema, temperature: 0.3, maxOutputTokens: 12000 },
                  }),
                  signal: AbortSignal.timeout(60000),
                });
                const j = await r.json();
                const t = (j?.candidates?.[0]?.content?.parts ?? []).filter((p: any) => !p.thought).map((p: any) => p.text ?? '').join('');
                if (t) {
                  const parsed = JSON.parse(t);
                  qs = parsed.questions ?? [];
                  extra = parsed;
                  grounded = true;
                } else {
                  const em = String(j?.error?.message ?? 'empty');
                  errs.push(`transcript ${model}: ${r.status} ${em.slice(0, 80)}`);
                  if (r.status === 429) {
                    quotaHit = true;
                    const qi = quotaInfo(j);
                    if (qi.perDay) break;
                    if (attempt === 0 && Date.now() - started + qi.waitMs < 120000) { await sleep(qi.waitMs); continue; }
                    break;
                  }
                  if (r.status === 403 || r.status === 404) { accessErr = true; break; }
                  if (r.status === 503 || r.status === 500) { await sleep(1500); continue; }
                  break;
                }
              } catch (e) {
                errs.push(`transcript ${model}: ${String(e).slice(0, 60)}`);
                break;
              }
            }
            if (qs) break;
          }
        }
        if (qs === null) {
          if (quotaHit) return await finish({ quota: true, retry: true, detail: errs.join(' | ').slice(0, 300) });
          if (accessErr) return await finish({ error: 'model_access', retry: true, detail: errs.join(' | ').slice(0, 300) });
          // A named reason, not a generic skip: the admin sees which of these it was.
          return await finish({ skipped: plan.why || 'transcript_failed', detail: errs.join(' | ').slice(0, 200) });
        }
      }
      if (accessErr) return await finish({ error: 'model_access', retry: true, detail: errs.join(' | ').slice(0, 300) });
      return await finish({ error: 'gemini', retry: true, detail: errs.join(' | ').slice(0, 300) });
    }
    if (qs === null) return await finish({ error: 'gemini', detail: errs.join(' | ').slice(0, 400) });
    const good = qs.filter((q) =>
      q && typeof q.question === 'string' && q.question.trim() && Array.isArray(q.options) &&
      q.options.length === 4 && q.options.every((o: any) => typeof o === 'string' && o.trim()) &&
      Number.isInteger(q.correct) && q.correct >= 0 && q.correct <= 3 &&
      new Set(q.options.map((o: string) => o.trim())).size === 4);
    if (good.length < 6) return await finish({ skipped: 'too_vague', got: good.length });

    const { data: exam, error: e1 } = await db.from('exams').insert({
      course_id: course.id,
      lesson_id: lesson.id,
      tenant_id: course.tenant_id,
      title: `تدريب: ${title}`.slice(0, 200),
      description: grounded ? 'اختبار تدريبي مولّد بالذكاء الاصطناعي من محتوى الفيديو. للتدريب فقط وقد يحتوي على أخطاء.' : 'اختبار تدريبي مولّد بالذكاء الاصطناعي من عنوان الدرس ووصفه. للتدريب فقط.',
      status: publish ? 'published' : 'draft',
      pass_grade: Math.ceil(good.length * 0.6),
      max_attempts: 3,
      created_by: uid,
    }).select('id').single();
    if (e1 || !exam) return await finish({ error: 'exam_insert', detail: String(e1?.message ?? '') });
    let order = 0;
    for (const q of good) {
      const { data: row, error: e2 } = await db.from('questions').insert({
        tenant_id: course.tenant_id,
        type: 'mcq',
        body: q.question.trim(),
        points: 1,
        explanation: String(q.explanation ?? '').trim() || null,
      }).select('id').single();
      if (e2 || !row) continue;
      await db.from('question_options').insert(
        q.options.map((o: string, i: number) => ({
          question_id: row.id, body: o.trim(), is_correct: i === q.correct, sort_order: i,
        })));
      await db.from('exam_questions').insert({ exam_id: exam.id, question_id: row.id, sort_order: order++ });
    }
    // Assignment card (draft or published like the quiz) and link suggestions.
    // Best effort: a missing table (SQL not run yet) never blocks the quiz.
    try {
      const aq: string[] = (Array.isArray(extra?.assignment_questions) ? extra.assignment_questions : [])
        .filter((x: any) => typeof x === 'string' && x.trim()).map((x: string) => x.trim()).slice(0, 6);
      if (aq.length >= 2) {
        const { data: ha } = await db.from('assignments').select('id').eq('lesson_id', lesson.id).limit(1);
        if (!ha || !ha.length) {
          const base: any = {
            course_id: course.id, lesson_id: lesson.id,
            title: `تكليف: ${title}`.slice(0, 200),
            description: 'أجب عن الأسئلة دي بإجابات قصيرة.',
            max_points: aq.length * 2, allow_late: false,
            status: publish ? 'published' : 'draft', ai_generated: true, questions: aq, created_by: uid,
          };
          const r1 = await db.from('assignments').insert({ ...base, tenant_id: course.tenant_id });
          if (r1.error) await db.from('assignments').insert(base);
        }
      }
      const rs: any[] = (Array.isArray(extra?.resources) ? extra.resources : [])
        .filter((r: any) => r && /^https?:\/\/[^\s]+$/i.test(String(r.url ?? ''))).slice(0, 8);
      if (rs.length) {
        await db.from('lesson_link_suggestions').upsert(
          rs.map((r) => ({ tenant_id: course.tenant_id, lesson_id: lesson.id, title: String(r.title || r.url).slice(0, 120), url: String(r.url) })),
          { onConflict: 'lesson_id,url', ignoreDuplicates: true });
      }
    } catch (_) { /* optional parts */ }
    return await finish({ ok: true, exam_id: exam.id, questions: order, grounded, status: publish ? 'published' : 'draft' });
  } catch (e) {
    return json({ error: 'handler', detail: String(e).slice(0, 300) });
  }
});
