// Full audit: reports problems for courses, books (library), assignments and
// exams. It never edits or deletes content. Called by pg_cron every 24h (all
// four kinds) or by the admin "run now" button (one kind).
// Deploy with JWT verification OFF (the x-audit-secret header protects it):
//   supabase functions deploy content-audit --no-verify-jwt
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

type F = { kind: string; item_id: string; item_label: string; code: string; severity: string; reason: string };
// deno-lint-ignore no-explicit-any
type Row = Record<string, any>;
const URL_CAP = 300; // network checks per run (rotated daily so everything is covered)

// deno-lint-ignore no-explicit-any
async function all(db: any, table: string, cols: string): Promise<Row[]> {
  const out: Row[] = [];
  for (let from = 0; from < 100000; from += 1000) {
    const { data, error } = await db.from(table).select(cols).order('id').range(from, from + 999);
    if (error) throw new Error(`${table}: ${error.message}`);
    out.push(...(data ?? []));
    if (!data || data.length < 1000) break;
  }
  return out;
}

const blank = (x: unknown) => !x || String(x).trim() === '';
const isHttp = (u: unknown) => typeof u === 'string' && /^https?:\/\//i.test(u.trim());
const isYt = (u: string) => /youtu\.?be/i.test(u);
const norm = (s: unknown) => String(s ?? '').trim().toLowerCase().replace(/\s+/g, ' ');

async function urlOk(u: string): Promise<boolean | null> {
  for (const method of ['HEAD', 'GET']) {
    try {
      const r = await fetch(u, { method, redirect: 'follow', signal: AbortSignal.timeout(10000) });
      await r.body?.cancel();
      if (r.status < 400) return true;
      if (r.status === 404 || r.status === 410) return false;
      if (method === 'GET') return r.status === 403 || r.status === 429 ? null : false;
    } catch (_) { if (method === 'GET') return null; }
  }
  return null; // unknown: never report on doubt
}

async function checkUrls(items: { item_id: string; label: string; url: string; what: string; code: string }[],
  day: number, add: (f: Partial<F>) => void, checked: Set<string>) {
  const uniq = items.filter((i) => isHttp(i.url) && !isYt(i.url));
  const n = uniq.length;
  if (!n) return;
  const parts = Math.max(1, Math.ceil(n / URL_CAP));
  const slice = uniq.filter((_, idx) => idx % parts === day % parts);
  let next = 0;
  const worker = async () => {
    while (next < slice.length) {
      const it = slice[next++];
      checked.add(it.item_id);
      const ok = await urlOk(it.url);
      if (ok === false) add({ item_id: it.item_id, item_label: it.label, code: it.code, severity: 'error', reason: `${it.what}: الرابط مش شغال (404)` });
    }
  };
  await Promise.all(Array.from({ length: 6 }, worker));
}

