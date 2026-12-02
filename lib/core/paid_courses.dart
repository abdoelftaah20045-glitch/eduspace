import 'package:flutter/foundation.dart';

import 'tenant_settings_cache.dart';

/// Paid courses are OFF by default: every course is free, no price or
/// payment UI is shown. An admin turns them on in Organization settings.
class PaidCourses {
  PaidCourses._();

  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);

  static Future<void> load() async {
    try {
      final v = await TenantSettingsCache.value('paid_courses', maxAge: 15);
      enabled.value = v is Map && v['enabled'] == true;
    } catch (_) {}
  }
}
