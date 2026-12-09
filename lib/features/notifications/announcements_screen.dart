import '../../core/maintenance.dart';
import 'package:flutter/material.dart';
import '../../core/image_carousel.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/disk_cache.dart';
import '../../core/l10n.dart';
import '../../core/tenant.dart';

class _Ann {
  _Ann(this.id, this.title, this.body, this.at,
      [this.images = const [], this.slideSeconds = 4]);
  final int slideSeconds;
  final List<String> images;
  final String id;
  final String title;
  final String body;
  final DateTime at;
}

/// Student: all active announcements, newest first, with a detail page
/// (screen 11).
class AnnouncementsScreen extends StatefulWidget {
  const AnnouncementsScreen({super.key});

  @override
  State<AnnouncementsScreen> createState() => _AnnouncementsScreenState();
}

class _AnnouncementsScreenState extends State<AnnouncementsScreen> {
  List<_Ann>? _items;
  bool _failed = false;
  DateTime? _savedAt;

  static const String _cacheName = 'announcements';

  @override
  void initState() {
    super.initState();
    _warm();
    _load();
  }

  /// Shows the last saved announcements straight away, before the network
  /// answers, with the time that copy was read.
  Future<void> _warm() async {
    if (_items != null) return;
    final saved = await DiskCache.load(_cacheName);
    if (!mounted || _items != null || saved.isEmpty) return;
    final out = _map(saved, DateTime.now().toUtc());
    if (out.isEmpty) return;
    setState(() {
      _items = out;
      _savedAt =
          DateTime.tryParse('${saved.first['_saved_at'] ?? ''}')?.toLocal();
    });
  }

  List<_Ann> _map(List rows, DateTime now) {
    final out = <_Ann>[];
    for (final m in rows) {
      final ends = DateTime.tryParse((m['ends_at'] ?? '').toString());
      if (ends != null && ends.isBefore(now)) continue;
      out.add(_Ann(
        (m['id'] ?? '').toString(),
        (m['title'] as String?) ?? '',
        (m['body'] as String?) ?? '',
        DateTime.tryParse((m['created_at'] ?? '').toString())?.toLocal() ??
            DateTime.now(),
        [
          if (m['images'] is List)
            for (final u in m['images'] as List) u.toString(),
        ],
        ((m['slide_seconds'] as num?)?.toInt() ?? 4).clamp(2, 30),
      ));
    }
    return out;
  }

  Future<void> _load() async {
    final now = DateTime.now().toUtc();
    try {
      final rows = await Supabase.instance.client
          .from('announcements')
          .select()
          .eq('tenant_id', TenantContext.id)
          .lte('starts_at', now.toIso8601String())
          .order('created_at', ascending: false)
          .limit(100).timeout(const Duration(seconds: 20));
      final out = _map(rows, now);
      final stamp = DateTime.now().toIso8601String();
      await DiskCache.save(_cacheName, [
        for (final m in rows)
          {...Map<String, dynamic>.from(m as Map), '_saved_at': stamp},
      ]);
      if (mounted) {
        setState(() {
          _items = out;
          _failed = false;
          _savedAt = null;
        });
      }
    } catch (_) {
      // No signal: the announcements we last saw still stand, with the time
      // they were read.
      final saved = await DiskCache.load(_cacheName);
      final out = _map(saved, now);
      final stamp = saved.isEmpty
          ? null
          : DateTime.tryParse('${saved.first['_saved_at'] ?? ''}')?.toLocal();
      if (mounted) {
        setState(() {
          _items = out;
          _failed = out.isEmpty;
          _savedAt = out.isEmpty ? null : stamp;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      MaintenanceGate(pageKey: 'announcements', child: Builder(builder: _mtBuild));

  Widget _mtBuild(BuildContext context) {
    final s = S.of(context);
    final fmt = DateFormat('d MMM y', s.locale.languageCode);
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('ann_title'))),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: items.isEmpty
                  ? ListView(children: [
                      const SizedBox(height: 120),
                      Center(
                          child: Text(
                              s.t(_failed ? 'generic_error' : 'ann_empty'))),
                      if (_failed)
                        Center(
                          child: TextButton(
                              onPressed: _load, child: Text(s.t('retry'))),
                        ),
                    ])
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
                      itemCount: items.length + (_savedAt == null ? 0 : 1),
                      itemBuilder: (context, i) {
                        if (_savedAt != null && i == 0) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            child: Text(
                              s.t('ann_saved').replaceAll(
                                  '{d}',
                                  DateFormat('d MMM y, HH:mm',
                                          s.locale.languageCode)
                                      .format(_savedAt!)),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          );
                        }
                        final a = items[_savedAt == null ? i : i - 1];
                        return Card(
                          child: ListTile(
                            leading: const CircleAvatar(
                                child: Icon(Icons.campaign_outlined)),
                            title: Text(a.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                                '${fmt.format(a.at)}\n${a.body}',
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis),
                            isThreeLine: true,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => _AnnDetail(a: a)),
                            ),
                          ),
                        );
                      },
                    ),
            ),
    );
  }
}

class _AnnDetail extends StatelessWidget {
  const _AnnDetail({required this.a});

  final _Ann a;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final fmt = DateFormat('d MMMM y, h:mm a', s.locale.languageCode);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('ann_title'))),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
        children: [
          if (a.images.isNotEmpty) ...[
            ImageCarousel(
                urls: a.images, interval: Duration(seconds: a.slideSeconds)),
            const SizedBox(height: 16),
          ],
          Text(a.title,
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text(fmt.format(a.at), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          SelectableText(a.body, style: Theme.of(context).textTheme.bodyLarge),
        ],
      ),
    );
  }
}
