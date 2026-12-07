import 'tenant_settings_cache.dart';

/// One line an admin writes for the Home fact card, in the five app languages.
/// Empty languages are simply absent, never stored as empty strings.
class DailyFact {
  DailyFact(this.texts);

  final Map<String, String> texts;

  static const langs = ['ar', 'en', 'fr', 'es', 'de'];

  factory DailyFact.fromJson(Map m) => DailyFact({
        for (final l in langs)
          if ((m[l] ?? '').toString().trim().isNotEmpty)
            l: m[l].toString().trim(),
      });

  Map<String, dynamic> toJson() => {
        for (final l in langs)
          if ((texts[l] ?? '').trim().isNotEmpty) l: texts[l]!.trim(),
      };

  bool get isEmpty => toJson().isEmpty;

  /// The text to show for a language code. Falls back to Arabic, then to any
  /// language that has text, so the card is never blank while an admin has
  /// written the fact in at least one language.
  String forLanguage(String code) {
    final own = (texts[code] ?? '').trim();
    if (own.isNotEmpty) return own;
    final ar = (texts['ar'] ?? '').trim();
    if (ar.isNotEmpty) return ar;
    for (final l in langs) {
      final t = (texts[l] ?? '').trim();
      if (t.isNotEmpty) return t;
    }
    return '';
  }
}

/// The Home fact block. The admin keeps the list from the phone; the app shows
/// one fact a day in the order the admin arranged them.
class DailyFacts {
  DailyFacts._();

  /// Stored in tenant_settings, so no database change is needed for it.
  static const key = 'home_facts';

  static Future<({bool visible, List<DailyFact> items})> load() async {
    try {
      final v = await TenantSettingsCache.value(key);
      if (v is Map) {
        final items = <DailyFact>[
          for (final e in (v['items'] as List? ?? const []))
            if (e is Map) DailyFact.fromJson(e),
        ].where((f) => !f.isEmpty).toList();
        return (visible: v['visible'] != false, items: items);
      }
    } catch (_) {
      // Offline or unreadable: show nothing rather than a broken card.
    }
    return (visible: false, items: const <DailyFact>[]);
  }

  /// The fact today shows. Rotates by calendar day, so every day differs and
  /// the list repeats only once it has been through.
  static DailyFact? forDay(List<DailyFact> items, DateTime now) {
    if (items.isEmpty) return null;
    final day = now.difference(DateTime(now.year)).inDays;
    return items[day % items.length];
  }
}
