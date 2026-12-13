import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'data/admin_repo.dart';

import '../../core/l10n.dart';
import '../../core/paid_courses.dart';
import 'data/admin_tools_repo.dart';

/// Organization settings (A32): display name, welcome message and
/// registration policy, stored per tenant in tenant_settings.
class AdminOrgSettingsScreen extends StatefulWidget {
  const AdminOrgSettingsScreen({super.key});

  @override
  State<AdminOrgSettingsScreen> createState() =>
      _AdminOrgSettingsScreenState();
}

class _AdminOrgSettingsScreenState extends State<AdminOrgSettingsScreen> {
  final _name = TextEditingController();
  final _welcome = TextEditingController();
  String _logo = '';
  bool _uploadingLogo = false;
  String _policy = 'manual';
  bool _loading = true;
  bool _paid = false;
  bool _protect = true;
  bool _saving = false;
  Set<String> _req = <String>{};
  static const _reqFields = [
    'phone', 'birth_date', 'country', 'governorate', 'institution',
    'specialization'
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _welcome.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final all = await AdminToolsRepository.fetchSettings();
      final b = (all['branding'] as Map?) ?? const {};
      final reg = (all['registration'] as Map?) ?? const {};
      _name.text = (b['display_name'] as String?) ?? '';
      _welcome.text = (b['welcome'] as String?) ?? '';
      _logo = (b['logo_url'] as String?) ?? '';
      _policy = (reg['policy'] as String?) ?? 'manual';
      _paid = ((all['paid_courses'] as Map?)?['enabled']) == true;
      _req = {
        for (final x in ((all['profile_required'] as Map?)?['fields'] as List?) ?? const [])
          '$x'
      };
      _protect = ((all['screen_protection'] as Map?)?['enabled']) != false;
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _pickLogo() async {
    final messenger = ScaffoldMessenger.of(context);
    final file = await ImagePicker().pickImage(
        source: ImageSource.gallery, maxWidth: 1024, imageQuality: 85);
    if (file == null || !mounted) return;
    setState(() => _uploadingLogo = true);
    try {
      final url = await AdminRepository.uploadCourseCover(
          fileName: file.name, bytes: await file.readAsBytes());
      if (mounted) setState(() => _logo = url);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
    if (mounted) setState(() => _uploadingLogo = false);
  }

  Future<void> _save() async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      await AdminToolsRepository.saveSetting('branding', {
        'display_name': _name.text.trim(),
        'welcome': _welcome.text.trim(),
        'logo_url': _logo,
      });
      await AdminToolsRepository.saveSetting('registration', {'policy': _policy});
      await AdminToolsRepository.saveSetting('paid_courses', {'enabled': _paid});
      PaidCourses.enabled.value = _paid;
      await AdminToolsRepository.saveSetting(
          'screen_protection', {'enabled': _protect});
      await AdminToolsRepository.saveSetting(
          'profile_required', {'fields': _req.toList()});
      messenger.showSnackBar(SnackBar(content: Text(s.t('saved_ok'))));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('org_settings'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
              children: [
                Row(children: [
                  CircleAvatar(
                    radius: 32,
                    backgroundImage: _logo.isEmpty ? null : NetworkImage(_logo),
                    child: _logo.isEmpty ? const Icon(Icons.apartment) : null,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _uploadingLogo ? null : _pickLogo,
                      icon: const Icon(Icons.image_outlined),
                      label: Text(_uploadingLogo
                          ? '...'
                          : S.of(context).t('org_logo')),
                    ),
                  ),
                ]),
                const SizedBox(height: 16),
                TextField(
                  controller: _name,
                  decoration: InputDecoration(labelText: s.t('org_display_name')),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _welcome,
                  maxLines: 3,
                  decoration: InputDecoration(labelText: s.t('org_welcome')),
                ),
                const SizedBox(height: 20),
                Text(s.t('org_reg_policy'),
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                RadioGroup<String>(
                  groupValue: _policy,
                  onChanged: (v) => setState(() => _policy = v!),
                  child: Column(
                    children: [
                      RadioListTile<String>(
                        value: 'manual',
                        title: Text(s.t('reg_manual')),
                      ),
                      RadioListTile<String>(
                        value: 'auto',
                        title: Text(s.t('reg_auto')),
                      ),
                    ],
                  ),
                ),
                Text(s.t('reg_policy_note'),
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
                const Divider(height: 32),
                SwitchListTile(
                  value: _paid,
                  onChanged: (v) => setState(() => _paid = v),
                  title: Text(s.t('paid_courses_toggle')),
                  subtitle: Text(s.t('paid_courses_hint')),
                ),
                SwitchListTile(
                  value: _protect,
                  onChanged: (v) => setState(() => _protect = v),
                  title: Text(s.t('screen_protection_toggle')),
                  subtitle: Text(s.t('screen_protection_hint')),
                ),
                const Divider(height: 32),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(s.t('profile_required_title'),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Wrap(spacing: 8, children: [
                    for (final f in _reqFields)
                      FilterChip(
                        label: Text(s.t(f == 'phone' ? 'phone_label' : f)),
                        selected: _req.contains(f),
                        onSelected: (v) => setState(
                            () => v ? _req.add(f) : _req.remove(f)),
                      ),
                  ]),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(s.t('save')),
                ),
              ],
            ),
    );
  }
}
