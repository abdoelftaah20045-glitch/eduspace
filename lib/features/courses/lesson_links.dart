import 'package:flutter/material.dart';

import '../../core/in_app_player.dart';
import '../../core/l10n.dart';

final RegExp _urlRe = RegExp(r'https?://[^\s<>"\u200f\u200e]+', caseSensitive: false);

List<String> extractLinks(String text) {
  final seen = <String>{};
  final out = <String>[];
  for (final m in _urlRe.allMatches(text)) {
    var u = m.group(0)!;
    while (u.isNotEmpty && '.,;:!?)]}،؛'.contains(u[u.length - 1])) {
      u = u.substring(0, u.length - 1);
    }
    if (u.length > 8 && seen.add(u)) out.add(u);
  }
  return out;
}

/// Opens a lesson link inside the app: video links play in the app's own
/// player, anything else in the in-app browser.
Future<void> _open(BuildContext context, String u) async {
  try {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => InAppPlayerScreen(url: u, title: '')));
  } catch (_) {}
}

/// Lesson description with tappable links, followed by a "روابط الفيديو" list.
class LessonDescription extends StatelessWidget {
  const LessonDescription({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final links = extractLinks(text);
    // The description keeps its text but not the raw URLs (they are listed
    // properly under "روابط الفيديو" below).
    final cleaned = text
        .replaceAll(_urlRe, '')
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .trim();
    final spans = <InlineSpan>[TextSpan(text: cleaned)];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text.rich(TextSpan(
          style: DefaultTextStyle.of(context).style, children: spans)),
      if (links.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text(S.of(context).t('lesson_video_links'),
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        for (final u in links)
          InkWell(
            onTap: () => _open(context, u),
            child: Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10)),
              child: Row(children: [
                Icon(Icons.link, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(u,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textDirection: TextDirection.ltr,
                        style: TextStyle(color: scheme.primary, fontSize: 13))),
              ]),
            ),
          ),
      ],
    ]);
  }
}
