import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/l10n.dart';
import 'data/admin_exams_repo.dart';
import 'data/admin_repo.dart';
import 'exam_questions_screen.dart';
import '../tenancy/limit_messages.dart';

/// Admin: create or edit an exam's settings.
class ExamEditScreen extends StatefulWidget {
  const ExamEditScreen({super.key, this.exam});

  final Map<String, dynamic>? exam;

  @override
  State<ExamEditScreen> createState() => _ExamEditScreenState();
}

class _ExamEditScreenState extends State<ExamEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _title =
      TextEditingController(text: widget.exam?['title'] as String? ?? '');
  late final _description = TextEditingController(
      text: widget.exam?['description'] as String? ?? '');
  late final _duration = TextEditingController(
      text: (widget.exam?['duration_minutes'] as num?)?.toString() ?? '');
  late final _passGrade = TextEditingController(
      text: ((widget.exam?['pass_grade'] as num?)?.toDouble() ?? 0)
          .toStringAsFixed(0));
  late final _maxAttempts = TextEditingController(
      text: ((widget.exam?['max_attempts'] as num?)?.toInt() ?? 1).toString());
  late final _image = TextEditingController(text: widget.exam?['image_url'] as String? ?? '');
  late final _certPct = TextEditingController(
      text: ((widget.exam?['certificate_percent'] as num?)?.toDouble() ?? 60).toStringAsFixed(0));
  late bool _isFinal = widget.exam?['is_final'] as bool? ?? false;
  late bool _certOn = widget.exam?['certificate_enabled'] as bool? ?? false;
  String? _courseId;
  late String _status = widget.exam?['status'] as String? ?? 'draft';
  late bool _shuffle = widget.exam?['shuffle_questions'] as bool? ?? false;
  late bool _showAnswers = widget.exam?['show_answers'] as bool? ?? true;
  DateTime? _availableFrom;
  DateTime? _availableUntil;
  List<Map<String, dynamic>> _courses = const [];
  bool _saving = false;

  static const _statuses = ['draft', 'published', 'closed'];

  @override
  void initState() {
    super.initState();
    _courseId = widget.exam?['course_id'] as String?;
    // The pickers below show the phone's own time, and the save sends UTC, so
    // an admin who sets a deadline at 14:00 gets one that closes at 14:00.
    _availableFrom = widget.exam?['available_from'] != null
        ? DateTime.tryParse(widget.exam!['available_from'] as String)?.toLocal()
        : null;
    _availableUntil = widget.exam?['available_until'] != null
        ? DateTime.tryParse(widget.exam!['available_until'] as String)?.toLocal()
        : null;
    AdminRepository.fetchAllCourses().then((rows) {
      if (mounted) setState(() => _courses = rows);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _duration.dispose();
    _passGrade.dispose();
    _maxAttempts.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickDateTime(DateTime? initial) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: initial ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial ?? now),
    );
    if (time == null) return DateTime(date.year, date.month, date.day);
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final values = <String, dynamic>{
      'title': _title.text.trim(),
      'description': _description.text.trim(),
      'course_id': _courseId,
      'duration_minutes': int.tryParse(_duration.text.trim()),
      'pass_grade': double.tryParse(_passGrade.text.trim()) ?? 0,
      'max_attempts': int.tryParse(_maxAttempts.text.trim()) ?? 1,
      'shuffle_questions': _shuffle,
      'status': _status,
      'available_from': _availableFrom?.toUtc().toIso8601String(),
      'available_until': _availableUntil?.toUtc().toIso8601String(),
    };
    // New columns (part47): only sent when they exist or are used, so saving
    // still works before the SQL has been run.
    final hasCols = widget.exam?.containsKey('image_url') ?? false;
    if (hasCols || _image.text.trim().isNotEmpty) {
      values['image_url'] = _image.text.trim().isEmpty ? null : _image.text.trim();
    }
    // Big/final exam flag (part50): only sent once the column exists or is used.
    if ((widget.exam?.containsKey('is_final') ?? false) || _isFinal) {
      values['is_final'] = _isFinal;
    }
    // Answer review switch: sent only once the column exists or the admin
    // turned it off, so saving works before that SQL runs.
    if ((widget.exam?.containsKey('show_answers') ?? false) || !_showAnswers) {
      values['show_answers'] = _showAnswers;
    }
    if (hasCols || _certOn) {
      values['certificate_enabled'] = _certOn;
      values['certificate_percent'] = double.tryParse(_certPct.text.trim()) ?? 60;
    }
    try {
      if (widget.exam == null) {
        final newId = await AdminExamsRepository.createExam(values);
        if (!mounted) return;
        // Go straight to adding the questions of the new exam.
        await Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => ExamQuestionsScreen(
              examId: newId, examTitle: _title.text.trim()),
        ));
        return;
      } else {
        await AdminExamsRepository.updateExam(
            widget.exam!['id'] as String, values);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(limitOrGeneric(context, e))));
    }
  }

  Widget _dateRow({
    required String label,
    required DateTime? value,
    required VoidCallback onPick,
    required VoidCallback onClear,
  }) {
    final s = S.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            '$label: ${value == null ? s.t('not_set') : DateFormat('d MMM y, h:mm a', s.locale.languageCode).format(value)}',
          ),
        ),
        TextButton(onPressed: onPick, child: Text(s.t('pick_date'))),
        if (value != null)
          IconButton(
            tooltip: s.t('clear'),
            icon: const Icon(Icons.close),
            onPressed: onClear,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
            widget.exam == null ? s.t('new_exam') : s.t('edit_exam')),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
          children: [
            TextFormField(
              controller: _title,
              decoration: InputDecoration(labelText: s.t('exam_title')),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? s.t('required_field')
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _description,
              decoration: InputDecoration(labelText: s.t('exam_description')),
              maxLines: 3,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              initialValue: _courseId,
              decoration:
                  InputDecoration(labelText: s.t('linked_course_optional')),
              items: [
                DropdownMenuItem<String?>(
                    value: null, child: Text(s.t('no_course'))),
                ..._courses.map((c) => DropdownMenuItem<String?>(
                      value: c['id'] as String,
                      child: Text((c['title'] as String?) ?? '',
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    )),
              ],
              onChanged: (v) => setState(() => _courseId = v),
            ),
            const SizedBox(height: 12),
            // One per line: in Arabic the three labels are longer than a third
            // of the width, and side by side they were clipped and overlapping.
            TextFormField(
              controller: _duration,
              decoration: InputDecoration(labelText: s.t('duration_minutes')),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _passGrade,
              decoration: InputDecoration(labelText: s.t('pass_grade')),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _maxAttempts,
              decoration: InputDecoration(labelText: s.t('max_attempts')),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _status,
              decoration: InputDecoration(labelText: s.t('status_label')),
              items: _statuses
                  .map((st) => DropdownMenuItem(
                      value: st, child: Text(s.t('status_$st'))))
                  .toList(),
              onChanged: (v) => setState(() => _status = v ?? 'draft'),
            ),
            TextFormField(
              controller: _image,
              decoration: InputDecoration(labelText: s.t('ee_image')),
              keyboardType: TextInputType.url,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.t('ee_final')),
              subtitle: Text(s.t('ee_final_sub')),
              value: _isFinal,
              onChanged: (v) => setState(() => _isFinal = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.t('ee_cert')),
              value: _certOn,
              onChanged: (v) => setState(() => _certOn = v),
            ),
            if (_certOn)
              TextFormField(
                controller: _certPct,
                decoration: InputDecoration(labelText: s.t('ee_cert_pct')),
                keyboardType: TextInputType.number,
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.t('shuffle_questions')),
              value: _shuffle,
              onChanged: (v) => setState(() => _shuffle = v),
            ),
            if (widget.exam?.containsKey('show_answers') ?? false)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.t('exam_allow_answers')),
                value: _showAnswers,
                onChanged: (v) => setState(() => _showAnswers = v),
              ),
            const SizedBox(height: 8),
            _dateRow(
              label: s.t('available_from'),
              value: _availableFrom,
              onPick: () async {
                final d = await _pickDateTime(_availableFrom);
                if (d != null) setState(() => _availableFrom = d);
              },
              onClear: () => setState(() => _availableFrom = null),
            ),
            _dateRow(
              label: s.t('available_until'),
              value: _availableUntil,
              onPick: () async {
                final d = await _pickDateTime(_availableUntil);
                if (d != null) setState(() => _availableUntil = d);
              },
              onClear: () => setState(() => _availableUntil = null),
            ),
            const SizedBox(height: 24),
            if (widget.exam != null)
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ExamQuestionsScreen(
                    examId: widget.exam!['id'] as String,
                    examTitle: (widget.exam!['title'] as String?) ?? '',
                  ),
                )),
                icon: const Icon(Icons.quiz_outlined),
                label: Text(s.t('exam_questions_manage')),
              )
            else
              Text(s.t('exam_save_first_hint'),
                  style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(s.t('save')),
            ),
          ],
        ),
      ),
    );
  }
}
