import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/notifications/notification_router.dart';
import '../features/notifications/notifications_screen.dart';
import 'integrations.dart';
import 'recovery.dart';

/// Push notifications groundwork (exec guide section 17, Push).
///
/// No-op unless the app was built with --dart-define=FCM_ENABLED=true AND
/// the Firebase config files are present. When enabled it requests the
/// notification permission, fetches the FCM token and stores it in
/// public.push_tokens so the server can target the device later.
class PushService {
  /// Bumped when a push arrives while the app is open, so lists refresh.
  static final ValueNotifier<int> arrived = ValueNotifier<int>(0);
  static String? _lastToken;

  static Future<void> init() async {
    if (!Integrations.fcmEnabled) return;
    try {
      // Firebase values come from the build (dart-define), so no
      // google-services.json or Gradle plugin is needed.
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: String.fromEnvironment('FB_API_KEY'),
          appId: String.fromEnvironment('FB_APP_ID'),
          messagingSenderId: String.fromEnvironment('FB_SENDER_ID'),
          projectId: String.fromEnvironment('FB_PROJECT_ID'),
        ),
      );
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission();
      await _saveToken(await messaging.getToken());
      messaging.onTokenRefresh.listen(_saveToken);
      // A token can only be stored once someone is signed in: save it again
      // right after every sign-in / session restore, not only at app start.
      Supabase.instance.client.auth.onAuthStateChange.listen((st) async {
        if (st.session != null) {
          try {
            await _saveToken(_lastToken ?? await messaging.getToken());
          } catch (_) {}
        }
      });
      FirebaseMessaging.onMessage.listen((_) => arrived.value++);
      // Tapping a push opens what it refers to. When nothing matches - an older
      // server, or a type the router does not know yet - the tap used to do
      // nothing at all, which reads as a broken notification. It lands on the
      // notifications list instead, where the same text is readable.
      void open(RemoteMessage m) {
        final d = <String, dynamic>{...m.data};
        final opened = openNotificationTarget(
            type: '${d['type'] ?? ''}',
            title: m.notification?.title ?? '',
            data: d);
        if (!opened) {
          rootNavigatorKey.currentState?.push(
              MaterialPageRoute<void>(builder: (_) => const NotificationsScreen()));
        }
      }
      FirebaseMessaging.onMessageOpenedApp.listen(open);
      final first = await messaging.getInitialMessage();
      if (first != null) unawaited(_openWhenReady(first, open));
    } catch (_) {
      // Push must never block app startup; in-app notifications still work.
    }
  }

  /// Opens a push target once the app can actually show it.
  ///
  /// A cold start knows the tap before there is a navigator or a session. One
  /// blind four-second wait opened nothing at all on a slow phone and pushed a
  /// screen the login gate then threw away, so wait for both, checking every
  /// quarter second, and give up quietly after fifteen. The three seconds
  /// before the first attempt are there because the profile loader replaces the
  /// route it sits on, and a screen pushed over it would go with it.
  static Future<void> _openWhenReady(
      RemoteMessage m, void Function(RemoteMessage) open,
      {int tries = 60}) async {
    final started = DateTime.now();
    for (var i = 0; i < tries; i++) {
      final settled = DateTime.now().difference(started).inMilliseconds >= 3000;
      if (settled &&
          rootNavigatorKey.currentState != null &&
          Supabase.instance.client.auth.currentSession != null) {
        open(m);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  static Future<void> _saveToken(String? token) async {
    if (token == null) return;
    _lastToken = token;
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    try {
      await Supabase.instance.client.from('push_tokens').upsert({
        'user_id': user.id,
        'token': token,
        'platform': 'android',
        'updated_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {
      // Token sync is best-effort; it retries on the next app start.
    }
  }
}
