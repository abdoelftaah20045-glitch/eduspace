import '../../core/maintenance.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'dart:convert';

import '../../core/disk_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/l10n.dart';
import 'author_label.dart';
import '../tenancy/limit_messages.dart';

SupabaseClient get _c => Supabase.instance.client;

/// Every discussion the student can open, newest first, across all their
/// courses: the sidebar's "discussions" entry (his spec). The row rules on
/// course_threads already limit this to courses the student may discuss, so no
/// course filter is needed here.
class DiscussionsHubScreen extends StatefulWidget {
  const DiscussionsHubScreen({super.key});

  @override
  State<DiscussionsHubScreen> createState() => _DiscussionsHubScreenState();
}

class _DiscussionsHubScreenState extends State<DiscussionsHubScreen> {
  static const _cacheKey = 'discussions_hub';
  List<Map<String, dynamic>>? _rows;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _warm();
    _load();
  }

  /// The last list we saw, before the network answers.
  Future<void> _warm() async {
    if (_rows != null) return;
    final saved = await DiskCache.load(_cacheKey);
    if (!mounted || _rows != null) return;
    if (saved.isNotEmpty) setState(() => _rows = saved);
  }

  Future<void> _load() async {
    try {
      final rows = await _c
          .from('course_threads')
          .select('id, title, body, pinned, created_at, user_id, course_id, '
              'profiles(full_name), courses(title)')
          .order('pinned', ascending: false)
          .order('created_at', ascending: false)
          .limit(100).timeout(const Duration(seconds: 20));
      final list = List<Map<String, dynamic>>.from(rows);
      DiskCache.save(_cacheKey, list);
      if (mounted) {
        setState(() {
          _rows = list;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = (_rows ?? const []).isEmpty);
    }
  }

  String _courseName(Map<String, dynamic> m) {
    final c = m['courses'];
    if (c is Map) return '${c['title'] ?? ''}';
    return '';
  }

  String _author(Map<String, dynamic> m) {
    final p = m['profiles'];
    final name = p is Map ? '${p['full_name'] ?? ''}' : '';
    return authorLabel(name, S.of(context).t('disc_member'));
  }

  String _when(BuildContext context, Map<String, dynamic> m) {
    final d = DateTime.tryParse('${m['created_at'] ?? ''}');
    if (d == null) return '';
    return DateFormat('d MMM y', S.of(context).locale.languageCode)
        .format(d.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('mt_page_discussion'))),
      body: rows == null
          ? (_failed
              ? _retry(context, s)
              : const Center(child: CircularProgressIndicator()))
          : rows.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(s.t('no_items'), textAlign: TextAlign.center),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: rows.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final m = rows[i];
                      final course = _courseName(m);
                      final who = _author(m);
                      final when = _when(context, m);
                      final bits = [course, who, when]
                          .where((x) => x.trim().isNotEmpty)
                          .join(' · ');
                      return ListTile(
                        leading: m['pinned'] == true
                            ? const Icon(Icons.push_pin_outlined)
                            : const Icon(Icons.forum_outlined),
                        title: Text('${m['title'] ?? ''}',
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: bits.isEmpty
                            ? null
                            : Text(bits,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => _ThreadScreen(thread: m)),
                        ),
                      );
                    },
                  ),
                ),
    );
  }

  Widget _retry(BuildContext context, S s) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(s.t('generic_error'), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                setState(() => _failed = false);
                _load();
              },
              child: Text(s.t('retry')),
            ),
          ],
        ),
      );
}

/// Course discussion: threads list, new thread, thread detail with replies.
class DiscussionScreen extends StatefulWidget {
  const DiscussionScreen({super.key, required this.courseId});

  final String courseId;

  @override
  State<DiscussionScreen> createState() => _DiscussionScreenState();
}

