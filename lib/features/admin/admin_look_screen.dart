import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/l10n.dart';
import '../../core/remote_ui.dart';
import 'data/admin_tools_repo.dart';

const _presets = [
  'E8805A', 'F4A261', 'F59E0B', 'EAB308', 'EA580C', 'DC2626', 'BE123C',
  'DB2777', 'C026D3', '9333EA', '7C3AED', '6366F1', '4F46E5', '2563EB',
  '1E40AF', '0EA5E9', '06B6D4', '0D9488', '059669', '16A34A', '65A30D',
  '84CC16', '78350F', '92400E', '57534E', '475569', '334155', '0F172A',
  '000000', 'FFFFFF', 'F8FAFC', 'FEF3C7', 'FCE7F3', 'E0F2FE', 'DCFCE7',
  'FAF6F3', '1F2738', '283248', 'E2E8F4', '0B1220',
];

/// Free Google Fonts (Arabic and Latin). The name is the Google Fonts family.
const _fonts = [
  'Cairo', 'Tajawal', 'Almarai', 'IBM Plex Sans Arabic', 'Noto Kufi Arabic',
  'Noto Sans Arabic', 'Noto Naskh Arabic', 'Amiri', 'Changa', 'El Messiri',
  'Harmattan', 'Lateef', 'Lalezar', 'Mada', 'Markazi Text', 'Readex Pro',
  'Reem Kufi', 'Scheherazade New', 'Vazirmatn', 'Baloo Bhaijaan 2',
  'Katibeh', 'Lemonada', 'Rakkas', 'Aref Ruqaa', 'Kufam', 'Rubik',
  'Inter', 'Poppins', 'Roboto', 'Montserrat', 'Open Sans', 'Lato', 'Nunito',
  'DM Sans', 'Manrope', 'Work Sans', 'Playfair Display', 'Merriweather',
  'Lora', 'Raleway', 'Oswald', 'Quicksand',
];

Color? _hexToColor(String t) {
  final h = t.replaceAll('#', '').trim();
  if (h.length != 6) return null;
  final v = int.tryParse(h, radix: 16);
  return v == null ? null : Color(0xFF000000 | v);
}

