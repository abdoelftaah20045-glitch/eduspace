import 'package:flutter/material.dart';

import '../../core/daily_fact.dart';
import '../../core/l10n.dart';

/// Home: the admin's fact of the day, in the same card shape as the plan and
/// quote blocks. Shows nothing when the admin hid the block, when no fact has
/// been written, or while the setting cannot be read.
class HomeFact extends StatefulWidget {
  const HomeFact({super.key});

  @override
  State<HomeFact> createState() => _HomeFactState();
}

class _HomeFactState extends State<HomeFact> {
  DailyFact? _fact;
  String _code = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final code = S.of(context).locale.languageCode;
    if (code != _code) {
      _code = code;
      _load();
    }
  }

  Future<void> _load() async {
    final r = await DailyFacts.load();
    if (!mounted) return;
    setState(() {
      _fact = r.visible ? DailyFacts.forDay(r.items, DateTime.now()) : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final f = _fact;
    if (f == null) return const SizedBox.shrink();
    final s = S.of(context);
    final text = f.forLanguage(_code);
    if (text.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            gradient: LinearGradient(
                colors: [scheme.primary, scheme.primary.withValues(alpha: .75)]),
            borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Icon(Icons.lightbulb_outline, color: scheme.onPrimary),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(s.t('home_fact_label'),
                    style: TextStyle(
                        color: scheme.onPrimary.withValues(alpha: .85),
                        fontSize: 12,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(text,
                    style: TextStyle(
                        color: scheme.onPrimary,
                        fontWeight: FontWeight.w700,
                        height: 1.4)),
              ])),
        ]),
      ),
      const SizedBox(height: 24),
    ]);
  }
}
