import '../../core/net_stats.dart';
import '../../core/scoped_cache.dart';
import '../../core/maintenance.dart';
import 'package:flutter/material.dart';
import '../../core/pressable.dart';

import '../../core/cached_avatar.dart';
import '../../core/l10n.dart';
import '../../core/search_norm.dart';
import '../../core/widgets.dart';
import 'data/exam_models.dart';
import 'data/exams_repo.dart';
import 'exam_instructions_screen.dart';
import 'exam_review_screen.dart';

/// Exams tab: published exams with attempt state.
class ExamsScreen extends StatefulWidget {
  const ExamsScreen({super.key});

  @override
  State<ExamsScreen> createState() => _ExamsScreenState();
}

class _ExamsScreenState extends State<ExamsScreen> {
  static final _cache = ScopedCache<List<Exam>>();
  List<Exam>? _exams = _cache.get();
  String? _error;
  final _search = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// The exams the search box keeps: title or description, with the same
  /// letter-variant and cross-language matching as the rest of the app.
  List<Exam> _filtered(List<Exam> items) {
    if (_q.trim().isEmpty) return items;
    final cross = crossLangQueries(_q);
    return [
      for (final e in items)
        if (matchesSearch(_q, [e.title, e.description]) ||
            (cross.length > 1 &&
                cross.any(normSearch('${e.title} ${e.description}').contains)))
          e
    ];
  }

  @override
  void initState() {
    super.initState();
    // The device copy first: the tab shows the last known exams straight
    // away, then the live list replaces them.
    if (_exams == null) {
      ExamsRepository.savedExams().then((saved) {
        if (!mounted || _exams != null || saved.isEmpty) return;
        setState(() {
          _exams = [
            ...saved.where((e) => e.isFinal),
            ...saved.where((e) => !e.isFinal),
          ];
        });
      }).catchError((_) {});
    }
    if (!_cache.fresh(const Duration(minutes: 5))) _load();
  }

  Future<void> _load() => NetStats.scope('exams', _loadZ);

  Future<void> _loadZ() async {
    try {
      final exams = await ExamsRepository.fetchExams();
      if (!mounted) return;
_cache.set([...exams.where((e) => e.isFinal), ...exams.where((e) => !e.isFinal)]);
            setState(() {
        _exams = [...exams.where((e) => e.isFinal), ...exams.where((e) => !e.isFinal)];
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'load');
    }
  }

  @override
  Widget build(BuildContext context) =>
      MaintenanceGate(pageKey: 'exams', child: Builder(builder: _mtBuild));

  Widget _list(S s, List<Exam> items) => items.isEmpty
      ? Center(
          child: Text(
              _q.trim().isEmpty ? s.t('no_exams') : s.t('lib_no_results')))
      : RefreshIndicator(
          onRefresh: _load,
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
            itemCount: items.length,
            itemBuilder: (context, i) => FadeSlideIn(
              delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
              child: _ExamCard(exam: items[i], onDone: _load),
            ),
          ),
        );

  Widget _mtBuild(BuildContext context) {
    final s = S.of(context);
    final exams = _exams;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('tab_exams'))),
      body: _error != null && (exams == null || exams.isEmpty)
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(s.t('generic_error')),
                const SizedBox(height: 8),
                TextButton(onPressed: _load, child: Text(s.t('retry'))),
              ]),
            )
          : exams == null
              ? const Center(child: CircularProgressIndicator())
              : Column(children: [
                  if (_error != null && exams.isNotEmpty)
                    SavedCopyBar(onRetry: _load),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: TextField(
                      controller: _search,
                      onChanged: (v) => setState(() => _q = v),
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        isDense: true,
                        hintText: s.t('exams_search'),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  Expanded(child: _list(s, _filtered(exams))),
                ]),
    );
  }
}

class _ExamCard extends StatelessWidget {
  const _ExamCard({required this.exam, required this.onDone});

  final Exam exam;
  final Future<void> Function() onDone;

  Widget _chip({required IconData icon, required String label}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.transparent,
        border: Border.all(color: const Color(0xFFDADCE0)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: const Color(0xFF5F6368)),
          const SizedBox(width: 4),
          Text(label,
              style: const TextStyle(
                  fontSize: 12, color: Color(0xFF5F6368))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final canStart = exam.isOpen && !exam.attemptsExhausted;
    return PressScale(child: Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(
          side: BorderSide(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (exam.imageUrl != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: AspectRatio(
                  aspectRatio: 16 / 7,
                  child: CachedImage(exam.imageUrl!, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: canStart
                        ? theme.colorScheme.primary
                        : Colors.grey.shade500,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.quiz_outlined,
                      color: Colors.white, size: 26),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (exam.isFinal)
                        Text(s.t('exam_big'),
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: theme.colorScheme.primary)),
                      Text(
                        exam.title,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      if (exam.description.isNotEmpty)
                        Text(
                          exam.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (exam.durationMinutes != null)
                  _chip(
                      icon: Icons.timer_outlined,
                      label:
                          '${exam.durationMinutes} ${s.t('minutes')}'),
                _chip(
                    icon: Icons.replay,
                    label:
                        '${exam.attemptCount}/${exam.maxAttempts} ${s.t('attempts')}'),
                if (exam.bestScore != null)
                  _chip(
                      icon: Icons.star_outline,
                      label:
                          '${exam.bestScore!.toStringAsFixed(1)}/${(exam.bestMaxScore ?? 0).toStringAsFixed(1)}'),
              ],
            ),
            const SizedBox(height: 12),
            if (exam.attemptCount > 0 && exam.showAnswers)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6)),
                  ),
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: Text(s.t('review_answers')),
                  onPressed: () {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => ExamReviewScreen(exam: exam)));
                  },
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6)),
                ),
                onPressed: canStart
                    ? () {
                        Navigator.of(context)
                            .push(MaterialPageRoute(
                                builder: (_) => ExamInstructionsScreen(
                                    exam: exam)))
                            .then((_) => onDone());
                      }
                    : null,
                child: Text(
                  !exam.isOpen
                      ? s.t('exam_closed')
                      : exam.hasOpenAttempt
                          ? s.t('resume_exam')
                          : exam.attemptsExhausted
                              ? s.t('attempts_used')
                              : s.t('start_exam'),
                ),
              ),
            ),
          ],
        ),
      ),
    ));
  }
}

