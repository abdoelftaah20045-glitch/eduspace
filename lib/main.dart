import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'core/updater.dart';
import 'core/course_watch.dart';
import 'core/l10n.dart';
import 'features/admin/import_job.dart';
import 'package:flutter/material.dart';
import 'core/decoding_client.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/net_stats.dart';

import 'app.dart';
import 'core/app_state.dart';
import 'core/config.dart';
import 'core/integrations.dart';
import 'core/recovery.dart';
import 'core/profile_cache.dart';
import 'core/push_service.dart';
import 'core/tenant.dart';

Future<void> main() async {
  // A screen that throws draws this instead of a red box: a sentence in the
  // reader's own language, then the raw error underneath so it can be copied
  // and sent to support. The builder runs without an inherited widget, so the
  // sentence comes from the table directly and the language from AppState.
  ErrorWidget.builder = (d) => Material(
        color: const Color(0x00000000),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  S.defaultOf('screen_error',
                      AppState.instance.locale.value.languageCode),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 6),
                SelectableText(d.exceptionAsString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.redAccent, fontSize: 12)),
              ],
            ),
          ),
        ),
      );
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSizeBytes = 120 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 800;
  FlutterForegroundTask.initCommunicationPort();
  // Paint the splash colour on the very first frame; the slower startup
  // work below then happens behind it instead of a black screen.
  runApp(const ColoredBox(color: Color(0xFFEFF6FF)));
  // Immersive by default: hide status and navigation bars, a swipe shows them
  // briefly. The stored choice is applied right after the preferences load, so
  // a person who turned full-screen mode off keeps the bars.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  await AppState.instance.load();
  await applyFullScreen(AppState.instance.fullScreen.value);
  await TenantContext.instance.load();
  if (AppConfig.isConfigured) {
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseAnonKey,
      httpClient: DecodingHttpClient(NetStats.client),
      // PKCE flow so email confirmation / recovery links that open the app
      // via the eduspace:// deep link can be exchanged for a session.
      authOptions: const FlutterAuthClientOptions(
        authFlowType: AuthFlowType.pkce,
      ),
    );
    await initRecoveryListener();
    // The name and avatar from the last run, so the header and the profile
    // page are not blank while the live row loads.
    await ProfileCache.prime();
    // "Remember me" unticked at the last login: do not keep the session
    // across app restarts.
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('remember_me') == false &&
        Supabase.instance.client.auth.currentSession != null) {
      await Supabase.instance.client.auth.signOut();
    }
  }
  // Push notifications: no-op unless built with FCM_ENABLED=true and the
  // Firebase config files (exec guide section 17, Push).
  await PushService.init();
  CourseWatch.register();
  // An import job the server has not finished yet keeps moving with the app closed.
  CourseWatch.registerKick();
  // Crash monitoring: only when the owner's Sentry DSN is supplied at
  // build time (exec guide section 17, Monitoring).
  if (Integrations.monitoringEnabled) {
    await SentryFlutter.init(
      (options) => options.dsn = Integrations.sentryDsn,
      appRunner: () => runApp(const EduSpaceApp()),
    );
  } else {
    runApp(const EduSpaceApp());
  }
  Future<void>.delayed(const Duration(seconds: 5), Updater.checkOnLaunch);
  // An import that did not finish (app closed, no internet) continues by itself.
  Future<void>.delayed(const Duration(seconds: 4), () {
    ImportJob.instance.resumeIfPending(S(AppState.instance.locale.value));
  });
}
