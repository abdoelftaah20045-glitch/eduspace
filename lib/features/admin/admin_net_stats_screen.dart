import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/net_stats.dart';

/// Admin: how many requests, how many MB and how slow, per kind of request,
/// since the last reset. Open a screen in the app, come back here and read
/// what it cost.
class AdminNetStatsScreen extends StatefulWidget {
  const AdminNetStatsScreen({super.key});

  @override
  State<AdminNetStatsScreen> createState() => _AdminNetStatsScreenState();
}

class _AdminNetStatsScreenState extends State<AdminNetStatsScreen> {
  String _mb(int x) => (x / 1048576).toStringAsFixed(2);

  /// The screen's own load time, which the request figures cannot show.
  String _wallLine(S s, String screen) {
    final w = NetStats.wall(screen);
    if (w.$3 == 0) return '';
    return '   ${s.t('ns_wall')}: ${w.$1} ms (${w.$2} ms x${w.$3})';
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final rows = NetStats.snapshot();
    var n = 0, b = 0, ms = 0;
    for (final r in rows) {
      n += r.$2;
      b += r.$3;
      ms += r.$4;
    }
    final secs = DateTime.now().difference(NetStats.since).inSeconds;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('admin_netstats')),
        actions: [
          IconButton(
              tooltip: S.of(context).t('ns_refresh'),
              onPressed: () => setState(() {}),
              icon: const Icon(Icons.refresh)),
          TextButton(
              onPressed: () {
                NetStats.reset();
                setState(() {});
              },
              child: Text(S.of(context).t('ns_reset'))),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 48),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${S.of(context).t('ns_since')}: ${secs}s'),
                  const SizedBox(height: 6),
                  Text(
                      '${S.of(context).t('ns_requests')}: $n    MB: ${_mb(b)}    '
                      '${S.of(context).t('ns_avg')} ms: ${n == 0 ? 0 : (ms / n).round()}',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (NetStats.screens().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
              child: Text(S.of(context).t('ns_by_screen'),
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w800)),
            ),
          for (final sc in NetStats.screens())
            Card(
              child: ExpansionTile(
                title: Text(sc.$1),
                subtitle: Text(
                    'x${sc.$2}   ${_mb(sc.$3)} MB   ${sc.$2 == 0 ? 0 : (sc.$4 / sc.$2).round()} ms'
                    '${_wallLine(s, sc.$1)}'),
                children: [
                  for (final k in sc.$5)
                    ListTile(
                      dense: true,
                      title: Text(k.$1),
                      subtitle: Text(
                          'x${k.$2}   ${_mb(k.$3)} MB   ${k.$2 == 0 ? 0 : (k.$4 / k.$2).round()} ms'),
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
            child: Text(S.of(context).t('ns_by_kind'),
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w800)),
          ),
          for (final r in rows)
            Card(
              child: ListTile(
                dense: true,
                title: Text(r.$1),
                subtitle: Text(
                    'x${r.$2}   ${_mb(r.$3)} MB   ${(r.$4 / r.$2).round()} ms'),
              ),
            ),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                  child: Text(S.of(context).t('ns_none'))),
            ),
        ],
      ),
    );
  }
}