class _DiscussionScreenState extends State<DiscussionScreen> {
  List<Map<String, dynamic>>? _threads;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _warm();
    _load();
  }

  String get _cacheKey => 'threads_${widget.courseId}';

  /// Shows the last saved threads straight away, before the network answers.
  Future<void> _warm() async {
    if (_threads != null) return;
    final saved = await DiskCache.load(_cacheKey);
    if (!mounted || _threads != null) return;
    if (saved.isNotEmpty) setState(() => _threads = saved);
  }

  Future<void> _load() async {
    try {
      final rows = await _c
          .from('course_threads')
          .select('id, title, body, pinned, created_at, user_id, profiles(full_name)')
          .eq('course_id', widget.courseId)
          .order('pinned', ascending: false)
          .order('created_at', ascending: false)
          .limit(100).timeout(const Duration(seconds: 20));
      final list = List<Map<String, dynamic>>.from(rows);
      DiskCache.save(_cacheKey, list);
      if (mounted) {
        setState(() {
          _threads = list;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = _threads == null);
    }
  }

  Future<void> _newThread() async {
    final title = TextEditingController();
    final body = TextEditingController();
    // The dialog keeps the words it was given, so a post that fails on a weak
    // connection comes back filled in instead of costing the person what they
    // typed: the dialog closes before the insert, and its text used to go with
    // it on any failure.
    await _loadNewThreadDraft(title, body);
    title.addListener(() => _saveNewThreadDraft(title.text, body.text));
    body.addListener(() => _saveNewThreadDraft(title.text, body.text));
    while (mounted) {
      if (await _composeThread(title, body) != true) return;
      if (title.text.trim().isEmpty) return;
      try {
        await _c.from('course_threads').insert({
          'course_id': widget.courseId,
          'user_id': _c.auth.currentUser!.id,
          'title': title.text.trim(),
          'body': body.text.trim(),
        });
        await _saveNewThreadDraft('', '');
        await _load();
        return;
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(limitOrGeneric(context, e))));
      }
    }
  }

  /// A new thread is a title and a paragraph, and the dialog lives over the
  /// list: closing the app with it open used to throw both away. Kept per
  /// course, since the same person may draft in two courses.
  String get _kNewThread => 'draft_newthread_${widget.courseId}';

  Future<void> _loadNewThreadDraft(
      TextEditingController title, TextEditingController body) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_kNewThread);
      if (raw == null) return;
      final m = jsonDecode(raw);
      if (m is! Map) return;
      if (title.text.isEmpty) title.text = '${m['title'] ?? ''}';
      if (body.text.isEmpty) body.text = '${m['body'] ?? ''}';
    } catch (_) {}
  }

  Future<void> _saveNewThreadDraft(String title, String body) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (title.trim().isEmpty && body.trim().isEmpty) {
        await p.remove(_kNewThread);
      } else {
        await p.setString(_kNewThread,
            jsonEncode({'title': title, 'body': body}));
      }
    } catch (_) {}
  }

  /// True when the person asked to post; the fields keep what they typed.
  Future<bool?> _composeThread(
      TextEditingController title, TextEditingController body) {
    final s = S.of(context);
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('disc_new')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: title,
                decoration: InputDecoration(labelText: s.t('disc_title'))),
            const SizedBox(height: 8),
            TextField(
              controller: body,
              maxLines: 4,
              decoration: InputDecoration(labelText: s.t('disc_body')),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('disc_post'))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      MaintenanceGate(pageKey: 'discussion', child: Builder(builder: _mtBuild));

  Widget _mtBuild(BuildContext context) {
    final s = S.of(context);
    final fmt = DateFormat('d MMM, h:mm a', s.locale.languageCode);
    final threads = _threads;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('disc_title_screen'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newThread,
        icon: const Icon(Icons.add_comment_outlined),
        label: Text(s.t('disc_new')),
      ),
      body: _failed
          ? Center(child: Text(s.t('generic_error')))
          : threads == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: threads.isEmpty
                      ? ListView(children: [
                          const SizedBox(height: 120),
                          Center(child: Text(s.t('disc_empty'))),
                        ])
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(4, 12, 4, 90),
                          itemCount: threads.length,
                          itemBuilder: (context, i) {
                            final t = threads[i];
                            final who = authorLabel(
                                t['profiles'] is Map
                                    ? '${(t['profiles'] as Map)['full_name'] ?? ''}'
                                    : '',
                                s.t('disc_member'));
                            final at = DateTime.tryParse(
                                    (t['created_at'] ?? '').toString())
                                ?.toLocal();
                            return Card(
                              child: ListTile(
                                leading: CircleAvatar(
                                  child: Icon((t['pinned'] == true)
                                      ? Icons.push_pin
                                      : Icons.forum_outlined),
                                ),
                                title: Text('${t['title']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                    '$who${at == null ? '' : ' · ${fmt.format(at)}'}'),
                                onTap: () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute(
                                        builder: (_) => _ThreadScreen(thread: t)),
                                  );
                                  _load();
                                },
                              ),
                            );
                          },
                        ),
                ),
    );
  }
}

