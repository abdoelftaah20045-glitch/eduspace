import '../../core/net_stats.dart';
import '../../core/scoped_cache.dart';
import '../../core/maintenance.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/disk_cache.dart';
import '../../core/l10n.dart';
import '../../core/remote_ui.dart';
import '../../core/tenant.dart';
import '../exams/data/exams_repo.dart';
import '../lives/data/lives_repo.dart';
import '../lives/lives_screen.dart';

class _Entry {
  _Entry(this.kind, this.title, this.at, {this.live});
  final String kind; // live | exam | assignment
  final String title;
  final DateTime at;
  final LiveSession? live;
}

/// Student: one timeline of live sessions, exam deadlines and assignment
/// due dates, grouped by day (screen 10).
class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key});

  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  static final _cache = ScopedCache<List<_Entry>>();
  List<_Entry>? _items = _cache.get();
  /// Every source failed and there is no saved copy: the screen must say that
  /// instead of showing an empty timeline, which reads as "nothing is due".
  bool _allFailed = false;
  /// Some sources failed and some answered. The list is real, but a whole
  /// category can be missing from it, which on a deadline screen reads as
  /// "nothing due".
  bool _partial = false;

  @override
  void initState() {
    super.initState();
    // The device copy first, then the live schedule.
    if (_items == null) _savedFirst();
    if (!_cache.fresh(const Duration(minutes: 5))) _load();
  }

  /// Shows the schedule already on the phone, so the tab opens with the
  /// timeline instead of a spinner and works with no connection.
  Future<void> _savedFirst() async {
    try {
      final rows = await DiskCache.load('schedule');
      if (!mounted || _items != null || rows.isEmpty) return;
      final out = <_Entry>[];
      for (final m in rows) {
        final d = DateTime.tryParse('${m['at'] ?? ''}');
        if (d == null) continue;
        out.add(_Entry('${m['kind'] ?? 'event'}', '${m['title'] ?? ''}', d));
      }
      if (out.isNotEmpty && mounted && _items == null) {
        setState(() => _items = out);
      }
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      await NetStats.scope('schedule', _loadZ);
    } catch (_) {
      // A throw here used to leave the timeline on its spinner for good.
      if (!mounted) return;
      setState(() {
        _allFailed = true;
        _items ??= const [];
      });
    }
  }

  Future<void> _loadZ() async {
    // The four sources are independent: ask for them together instead of
    // one after another, so the schedule tab fills in one round trip.
    var failed = 0;
    Future<List<_Entry>> lives() async {
      try {
        return [
          for (final l in await LivesRepository.fetchUpcoming(limit: 50))
            _Entry('live', l.title, l.startsAt, live: l)
        ];
      } catch (_) {
        failed++;
        return const [];
      }
    }

    Future<List<_Entry>> exams() async {
      try {
        final out = <_Entry>[];
        for (final e in await ExamsRepository.fetchExams()) {
          final at = e.availableUntil ?? e.availableFrom;
          if (at != null &&
              at.isAfter(DateTime.now().subtract(const Duration(days: 1)))) {
            out.add(_Entry('exam', e.title, at));
          }
        }
        return out;
      } catch (_) {
        failed++;
        return const [];
      }
    }

    Future<List<_Entry>> assignments() async {
      try {
        final rows = await Supabase.instance.client
            .from('assignments')
            .select('title, due_at')
            .eq('tenant_id', TenantContext.id)
            .not('due_at', 'is', null)
            .gte('due_at',
                DateTime.now().subtract(const Duration(days: 1)).toUtc().toIso8601String())
            .order('due_at')
            .limit(50).timeout(const Duration(seconds: 20));
        final out = <_Entry>[];
        for (final r in rows) {
          final d = DateTime.tryParse((r['due_at'] ?? '').toString())?.toLocal();
          if (d != null) out.add(_Entry('assignment', (r['title'] as String?) ?? '', d));
        }
        return out;
      } catch (_) {
        failed++;
        return const [];
      }
    }

    Future<List<_Entry>> events() async {
      try {
        await RemoteUi.load(maxAge: 30);
        final out = <_Entry>[];
        for (final e in RemoteUi.events) {
          final d = DateTime.tryParse((e['at'] ?? '').toString())?.toLocal();
          if (d != null &&
              d.isAfter(DateTime.now().subtract(const Duration(days: 1)))) {
            out.add(_Entry('event', (e['title'] ?? '').toString(), d));
          }
        }
        return out;
      } catch (_) {
        failed++;
        return const [];
      }
    }

    final parts = await Future.wait([lives(), exams(), assignments(), events()]);
    final out = <_Entry>[
      for (final p in parts) ...p,
    ]..sort((a, b) => a.at.compareTo(b.at));
    _cache.set(out);
    final allFailed = failed >= 4 && out.isEmpty;
    // Keep a copy on the device for the next cold start and for offline use.
    DiskCache.save('schedule', [
      for (final e in out)
        {
          'kind': e.kind,
          'title': e.title,
          'at': e.at.toIso8601String(),
        }
    ]);
    if (mounted) {
      setState(() {
        _items = out;
        _allFailed = allFailed;
        _partial = failed > 0 && !allFailed;
      });
    }
  }

  IconData _icon(String k) => switch (k) {
        'live' => Icons.videocam_outlined,
        'exam' => Icons.quiz_outlined,
        'event' => Icons.event_outlined,
        _ => Icons.assignment_outlined,
      };

  @override
  Widget build(BuildContext context) =>
      MaintenanceGate(pageKey: 'schedule', child: Builder(builder: _mtBuild));

  Widget _mtBuild(BuildContext context) {
    final s = S.of(context);
    final items = _items;
    final dayFmt = DateFormat('EEEE d MMMM', s.locale.languageCode);
    final timeFmt = DateFormat('h:mm a', s.locale.languageCode);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('sch_title'))),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: items.isEmpty
                  ? ListView(children: [
                      const SizedBox(height: 120),
                      Center(
                          child: Text(
                              _allFailed ? s.t('sch_offline') : s.t('sch_empty'))),
                      if (_allFailed) ...[
                        const SizedBox(height: 8),
                        Center(
                          child: TextButton(
                              onPressed: _load, child: Text(s.t('retry'))),
                        ),
                      ],
                    ])
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
                      itemCount: items.length + (_partial ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (_partial && i == 0) {
                          return Card(
                            color: Theme.of(context).colorScheme.errorContainer,
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Row(children: [
                                const Icon(Icons.wifi_off_outlined, size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(s.t('sch_partial'),
                                        style: const TextStyle(fontSize: 12))),
                                TextButton(
                                    onPressed: _load,
                                    child: Text(s.t('retry'))),
                              ]),
                            ),
                          );
                        }
                        final idx = _partial ? i - 1 : i;
                        final e = items[idx];
                        final newDay = idx == 0 ||
                            dayFmt.format(items[idx - 1].at) != dayFmt.format(e.at);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (newDay)
                              Padding(
                                padding: const EdgeInsets.only(top: 12, bottom: 6),
                                child: Text(dayFmt.format(e.at),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.bold)),
                              ),
                            Card(
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: Theme.of(context)
                                      .colorScheme
                                      .primaryContainer,
                                  child: Icon(_icon(e.kind)),
                                ),
                                title: Text(e.title,
                                    maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                    '${s.t('sch_${e.kind}')} · ${timeFmt.format(e.at)}'),
                                onTap: e.live == null
                                    ? null
                                    : () => Navigator.of(context).push(
                                        MaterialPageRoute(
                                            builder: (_) => LiveDetailScreen(
                                                session: e.live!))),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
    );
  }
}