Deno.serve(async (req) => {
  try {
    const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
    const { data: sec } = await db.from('quiz_auto_secret').select('secret').limit(1).maybeSingle();
    if (!sec?.secret || req.headers.get('x-audit-secret') !== sec.secret) return new Response('forbidden', { status: 403 });
    const { kind } = await req.json().catch(() => ({}));
    if (!['course', 'book', 'assignment', 'exam'].includes(kind)) return new Response('bad kind', { status: 400 });

    const day = Math.floor(Date.now() / 86400000);
    const found: F[] = [];
    const add = (f: Partial<F>) => found.push({ kind, severity: 'warn', item_label: '', reason: '', ...f } as F);
    await db.from('audit_runs').upsert({ kind, started_at: new Date().toISOString(), finished_at: null, checked: 0, problems: 0 });
    const urlChecked = new Set<string>(); // items whose URL findings are refreshed this run
    let checked = 0;

    if (kind === 'course') {
      const courses = await all(db, 'courses', 'id,title,description,cover_url,field,instructor_name,status');
      const lessons = await all(db, 'lessons', 'id,course_id,title,type,media_url,duration_seconds,is_hidden');
      checked = courses.length;
      const byC = new Map<string, Row[]>();
      for (const l of lessons) { const k = String(l.course_id); (byC.get(k) ?? byC.set(k, []).get(k)!).push(l); }
      const titles = new Map<string, number>();
      for (const c of courses) { const k = norm(c.title) + '|' + norm(c.instructor_name); titles.set(k, (titles.get(k) ?? 0) + 1); }
      const urls: Parameters<typeof checkUrls>[0] = [];
      for (const c of courses) {
        const id = String(c.id), label = String(c.title ?? '');
        const A = (code: string, reason: string, severity = 'warn') => add({ item_id: id, item_label: label, code, reason, severity });
        if (blank(c.title) || String(c.title).trim().length < 3) A('title_short', 'العنوان فاضي أو قصير جدًا', 'error');
        if (blank(c.description)) A('no_description', 'مفيش وصف');
        if (blank(c.cover_url)) A('no_cover', 'مفيش صورة غلاف');
        else urls.push({ item_id: id, label, url: String(c.cover_url), what: 'الغلاف', code: 'cover_broken' });
        if (blank(c.field)) A('no_category', 'مفيش تصنيف');
        if (blank(c.instructor_name)) A('no_teacher', 'مفيش اسم مدرس/قناة', 'info');
        if ((titles.get(norm(c.title) + '|' + norm(c.instructor_name)) ?? 0) > 1) A('duplicate', 'كورس مكرر (نفس العنوان والمدرس)');
        const ls = byC.get(id) ?? [];
        const vis = ls.filter((l) => !l.is_hidden);
        if (c.status === 'published' && ls.length === 0) A('no_lessons', 'كورس منشور من غير دروس', 'error');
        else if (c.status === 'published' && vis.length === 0) A('all_hidden', 'كل الدروس مخفية', 'error');
        let noMedia = 0, noDur = 0;
        for (const l of ls) {
          if (l.type === 'video' && blank(l.media_url)) noMedia++;
          if (l.type === 'video' && !blank(l.media_url) && !(Number(l.duration_seconds) > 0)) noDur++;
          if (!blank(l.media_url) && isHttp(l.media_url) && !isYt(String(l.media_url)) && l.type !== 'video') {
            urls.push({ item_id: id, label: `${label} / ${l.title}`, url: String(l.media_url), what: `درس "${l.title}"`, code: 'lesson_link_broken' });
          }
        }
        if (noMedia) A('lesson_no_media', `${noMedia} درس فيديو من غير رابط`, 'error');
        if (noDur) A('lesson_no_duration', `${noDur} درس من غير مدة`, 'info');
      }
      await checkUrls(urls, day, add, urlChecked);
    }

    if (kind === 'book') {
      const books = await all(db, 'library_items', 'id,title,author,file_url,cover_url,license,source,category');
      checked = books.length;
      const dup = new Map<string, number>();
      for (const b of books) { const k = norm(b.title) + '|' + norm(b.author); dup.set(k, (dup.get(k) ?? 0) + 1); }
      const urls: Parameters<typeof checkUrls>[0] = [];
      for (const b of books) {
        const id = String(b.id), label = String(b.title ?? '');
        const A = (code: string, reason: string, severity = 'warn') => add({ item_id: id, item_label: label, code, reason, severity });
        if (blank(b.title)) A('title_short', 'مفيش عنوان', 'error');
        if (blank(b.file_url)) A('no_file', 'مفيش ملف/رابط', 'error');
        else urls.push({ item_id: id, label, url: String(b.file_url), what: 'الملف', code: 'file_broken' });
        if (blank(b.cover_url)) A('no_cover', 'مفيش غلاف');
        else urls.push({ item_id: id, label, url: String(b.cover_url), what: 'الغلاف', code: 'cover_broken' });
        if (blank(b.author)) A('no_author', 'مفيش اسم مؤلف', 'info');
        if (blank(b.license) && blank(b.source)) A('no_source', 'مفيش مصدر/ترخيص');
        if ((dup.get(norm(b.title) + '|' + norm(b.author)) ?? 0) > 1) A('duplicate', 'كتاب مكرر');
      }
      await checkUrls(urls, day, add, urlChecked);
    }

    if (kind === 'assignment') {
      const asg = await all(db, 'assignments', 'id,course_id,title,description,attachment_url,due_at,max_points');
      const courses = new Map((await all(db, 'courses', 'id,status')).map((c) => [String(c.id), c.status]));
      checked = asg.length;
      const urls: Parameters<typeof checkUrls>[0] = [];
      for (const a of asg) {
        const id = String(a.id), label = String(a.title ?? '');
        const A = (code: string, reason: string, severity = 'warn') => add({ item_id: id, item_label: label, code, reason, severity });
        if (blank(a.title)) A('title_short', 'مفيش عنوان', 'error');
        if (blank(a.description)) A('no_description', 'مفيش تعليمات للتكليف');
        if (!(Number(a.max_points) > 0)) A('no_points', 'الدرجة صفر أو فاضية', 'error');
        if (!a.due_at) A('no_due', 'مفيش موعد تسليم', 'info');
        const st = courses.get(String(a.course_id));
        if (!st) A('course_missing', 'الكورس محذوف', 'error');
        else if (st !== 'published') A('course_unpublished', 'الكورس مش منشور', 'info');
        if (!blank(a.attachment_url)) urls.push({ item_id: id, label, url: String(a.attachment_url), what: 'المرفق', code: 'attachment_broken' });
      }
      await checkUrls(urls, day, add, urlChecked);
    }

    if (kind === 'exam') {
      const exams = await all(db, 'exams', 'id,course_id,title,duration_minutes,status');
      const eq = await (async () => {
        const out: Row[] = [];
        for (let from = 0; from < 200000; from += 1000) {
          const { data } = await db.from('exam_questions').select('exam_id,question_id').order('exam_id').range(from, from + 999);
          out.push(...(data ?? []));
          if (!data || data.length < 1000) break;
        }
        return out;
      })();
      const qs = new Map((await all(db, 'questions', 'id,type,body')).map((q) => [String(q.id), q]));
      const opts = new Map<string, Row[]>();
      for (const o of await all(db, 'question_options', 'id,question_id,is_correct')) {
        const k = String(o.question_id); (opts.get(k) ?? opts.set(k, []).get(k)!).push(o);
      }
      const courses = new Map((await all(db, 'courses', 'id,status')).map((c) => [String(c.id), c.status]));
      checked = exams.length;
      const byE = new Map<string, string[]>();
      for (const r of eq) { const k = String(r.exam_id); (byE.get(k) ?? byE.set(k, []).get(k)!).push(String(r.question_id)); }
      for (const e of exams) {
        const id = String(e.id), label = String(e.title ?? '');
        const A = (code: string, reason: string, severity = 'warn') => add({ item_id: id, item_label: label, code, reason, severity });
        if (blank(e.title)) A('title_short', 'مفيش عنوان', 'error');
        const ids = byE.get(id) ?? [];
        if (ids.length === 0) A('no_questions', 'الامتحان من غير أسئلة', 'error');
        if (!(Number(e.duration_minutes) > 0)) A('no_duration', 'مفيش وقت للامتحان', 'info');
        let noCorrect = 0, fewOpts = 0; const seen = new Set<string>(); let dups = 0;
        for (const qid of ids) {
          const q = qs.get(qid);
          if (!q) { A('question_missing', 'سؤال محذوف جوه الامتحان', 'error'); continue; }
          const o = opts.get(qid) ?? [];
          if (['mcq', 'true_false', 'multi'].includes(q.type)) {
            if (!o.some((x) => x.is_correct)) noCorrect++;
            if (q.type === 'mcq' && o.length < 2) fewOpts++;
          }
          const b = norm(q.body); if (seen.has(b)) dups++; else seen.add(b);
        }
        if (noCorrect) A('no_correct', `${noCorrect} سؤال من غير إجابة صحيحة`, 'error');
        if (fewOpts) A('few_options', `${fewOpts} سؤال اختيارات أقل من 2`, 'error');
        if (dups) A('dup_questions', `${dups} سؤال مكرر`);
        if (e.course_id) {
          const st = courses.get(String(e.course_id));
          if (!st) A('course_missing', 'الكورس محذوف', 'error');
          else if (e.status === 'published' && st !== 'published') A('course_unpublished', 'امتحان منشور لكورس مش منشور');
        }
      }
    }

    // replace this kind's findings: non-URL ones fully, URL ones only for re-checked items
    await db.from('audit_findings').delete().eq('kind', kind).not('code', 'like', '%_broken');
    if (urlChecked.size) {
      const list = [...urlChecked];
      for (let i = 0; i < list.length; i += 200) {
        await db.from('audit_findings').delete().eq('kind', kind).like('code', '%_broken').in('item_id', list.slice(i, i + 200));
      }
    }
    for (let i = 0; i < found.length; i += 500) {
      const { error } = await db.from('audit_findings').insert(found.slice(i, i + 500));
      if (error) throw new Error('insert: ' + error.message);
    }
    const { count } = await db.from('audit_findings').select('id', { count: 'exact', head: true }).eq('kind', kind);
    await db.from('audit_runs').upsert({ kind, finished_at: new Date().toISOString(), checked, problems: count ?? found.length });
    return new Response(JSON.stringify({ ok: true, kind, checked, problems: count }), { headers: { 'Content-Type': 'application/json' } });
  } catch (e) {
    return new Response(String(e), { status: 500 });
  }
});
