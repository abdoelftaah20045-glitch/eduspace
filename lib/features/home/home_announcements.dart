import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/net_stats.dart';
import '../../core/tenant.dart';
import '../notifications/announcements_screen.dart';

/// Latest announcements on Home, newest first. It reads the same
/// `announcements` table the announcements page reads (same tenant filter,
/// same start/end window), so the two always agree and no SQL is needed.
typedef HomeAnnouncementsLoader = Future<List<Map<String, dynamic>>> Function();

class HomeAnnouncements extends StatefulWidget {
  const HomeAnnouncements({super.key, this.loader});

  /// Tests pass a loader. The app leaves it null and reads the database.
  final HomeAnnouncementsLoader? loader;

  @override
  State<HomeAnnouncements> createState() => _HomeAnnouncementsState();
}

class _HomeAnnouncementsState extends State<HomeAnnouncements> {
  List<Map<String, dynamic>> _items = const [];
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => NetStats.scope('home_announcements', _loadZ);

  Future<void> _loadZ() async {
    // This section fails alone: a read error stops here, the section shows
    // nothing, and the rest of the home still renders.
    final now = DateTime.now().toUtc();
    var out = <Map<String, dynamic>>[];
    try {
      final rows =
          widget.loader != null ? await widget.loader!() : await _loadLive(now);
      for (final r in rows) {
        final m = Map<String, dynamic>.from(r);
        final ends = DateTime.tryParse('${m['ends_at'] ?? ''}');
        if (ends != null && ends.isBefore(now)) continue;
        out.add(m);
        if (out.length == 3) break;
      }
    } catch (_) {}
    _items = out;
    if (mounted) setState(() => _ready = true);
  }

  Future<List<Map<String, dynamic>>> _loadLive(DateTime now) async {
    final rows = await Supabase.instance.client
        .from('announcements')
        .select()
        .eq('tenant_id', TenantContext.id)
        .lte('starts_at', now.toIso8601String())
        .order('created_at', ascending: false)
        .limit(20);
    return [for (final r in rows) Map<String, dynamic>.from(r as Map)];
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready || _items.isEmpty) return const SizedBox.shrink();
    final s = S.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fmt = DateFormat('d MMM', s.locale.languageCode);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s.t('pref_announcements'),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        for (final m in _items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const AnnouncementsScreen())),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(children: [
                  Icon(Icons.campaign_outlined,
                      size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${m['title'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w700)),
                          if ('${m['body'] ?? ''}'.trim().isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text('${m['body']}'.trim(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 12,
                                    color: scheme.onSurfaceVariant)),
                          ],
                          if (DateTime.tryParse(
                                  '${m['created_at'] ?? ''}') !=
                              null) ...[
                            const SizedBox(height: 4),
                            Text(
                              fmt.format(DateTime.tryParse(
                                      '${m['created_at']}')!
                                  .toLocal()),
                              style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ]),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}
