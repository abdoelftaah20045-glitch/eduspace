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

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final ar = s.locale.languageCode == 'ar';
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
              tooltip: ar ? 'تحديث' : 'Refresh',
              onPressed: () => setState(() {}),
              icon: const Icon(Icons.refresh)),
          TextButton(
              onPressed: () {
                NetStats.reset();
                setState(() {});
              },
              child: Text(ar ? 'تصفير' : 'Reset')),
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
                  Text('${ar ? 'منذ التصفير' : 'Since reset'}: ${secs}s'),
                  const SizedBox(height: 6),
                  Text(
                      '${ar ? 'الطلبات' : 'Requests'}: $n    MB: ${_mb(b)}    '
                      '${ar ? 'متوسط' : 'Avg'} ms: ${n == 0 ? 0 : (ms / n).round()}',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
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
                  child: Text(ar
                      ? 'لا توجد طلبات منذ التصفير'
                      : 'No requests since reset')),
            ),
        ],
      ),
    );
  }
}