String _colorToHex(Color c) =>
    (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

/// Color chooser: palette + hue/lightness sliders + hex. Empty = default.
class _ColorEditor extends StatefulWidget {
  const _ColorEditor({required this.label, required this.controller, this.optional = false});
  final String label;
  final TextEditingController controller;
  final bool optional;

  @override
  State<_ColorEditor> createState() => _ColorEditorState();
}

class _ColorEditorState extends State<_ColorEditor> {
  Color? get _c => _hexToColor(widget.controller.text);

  void _set(String hex) => setState(() => widget.controller.text = hex);

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final hsl = HSLColor.fromColor(c ?? Colors.grey);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text(widget.label,
                    style: const TextStyle(fontWeight: FontWeight.bold))),
            if (widget.optional && widget.controller.text.isNotEmpty)
              TextButton(onPressed: () => _set(''), child: const Text('الافتراضي')),
          ]),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in _presets)
              GestureDetector(
                onTap: () => _set(p),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: _hexToColor(p),
                    shape: BoxShape.circle,
                    border: Border.all(
                        width: 2.5,
                        color: widget.controller.text.toUpperCase() == p
                            ? Colors.black87
                            : Colors.black12),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            const SizedBox(width: 44, child: Text('اللون')),
            Expanded(
              child: Slider(
                value: hsl.hue.clamp(0, 359.9),
                max: 359.9,
                onChanged: (v) => _set(_colorToHex(
                    HSLColor.fromAHSL(1, v, hsl.saturation < .05 ? .6 : hsl.saturation,
                            hsl.lightness.clamp(.15, .85))
                        .toColor())),
              ),
            ),
          ]),
          Row(children: [
            const SizedBox(width: 44, child: Text('الفتح')),
            Expanded(
              child: Slider(
                value: hsl.lightness.clamp(0, 1),
                onChanged: (v) => _set(_colorToHex(
                    HSLColor.fromAHSL(1, hsl.hue, hsl.saturation, v).toColor())),
              ),
            ),
          ]),
          TextField(
            controller: widget.controller,
            onChanged: (_) => setState(() {}),
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: 'كود اللون (مثال E8805A)',
              prefixIcon: Icon(Icons.circle, color: c ?? Colors.grey),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Admin: brand color, text color, backgrounds and font of the whole app.
class AdminLookScreen extends StatefulWidget {
  const AdminLookScreen({super.key});

  @override
  State<AdminLookScreen> createState() => _AdminLookScreenState();
}

class _AdminLookScreenState extends State<AdminLookScreen> {
  final _hex = TextEditingController(text: 'E8805A');
  final _tl = TextEditingController();
  final _td = TextEditingController();
  final _bl = TextEditingController();
  final _bd = TextEditingController();
  String _font = '';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    RemoteUi.load().then((_) {
      if (!mounted) return;
      final l = RemoteUi.look;
      setState(() {
        final h = RemoteUi.primaryHex?.replaceAll('#', '');
        if (h != null && h.isNotEmpty) _hex.text = h;
        _tl.text = '${l['text_light'] ?? ''}';
        _td.text = '${l['text_dark'] ?? ''}';
        _bl.text = '${l['bg_light'] ?? ''}';
        _bd.text = '${l['bg_dark'] ?? ''}';
        _font = '${l['font'] ?? ''}';
      });
    });
  }

  Future<void> _save() async {
    final s = S.of(context);
    if (_hexToColor(_hex.text) == null) return;
    setState(() => _saving = true);
    try {
      String clean(TextEditingController c) =>
          _hexToColor(c.text) == null ? '' : c.text.replaceAll('#', '').trim().toUpperCase();
      final m = <String, dynamic>{
        'primary': _hex.text.replaceAll('#', '').trim().toUpperCase(),
        if (clean(_tl).isNotEmpty) 'text_light': clean(_tl),
        if (clean(_td).isNotEmpty) 'text_dark': clean(_td),
        if (clean(_bl).isNotEmpty) 'bg_light': clean(_bl),
        if (clean(_bd).isNotEmpty) 'bg_dark': clean(_bd),
        if (_font.isNotEmpty) 'font': _font,
      };
      RemoteUi.look = m;
      RemoteUi.primaryHex = m['primary'] as String;
      RemoteUi.version.value++;
      await AdminToolsRepository.saveSetting('ui_look', m);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('saved'))));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  TextStyle? _preview(String f) {
    if (f.isEmpty) return null;
    try {
      return GoogleFonts.getFont(f, fontSize: 18);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('ui_look')), actions: [
        TextButton(onPressed: _saving ? null : _save, child: Text(s.t('save'))),
      ]),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        children: [
          _ColorEditor(label: 'اللون الأساسي (الأزرار والتبويبات)', controller: _hex),
          _ColorEditor(label: 'لون النص (نهاري)', controller: _tl, optional: true),
          _ColorEditor(label: 'لون النص (ليلي)', controller: _td, optional: true),
          _ColorEditor(label: 'لون الخلفية (نهاري)', controller: _bl, optional: true),
          _ColorEditor(label: 'لون الخلفية (ليلي)', controller: _bd, optional: true),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('الخط', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  initialValue: _fonts.contains(_font) ? _font : '',
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem(value: '', child: Text('الافتراضي')),
                    for (final f in _fonts)
                      DropdownMenuItem(value: f, child: Text(f, style: _preview(f))),
                  ],
                  onChanged: (v) => setState(() => _font = v ?? ''),
                ),
                const SizedBox(height: 8),
                Text('أهلاً بك في ديكي  Welcome to Deki 123',
                    style: _preview(_font) ?? const TextStyle(fontSize: 18)),
                const SizedBox(height: 4),
                const Text('الخطوط من Google Fonts (مجانية). بتتحمل أول مرة من النت وتتحفظ.',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Text(s.t('look_note'), style: const TextStyle(color: Colors.grey)),
          const SizedBox(height: 12),
          FilledButton(
              onPressed: _saving ? null : _save, child: Text(s.t('save'))),
        ],
      ),
    );
  }
}
