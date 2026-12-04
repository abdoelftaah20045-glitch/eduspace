import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/remote_ui.dart';
import 'data/admin_tools_repo.dart';

/// Admin: edit the intro slides shown to new users (Arabic and English text,
/// icon or image, order, add/remove). Empty = the built-in slides.
class AdminOnboardingScreen extends StatefulWidget {
  const AdminOnboardingScreen({super.key});

  @override
  State<AdminOnboardingScreen> createState() => _AdminOnboardingScreenState();
}

class _Slide {
  _Slide(this.icon, String tAr, String tEn, String sAr, String sEn, String img)
      : tAr = TextEditingController(text: tAr),
        tEn = TextEditingController(text: tEn),
        sAr = TextEditingController(text: sAr),
        sEn = TextEditingController(text: sEn),
        img = TextEditingController(text: img);
  String icon;
  final TextEditingController tAr, tEn, sAr, sEn, img;
}

class _AdminOnboardingScreenState extends State<AdminOnboardingScreen> {
  final List<_Slide> _slides = [];
  bool _saving = false;
  static const _iconNames = {
    'lightbulb': 'ob_icon_lightbulb',
    'groups': 'ob_icon_groups',
    'trophy': 'ob_icon_trophy',
    'verified': 'ob_icon_verified',
    'book': 'ob_icon_book',
  };
  static const _iconData = {
    'lightbulb': Icons.lightbulb_outline,
    'groups': Icons.groups_outlined,
    'trophy': Icons.emoji_events_outlined,
    'verified': Icons.verified_outlined,
    'book': Icons.menu_book_outlined,
  };

  @override
  void initState() {
    super.initState();
    final saved = RemoteUi.onboarding['slides'];
    if (saved is List && saved.isNotEmpty) {
      for (final e in saved) {
        if (e is! Map) continue;
        final t = (e['title'] as Map?) ?? const {};
        final s = (e['sub'] as Map?) ?? const {};
        _slides.add(_Slide('${e['icon'] ?? 'lightbulb'}', '${t['ar'] ?? ''}',
            '${t['en'] ?? ''}', '${s['ar'] ?? ''}', '${s['en'] ?? ''}',
            '${e['image'] ?? ''}'));
      }
    }
  }

  void _loadDefaults() {
    final ar = S(const Locale('ar'));
    final en = S(const Locale('en'));
    const icons = ['lightbulb', 'groups', 'trophy', 'verified'];
    setState(() {
      _slides.clear();
      for (var i = 1; i <= 4; i++) {
        _slides.add(_Slide(icons[i - 1], ar.t('onboarding_${i}_title'),
            en.t('onboarding_${i}_title'), ar.t('onboarding_${i}_sub'),
            en.t('onboarding_${i}_sub'), ''));
      }
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final m = <String, dynamic>{
      'slides': [
        for (final x in _slides)
          if (x.tAr.text.trim().isNotEmpty || x.tEn.text.trim().isNotEmpty)
            {
              'icon': x.icon,
              'image': x.img.text.trim(),
              'title': {'ar': x.tAr.text.trim(), 'en': x.tEn.text.trim()},
              'sub': {'ar': x.sAr.text.trim(), 'en': x.sEn.text.trim()},
            }
      ]
    };
    try {
      await AdminToolsRepository.saveSetting('ui_onboarding', m);
      RemoteUi.onboarding = m;
      await RemoteUi.saveOnboardingCache();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(S.of(context).t('ob_saved'))));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(S.of(context).t('ob_save_fail').replaceAll('{e}', '$e'))));
      }
    }
    if (mounted) setState(() => _saving = false);
  }

  Widget _f(TextEditingController c, String label, {int lines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
            controller: c,
            maxLines: lines,
            decoration: InputDecoration(
                labelText: label, border: const OutlineInputBorder())),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(S.of(context).t('ob_title')), actions: [
        TextButton(onPressed: _saving ? null : _save, child: Text(S.of(context).t('save'))),
      ]),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        children: [
          Row(children: [
            Expanded(
              child: FilledButton(
                  onPressed: () => setState(() =>
                      _slides.add(_Slide('lightbulb', '', '', '', '', ''))),
                  child: Text(S.of(context).t('ob_add'))),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                  onPressed: _loadDefaults,
                  child: Text(S.of(context).t('ob_load'))),
            ),
          ]),
          const SizedBox(height: 8),
          if (_slides.isEmpty)
            Padding(
                padding: const EdgeInsets.all(16),
                child: Text(S.of(context).t('ob_empty'))),
          for (var i = 0; i < _slides.length; i++)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Text(S.of(context).t('ob_slide_n').replaceAll('{n}', '${i + 1}'),
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                    const Spacer(),
                    IconButton(
                        icon: const RotatedBox(quarterTurns: 2, child: Icon(Icons.keyboard_arrow_down)),
                        onPressed: i == 0
                            ? null
                            : () => setState(() {
                                  final x = _slides.removeAt(i);
                                  _slides.insert(i - 1, x);
                                })),
                    IconButton(
                        icon: const Icon(Icons.keyboard_arrow_down),
                        onPressed: i == _slides.length - 1
                            ? null
                            : () => setState(() {
                                  final x = _slides.removeAt(i);
                                  _slides.insert(i + 1, x);
                                })),
                    IconButton(
                        icon: const Icon(Icons.delete_outline, color: Color(0xFFE53935)),
                        onPressed: () => setState(() => _slides.removeAt(i))),
                  ]),
                  _f(_slides[i].tAr, S.of(context).t('ob_f_title_ar')),
                  _f(_slides[i].tEn, S.of(context).t('ob_f_title_en')),
                  _f(_slides[i].sAr, S.of(context).t('ob_f_desc_ar'), lines: 2),
                  _f(_slides[i].sEn, S.of(context).t('ob_f_desc_en'), lines: 2),
                  _f(_slides[i].img, S.of(context).t('ob_f_img')),
                  DropdownButtonFormField<String>(
                    initialValue: _iconNames.containsKey(_slides[i].icon) ? _slides[i].icon : 'lightbulb',
                    decoration: InputDecoration(labelText: S.of(context).t('ob_icon')),
                    items: [
                      for (final e in _iconNames.entries)
                        DropdownMenuItem(
                            value: e.key,
                            child: Row(children: [
                              Icon(_iconData[e.key]),
                              const SizedBox(width: 8),
                              Text(S.of(context).t(e.value)),
                            ])),
                    ],
                    onChanged: (v) => setState(() => _slides[i].icon = v ?? 'lightbulb'),
                  ),
                ]),
              ),
            ),
          Text(S.of(context).t('ob_other_langs'),
              style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }
}
