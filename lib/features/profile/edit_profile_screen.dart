import '../../core/profile_cache.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/profile_required.dart';

/// All profile fields from doc section 8. Everything except the name is
/// optional; empty optional fields are stored as null.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _country = TextEditingController();
  final _governorate = TextEditingController();
  final _institution = TextEditingController();
  final _faculty = TextEditingController();
  final _specialization = TextEditingController();
  final _stage = TextEditingController();
  final _level = TextEditingController();
  final _group = TextEditingController();
  final _bio = TextEditingController();
  final _interests = TextEditingController();
  DateTime? _birthDate;
  /// Required fields the last save found empty, so the form can point at them.
  Set<String> _missing = const {};
  bool _busy = false;
  /// The interests write is optional (its column needs SQL part 25). When it
  /// fails for any reason other than a missing column, the save says so
  /// instead of reporting a clean save over data that was dropped.
  bool _interestsFailed = false;

  SupabaseClient get _c => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _country.dispose();
    _governorate.dispose();
    _institution.dispose();
    _faculty.dispose();
    _specialization.dispose();
    _stage.dispose();
    _level.dispose();
    _group.dispose();
    _bio.dispose();
    _interests.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final uid = _c.auth.currentUser!.id;
    final row = await _c
        .from('profiles')
        .select()
        .eq('id', uid)
        .maybeSingle();
    if (row != null && mounted) {
      _name.text = row['full_name'] as String? ?? '';
      _phone.text = row['phone'] as String? ?? '';
      _country.text = row['country'] as String? ?? '';
      _governorate.text = row['governorate'] as String? ?? '';
      _institution.text = row['institution'] as String? ?? '';
      _faculty.text = row['faculty'] as String? ?? '';
      _specialization.text = row['specialization'] as String? ?? '';
      _stage.text = row['stage'] as String? ?? '';
      _level.text = row['level'] as String? ?? '';
      _group.text = row['group_name'] as String? ?? '';
      _bio.text = row['bio'] as String? ?? '';
      _interests.text = ((row['interests'] as List?) ?? const []).join(', ');
      _birthDate = row['birth_date'] != null
          ? DateTime.tryParse(row['birth_date'] as String)
          : null;
      setState(() {});
    }
  }

  /// Chip picker over a free-text column. The saved value always shows as the
  /// selected chip (even when it is not one of the options) and only changes
  /// when a chip is tapped; tapping the selected chip again keeps it.
  Widget _chips(String label, TextEditingController c, List<String> keys) {
    final s = S.of(context);
    final cur = c.text.trim();
    final opts = [for (final k in keys) s.t(k)];
    final all = [if (cur.isNotEmpty && !opts.contains(cur)) cur, ...opts];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final o in all)
              ChoiceChip(
                label: Text(o),
                selected: o == cur,
                onSelected: (_) => setState(() => c.text = o),
              ),
          ],
        ),
      ],
    );
  }

  String? _opt(TextEditingController c) =>
      c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    final sm = ScaffoldMessenger.of(context);
    try {
      final required = await ProfileRequired.required();
      final missing = ProfileRequired.missing(required, {
        'phone': _phone.text,
        'birth_date': _birthDate == null ? '' : 'set',
        'country': _country.text,
        'governorate': _governorate.text,
        'institution': _institution.text,
        'specialization': _specialization.text,
      });
      if (!mounted) return;
      if (missing.isNotEmpty) {
        // Name the fields: a bare "fill the required fields" leaves the user
        // guessing on a form this long.
        final s = S.of(context);
        final names = [
          for (final f in missing) s.t(ProfileRequired.labelKey(f))
        ].join(', ');
        if (mounted) setState(() => _missing = missing.toSet());
        sm.showSnackBar(SnackBar(
            content: Text('${s.t('profile_required_missing')}: $names')));
        return;
      }
      if (_missing.isNotEmpty && mounted) setState(() => _missing = const {});
    } catch (_) {}
    setState(() => _busy = true);
    ProfileCache.clear();
    try {
      final uid = _c.auth.currentUser!.id;
      final tags = [
        for (final x in _interests.text.split(RegExp(r'[,،]')))
          if (x.trim().isNotEmpty) x.trim()
      ];
      if (tags.isNotEmpty) {
        // Needs SQL part 25. A database without the column is expected and
        // stays quiet; any other refusal means the interests were dropped, and
        // the save reports it rather than showing a clean "saved".
        try {
          final got = await _c
              .from('profiles')
              .update({'interests': tags})
              .eq('id', uid)
              .select('id');
          if ((got as List).isEmpty) _interestsFailed = true;
        } on PostgrestException catch (e) {
          final noColumn = e.code == 'PGRST204' || e.code == '42703';
          if (!noColumn) _interestsFailed = true;
        } catch (_) {
          _interestsFailed = true;
        }
      }
      final saved = await _c.from('profiles').update({
        'full_name': _name.text.trim(),
        'phone': _opt(_phone),
        'country': _opt(_country),
        'governorate': _opt(_governorate),
        'institution': _opt(_institution),
        'faculty': _opt(_faculty),
        'specialization': _opt(_specialization),
        'stage': _opt(_stage),
        'level': _opt(_level),
        'group_name': _opt(_group),
        'bio': _opt(_bio),
        'birth_date': _birthDate == null
            ? null
            : DateFormat('yyyy-MM-dd').format(_birthDate!),
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', uid).select('id');
      if ((saved as List).isEmpty) {
        throw Exception('profile row not updated');
      }
      ProfileCache.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(S.of(context)
                  .t(_interestsFailed ? 'pf_interests_failed' : 'saved_ok'))),
        );
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).t('generic_error'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('edit_profile'))),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
        children: [
          TextField(
            controller: _name,
            decoration: InputDecoration(labelText: s.t('full_name')),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: s.t('phone_label'),
              errorText: _missing.contains('phone')
                  ? s.t('field_required')
                  : null,
            ),
          ),
          const SizedBox(height: 16),
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () async {
              final now = DateTime.now();
              final d = await showDatePicker(
                context: context,
                initialDate: _birthDate ?? DateTime(now.year - 18),
                firstDate: DateTime(now.year - 100),
                lastDate: now,
              );
              if (d != null) setState(() => _birthDate = d);
            },
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: s.t('birth_date'),
                errorText: _missing.contains('birth_date')
                    ? s.t('field_required')
                    : null,
                suffixIcon: _birthDate != null
                    ? IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _birthDate = null),
                      )
                    : const Icon(Icons.calendar_today_outlined),
              ),
              child: Text(
                _birthDate == null
                    ? s.t('not_set')
                    : DateFormat('d MMM y', s.locale.languageCode)
                        .format(_birthDate!),
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _country,
            decoration: InputDecoration(
              labelText: s.t('country'),
              errorText: _missing.contains('country')
                  ? s.t('field_required')
                  : null,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _governorate,
            decoration: InputDecoration(
              labelText: s.t('governorate'),
              errorText: _missing.contains('governorate')
                  ? s.t('field_required')
                  : null,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _institution,
            decoration: InputDecoration(
              labelText: s.t('institution'),
              errorText: _missing.contains('institution')
                  ? s.t('field_required')
                  : null,
            ),
          ),
          const SizedBox(height: 16),
          _chips(s.t('stage_label'), _stage, const [
            'pf_stage_primary',
            'pf_stage_prep',
            'pf_stage_secondary',
            'pf_stage_university',
            'pf_stage_postgrad',
          ]),
          const SizedBox(height: 16),
          _chips(s.t('level_label'), _level, const [
            'pf_level_undergrad',
            'pf_level_master',
            'pf_level_doctoral',
            'pf_level_cert',
          ]),
          const SizedBox(height: 16),
          TextField(
            controller: _specialization,
            decoration: InputDecoration(
              labelText: s.t('specialization'),
              errorText: _missing.contains('specialization')
                  ? s.t('field_required')
                  : null,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _bio,
            maxLines: 3,
            decoration: InputDecoration(labelText: s.t('bio')),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _interests,
            decoration: InputDecoration(labelText: s.t('pf_interests_hint')),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(s.t('save')),
          ),
        ],
      ),
    );
  }
}
