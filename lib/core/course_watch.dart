import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';

import 'bg_guard.dart';
import 'config.dart';
import 'l10n.dart';
import 'tenant.dart';

const _taskName = 'deki_course_watch';
const _kickTask = 'deki_import_kick';
const _lastKey = 'course_watch_last_ts';
const _watchKey = 'import_watch_ids';
const _pushLive = bool.fromEnvironment('PUSH_LIVE');

/// Runs in a background isolate, even with the app closed.
@pragma('vm:entry-point')
void courseWatchDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      if (task == _kickTask) {
        await CourseWatch.kickImports();
      } else {
        await CourseWatch.check();
      }
    } catch (_) {}
    return true;
  });
}

/// Stopgap for "new course" notifications without Firebase: Android runs a
/// periodic check (about every 15-30 minutes, later when the phone is in
/// battery saver) that looks for new "new_course" notifications of the
/// signed-in user and shows them as phone notifications. Switched off when
/// real push (FCM) is enabled.
class CourseWatch {
  CourseWatch._();

  static bool _inited = false;

  static Future<void> register() async {
    if (!Platform.isAndroid || _pushLive) return;
    try {
      final perm = await FlutterForegroundTask.checkNotificationPermission();
      if (perm != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      await Workmanager().initialize(courseWatchDispatcher);
      _inited = true;
      await Workmanager().registerPeriodicTask(
        _taskName,
        _taskName,
        frequency: const Duration(minutes: 15),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
        constraints: Constraints(networkType: NetworkType.connected),
      );
    } catch (_) {}
  }

  /// Keeps a server import moving while the app is closed. Import jobs are
  /// rows the database works through, but nothing on the server advances them
  /// on a schedule, so without this a job waits until the admin opens the app
  /// again. Registered separately from the notification watcher above, which
  /// switches itself off when real push is on.
  static Future<void> registerKick() async {
    if (!Platform.isAndroid) return;
    try {
      if (!_inited) {
        await Workmanager().initialize(courseWatchDispatcher);
        _inited = true;
      }
      await Workmanager().registerPeriodicTask(
        _kickTask,
        _kickTask,
        frequency: const Duration(minutes: 15),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
        constraints: Constraints(networkType: NetworkType.connected),
      );
    } catch (_) {}
  }

  /// Advances a queued or running import job. One small select first, so a
  /// device with nothing pending (and every student device) makes no call.
  static Future<void> kickImports() async {
    if (!AppConfig.isConfigured) return;
    try {
      Supabase.instance;
    } catch (_) {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: AppConfig.supabaseAnonKey,
      );
    }
    final db = Supabase.instance.client;
    if (db.auth.currentUser == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      // This runs in a background isolate, where TenantContext was never
      // loaded: its value would be the default organization and the filters
      // below would look for this person's jobs under the wrong one. The
      // stored id is what the app itself loaded at launch.
      final tenantId =
          prefs.getString('tenant_id') ?? TenantContext.defaultTenantId;
      // Jobs this phone kicked can finish while the app is closed, and nothing
      // told the admin: the finished notice only exists inside the app. The ids
      // are remembered here and checked on the next wake, so the phone says so
      // on its own.
      final watching = prefs.getStringList(_watchKey) ?? const <String>[];
      final active = <String>[];
      if (watching.isNotEmpty) {
        final ui = _uiText(prefs);
        final rows = await db
            .from('import_jobs')
            .select('id,title,status')
            .eq('tenant_id', tenantId)
            .inFilter('id', watching);
        for (final r in (rows as List)) {
          final m = r as Map;
          final id = '${m['id']}';
          final st = '${m['status']}';
          if (st == 'queued' || st == 'running') {
            active.add(id);
            continue;
          }
          // A job the admin stopped himself needs no notice.
          if (st == 'stopped') continue;
          final title = '${m['title'] ?? ''}'.trim();
          await BgGuard.notify(5100 + (id.hashCode & 0xffff),
              ui.t('bg_import_done'), title.isEmpty ? ui.t('bg_import_done') : title);
        }
      }
      // This organization's jobs only. Without the filter the phone picked up
      // any queued job in the database, kicked it, and - worse - put another
      // organization's job title into a notification on this person's screen.
      final rows = await db
          .from('import_jobs')
          .select('id')
          .eq('tenant_id', tenantId)
          .inFilter('status', ['queued', 'running'])
          .limit(20);
      for (final r in (rows as List)) {
        final id = '${(r as Map)['id']}';
        if (!active.contains(id)) active.add(id);
      }
      await prefs.setStringList(_watchKey, active);
      if (active.isEmpty) return;
      for (var i = 0; i < 40; i++) {
        final n = await db.rpc('kick_import_jobs');
        // Keep going only while the server reports that it did work: a function
        // that returns void or null would otherwise be called forty times on
        // every fifteen-minute wake.
        if (n is! int || n <= 0) break;
      }
    } catch (_) {}
  }

  static Future<void> check() async {
    if (!AppConfig.isConfigured) return;
    try {
      Supabase.instance;
    } catch (_) {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: AppConfig.supabaseAnonKey,
      );
    }
    final db = Supabase.instance.client;
    if (db.auth.currentUser == null) return;
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getString(_lastKey);
    if (last == null) {
      await prefs.setString(_lastKey, DateTime.now().toUtc().toIso8601String());
      return;
    }
    final rows = await db
        .from('notifications')
        .select('id, title, body, created_at')
        .eq('type', 'new_course')
        .gt('created_at', last)
        .order('created_at', ascending: true)
        .limit(20);
    final list = rows as List;
    if (list.isEmpty) return;
    var newest = last;
    // This runs in a background isolate, so the app's language is read from
    // the device instead of the screen: the notice arrives in the language
    // the person chose.
    final ui = _uiText(prefs);
    if (list.length <= 3) {
      for (final r in list) {
        final m = r as Map;
        await BgGuard.notify(5000 + ('${m['id']}'.hashCode & 0xffff),
            ui.t('notif_new_course'), '${m['body'] ?? ''}');
      }
    } else {
      await BgGuard.notify(
          5000,
          ui.t('notif_new_courses').replaceAll('{n}', '${list.length}'),
          '${list.length} ${ui.t('notif_new_course')}');
    }
    for (final r in list) {
      final c = '${(r as Map)['created_at']}';
      if (c.compareTo(newest) > 0) newest = c;
    }
    await prefs.setString(_lastKey, newest);
  }
}

/// The app's language as saved on the device. This runs in a background
/// isolate where the app's own state is not loaded.
S _uiText(SharedPreferences prefs) {
  final code = prefs.getString('locale') ?? 'ar';
  final ok = S.supportedLocales.any((l) => l.languageCode == code);
  return S(Locale(ok ? code : 'ar'));
}
