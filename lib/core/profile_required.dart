import 'tenant_settings_cache.dart';

/// S11: the profile fields an admin can mark as required, and one place that
/// decides which of them a profile is missing.
///
/// The admin screen, the "complete your profile" prompt and the save check all
/// read this list, so they can never drift apart.
class ProfileRequired {
  ProfileRequired._();

  /// Every field the admin can require. Keep in step with the chips in
  /// admin_org_settings_screen.dart.
  static const fields = [
    'phone',
    'birth_date',
    'country',
    'governorate',
    'institution',
    'specialization',
  ];

  /// The l10n key that names a field.
  static String labelKey(String field) =>
      field == 'phone' ? 'phone_label' : field;

  /// The required fields the admin saved. Empty when none, and unknown field
  /// names are dropped so an old setting cannot block a save forever.
  static Future<Set<String>> required() async {
    final v = await TenantSettingsCache.value('profile_required');
    final saved = <String>{
      for (final x in ((v as Map?)?['fields'] as List?) ?? const []) '$x'
    };
    return saved.where(fields.contains).toSet();
  }

  /// Which of [required] are empty in [values] (keys are field names), in the
  /// order the form shows them.
  static List<String> missing(
      Set<String> required, Map<String, String?> values) {
    return [
      for (final f in fields)
        if (required.contains(f) && (values[f] ?? '').trim().isEmpty) f
    ];
  }
}
