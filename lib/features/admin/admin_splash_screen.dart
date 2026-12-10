import 'package:flutter/material.dart';

import '../../core/l10n.dart';

import '../../core/remote_ui.dart';
import 'data/admin_tools_repo.dart';

/// Admin: edit the in-app animated splash (colors, slogan, speed, style).
/// Takes effect on the next app launch. The Android launch screen shown
/// before the app starts is native and only changes with a full release.
class AdminSplashScreen extends StatefulWidget {
  const AdminSplashScreen({super.key});

  @override
  State<AdminSplashScreen> createState() => _AdminSplashScreenState();
}

class _AdminSplashScreenState extends State<AdminSplashScreen> {
  late final TextEditingController _bg1;
  late final TextEditingController _bg2;
  late final TextEditingController _sc;
  late final TextEditingController _slogan;
  bool _show = true;
  double _secs = 2.8;
  String _anim = 'drop';
  String _sloganAnim = 'type';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final m = RemoteUi.splash;
    _bg1 = TextEditingController(text: '${m['bg1'] ?? '#EFF6FF'}');
    _bg2 = TextEditingController(text: '${m['bg2'] ?? '#DBEAFE'}');
    _sc = TextEditingController(text: '${m['slogan_color'] ?? '#D96A43'}');
    _slogan = TextEditingController(text: '${m['slogan'] ?? ''}');
    _show = m['show_slogan'] != false;
    _secs = (m['seconds'] is num) ? (m['seconds'] as num).toDouble().clamp(1.5, 8.0) : 2.8;
    _anim = '${m['anim'] ?? 'drop'}';
    _sloganAnim = '${m['slogan_anim'] ?? 'type'}';
    for (final c in [_bg1, _bg2, _sc]) {
      c.addListener(() => setState(() {}));
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final m = <String, dynamic>{
      'bg1': _bg1.text.trim(),
      'bg2': _bg2.text.trim(),
      'slogan_color': _sc.text.trim(),
      'slogan': _slogan.text.trim(),
      'show_slogan': _show,
      'seconds': _secs,
      'anim': _anim,
      'slogan_anim': _sloganAnim,
    };
    try {
      await AdminToolsRepository.saveSetting('ui_splash', m);
      RemoteUi.splash = m;
      await RemoteUi.saveSplashCache();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(S.of(context).t('spl_saved'))));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${S.of(context).t('generic_error')}: $e')));
      }
    }
    if (mounted) setState(() => _saving = false);
  }

  Widget _f(TextEditingController c, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
            controller: c,
            decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())),
      );

  @override
  Widget build(BuildContext context) {
    final c1 = RemoteUi.hexColor(_bg1.text) ?? const Color(0xFFEFF6FF);
    final c2 = RemoteUi.hexColor(_bg2.text) ?? const Color(0xFFDBEAFE);
    final sc = RemoteUi.hexColor(_sc.text) ?? const Color(0xFF00695C);
    return Scaffold(
      appBar: AppBar(title: Text(S.of(context).t('spl_title')), actions: [
        TextButton(onPressed: _saving ? null : _save, child: Text(S.of(context).t('save'))),
      ]),
      body: ListView(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16), children: [
        Container(
          height: 140,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(colors: [c1, c2]),
          ),
          child: Text(
              _show ? (_slogan.text.trim().isEmpty ? S.of(context).t('spl_default_slogan') : _slogan.text.trim()) : '',
              style: TextStyle(color: sc, fontSize: 22, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 16),
        _f(_bg1, S.of(context).t('spl_bg1')),
        _f(_bg2, S.of(context).t('spl_bg2')),
        _f(_sc, S.of(context).t('spl_sc')),
        _f(_slogan, S.of(context).t('spl_slogan')),
        SwitchListTile(
            value: _show,
            title: Text(S.of(context).t('spl_show')),
            onChanged: (v) => setState(() => _show = v)),
        ListTile(
          title: Text(S.of(context).t('spl_secs').replaceAll('{n}', _secs.toStringAsFixed(1))),
          subtitle: Slider(
              value: _secs,
              min: 1.5,
              max: 8,
              divisions: 13,
              onChanged: (v) => setState(() => _secs = v)),
        ),
        DropdownButtonFormField<String>(
          initialValue: _anim,
          decoration: InputDecoration(labelText: S.of(context).t('spl_entry')),
          items: [
            DropdownMenuItem(value: 'drop', child: Text(S.of(context).t('spl_a_drop'))),
            DropdownMenuItem(value: 'fade', child: Text(S.of(context).t('spl_a_fade'))),
            DropdownMenuItem(value: 'zoom', child: Text(S.of(context).t('spl_a_zoom'))),
            DropdownMenuItem(value: 'zoom_out', child: Text(S.of(context).t('spl_a_zoom_out'))),
            DropdownMenuItem(value: 'slide_up', child: Text(S.of(context).t('spl_a_slide_up'))),
            DropdownMenuItem(value: 'slide_down', child: Text(S.of(context).t('spl_a_slide_down'))),
            DropdownMenuItem(value: 'slide_left', child: Text(S.of(context).t('spl_a_slide_left'))),
            DropdownMenuItem(value: 'slide_right', child: Text(S.of(context).t('spl_a_slide_right'))),
            DropdownMenuItem(value: 'spin', child: Text(S.of(context).t('spl_a_spin'))),
            DropdownMenuItem(value: 'flip', child: Text(S.of(context).t('spl_a_flip'))),
            DropdownMenuItem(value: 'swing', child: Text(S.of(context).t('spl_a_swing'))),
            DropdownMenuItem(value: 'pulse', child: Text(S.of(context).t('spl_a_pulse'))),
            DropdownMenuItem(value: 'rise_bounce', child: Text(S.of(context).t('spl_a_rise_bounce'))),
          ],
          onChanged: (v) => setState(() => _anim = v ?? 'drop'),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _sloganAnim,
          decoration: InputDecoration(labelText: S.of(context).t('spl_slogan_entry')),
          items: [
            DropdownMenuItem(value: 'type', child: Text(S.of(context).t('spl_s_type'))),
            DropdownMenuItem(value: 'fade', child: Text(S.of(context).t('spl_a_fade'))),
            DropdownMenuItem(value: 'slide_up', child: Text(S.of(context).t('spl_a_slide_up'))),
            DropdownMenuItem(value: 'zoom', child: Text(S.of(context).t('spl_s_zoom'))),
            DropdownMenuItem(value: 'none', child: Text(S.of(context).t('spl_s_none'))),
          ],
          onChanged: (v) => setState(() => _sloganAnim = v ?? 'type'),
        ),
        const SizedBox(height: 12),
        Text(
            S.of(context).t('spl_note'),
            style: const TextStyle(fontSize: 12)),
      ]),
    );
  }
}
