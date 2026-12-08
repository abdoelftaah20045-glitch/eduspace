import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../exams/data/exam_models.dart';
import 'data/admin_exams_repo.dart';

/// Admin: every question bank in the tenant, how many questions each one holds,
/// a way to create a bank, and a read-only look inside. Banks already feed the
/// exam builder and the student practice screen; this is the missing hub that
/// lets an admin make one without going through an exam first.
class AdminQbankScreen extends StatefulWidget {
  const AdminQbankScreen({super.key});

  @override
  State<AdminQbankScreen> createState() => _AdminQbankScreenState();
}

class _AdminQbankScreenState extends State<AdminQbankScreen> {
  List<Map<String, dynamic>>? _banks;
  Map<String, int> _counts = const {};
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final banks = await AdminExamsRepository.fetchBanks();
      final counts = await AdminExamsRepository.bankQuestionCounts();
      if (!mounted) return;
      setState(() {
        _banks = banks;
        _counts = counts;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) return;
      // Keep whatever we already had; say the load failed instead of showing
      // an empty list that looks like "no banks".
      setState(() {
        _banks ??= const [];
        _failed = true;
      });
    }
  }

  Future<void> _create() async {
    final s = S.of(context);
    final nameCtl = TextEditingController();
    final descCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('qb_new')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: nameCtl,
            decoration: InputDecoration(labelText: s.t('qb_name')),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: descCtl,
            decoration: InputDecoration(labelText: s.t('description')),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('save'))),
        ],
      ),
    );
    final name = nameCtl.text.trim();
    final desc = descCtl.text.trim();
    if (ok != true || name.isEmpty) return;
    try {
      await AdminExamsRepository.createBank(name, desc);
      await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final banks = _banks;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('dz_question_banks'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: Text(s.t('qb_new')),
      ),
      body: banks == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                children: [
                  if (_failed)
                    ListTile(
                      leading: const Icon(Icons.error_outline),
                      title: Text(s.t('generic_error')),
                      trailing: TextButton(
                          onPressed: _load, child: Text(s.t('retry'))),
                    ),
                  if (banks.isEmpty && !_failed)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(child: Text(s.t('qb_none'))),
                    ),
                  for (final b in banks)
                    ListTile(
                      title: Text((b['name'] ?? '').toString()),
                      subtitle: Text(_subtitle(s, b)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => BankQuestionsScreen(
                            bankId: (b['id'] ?? '').toString(),
                            bankName: (b['name'] ?? '').toString(),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  String _subtitle(S s, Map<String, dynamic> bank) {
    final desc = (bank['description'] ?? '').toString().trim();
    final n = _counts[(bank['id'] ?? '').toString()] ?? 0;
    final count = '$n ${s.t('questions_label')}';
    return desc.isEmpty ? count : '$desc · $count';
  }
}

/// One bank's questions, read-only. Editing a question still happens in the
/// exam builder, which already knows how to attach it to an exam.
class BankQuestionsScreen extends StatefulWidget {
  const BankQuestionsScreen(
      {super.key, required this.bankId, required this.bankName});

  final String bankId;
  final String bankName;

  @override
  State<BankQuestionsScreen> createState() => _BankQuestionsScreenState();
}

class _BankQuestionsScreenState extends State<BankQuestionsScreen> {
  List<ExamQuestion>? _items;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final qs = await AdminExamsRepository.fetchBankQuestions(
          bankId: widget.bankId);
      if (!mounted) return;
      setState(() {
        _items = qs;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _items ??= const [];
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: Text(widget.bankName)),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                children: [
                  if (_failed)
                    ListTile(
                      leading: const Icon(Icons.error_outline),
                      title: Text(s.t('generic_error')),
                      trailing: TextButton(
                          onPressed: _load, child: Text(s.t('retry'))),
                    ),
                  if (items.isEmpty && !_failed)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(child: Text(s.t('qb_no_questions'))),
                    ),
                  for (final q in items)
                    ListTile(
                      title: Text(q.body,
                          maxLines: 3, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${q.type} · ${q.points}'),
                    ),
                ],
              ),
            ),
    );
  }
}