class _ThreadScreen extends StatefulWidget {
  const _ThreadScreen({required this.thread});

  final Map<String, dynamic> thread;

  @override
  State<_ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends State<_ThreadScreen> {
  final _reply = TextEditingController();
  List<Map<String, dynamic>>? _replies;
  bool _sending = false;
  bool _repliesFailed = false;

  /// A reply is often a paragraph, and it lived only in the controller until
  /// Send succeeded: closing the app threw it away. The ticket screen has kept
  /// its reply on the device for the same reason, so this one does too.
  String get _kDraft => 'draft_thread_${widget.thread['id']}';

  Future<void> _saveDraft() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (_reply.text.isEmpty) {
        await p.remove(_kDraft);
      } else {
        await p.setString(_kDraft, _reply.text);
      }
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _load();
    SharedPreferences.getInstance().then((p) {
      if (mounted && _reply.text.isEmpty) {
        _reply.text = p.getString(_kDraft) ?? '';
      }
      _reply.addListener(_saveDraft);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _reply.removeListener(_saveDraft);
    _reply.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final tid = widget.thread['id'] as String;
    try {
      final rows = await _c
          .from('course_replies')
          .select('id, body, created_at, user_id, profiles(full_name)')
          .eq('thread_id', tid)
          .order('created_at')
          .limit(200).timeout(const Duration(seconds: 20));
      if (mounted) {
        setState(() {
          _replies = List<Map<String, dynamic>>.from(rows);
          _repliesFailed = false;
        });
      }
      DiskCache.save('replies_$tid', [
        for (final m in rows) Map<String, dynamic>.from(m as Map),
      ]);
    } catch (_) {
      // No signal: the replies we last saw still stand.
      final saved = await DiskCache.load('replies_$tid');
      if (mounted) {
        setState(() {
          _replies = saved;
          _repliesFailed = saved.isEmpty;
        });
      }
    }
  }

  Future<void> _send() async {
    final text = _reply.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await _c.from('course_replies').insert({
        'thread_id': widget.thread['id'],
        'user_id': _c.auth.currentUser!.id,
        'body': text,
      });
      _reply.clear();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(limitOrGeneric(context, e))));
      }
    }
    if (mounted) setState(() => _sending = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final t = widget.thread;
    final fmt = DateFormat('d MMM, h:mm a', s.locale.languageCode);
    final replies = _replies;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('disc_title_screen'))),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
              children: [
                Text('${t['title']}',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text('${t['body'] ?? ''}'),
                const Divider(height: 28),
                if (replies == null)
                  const Center(child: CircularProgressIndicator())
                else if (_repliesFailed && replies.isEmpty)
                  Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(s.t('generic_error')),
                      TextButton(
                          onPressed: _load, child: Text(s.t('retry'))),
                    ]),
                  )
                else if (replies.isEmpty)
                  Center(child: Text(s.t('disc_no_replies')))
                else
                  ...replies.map((r) {
                    final who = authorLabel(
                        r['profiles'] is Map
                            ? '${(r['profiles'] as Map)['full_name'] ?? ''}'
                            : '',
                        s.t('disc_member'));
                    final at =
                        DateTime.tryParse((r['created_at'] ?? '').toString())
                            ?.toLocal();
                    return Card(
                      child: ListTile(
                        title: Text('${r['body']}'),
                        subtitle: Text(
                            '$who${at == null ? '' : ' · ${fmt.format(at)}'}'),
                      ),
                    );
                  }),
              ],
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _reply,
                      decoration:
                          InputDecoration(hintText: s.t('disc_reply_hint')),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.send),
                    onPressed: _sending ? null : _send,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
