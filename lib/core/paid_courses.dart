import 'package:flutter/foundation.dart';

import 'scoped_cache.dart';
import 'tenant.dart';
import 'tenant_settings_cache.dart';

/// Paid courses are OFF by default: every course is free, no price or
/// payment UI is shown. An admin turns them on in Organization settings.
class PaidCourses {
  PaidCourses._();

  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);

  static bool _watching = false;

  /// The flag belongs to the organization, so it has to be re-read when the
  /// user switches organization (and dropped on sign-out); otherwise the
  /// previous organization's choice of paid courses stays on screen.
  static void _watch() {
    if (_watching) return;
    _watching = true;
    try {
      TenantContext.instance.currentId.addListener(load);
      ScopedCache.onClear(() => enabled.value = false);
    } catch (_) {
      _watching = false;
    }
  }

  static Future<void> load() async {
    _watch();
    try {
      final v = await TenantSettingsCache.value('paid_courses', maxAge: 15);
      enabled.value = v is Map && v['enabled'] == true;
    } catch (_) {}
  }
}
