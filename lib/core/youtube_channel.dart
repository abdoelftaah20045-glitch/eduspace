import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'tenant.dart';

/// The organization's own YouTube channel, through the youtube-oauth function.
///
/// The app never holds the client secret or the refresh token: the function does
/// the whole device-flow handshake with Google and keeps the token in a table no
/// signed-in user can read. This class only asks for codes, asks whether it
/// landed, asks for a short-lived access token, and asks to disconnect.
class YoutubeChannel {
  YoutubeChannel._();

  static const _fn = 'youtube-oauth';

  static Future<Map<String, dynamic>> _call(String action,
      [Map<String, dynamic> extra = const {}]) async {
    var body = <String, dynamic>{};
    try {
      final res = await Supabase.instance.client.functions.invoke(_fn, body: {
        'action': action,
        'tenant_id': TenantContext.id,
        ...extra,
      }).timeout(const Duration(seconds: 30));
      final d = res.data;
      body = d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
    } catch (e) {
      // A non-2xx answer carries the body the function returned. Reading it
      // here is what lets the screen say "only an org admin can connect" or
      // "reconnect" instead of a blanket "not set up on the server".
      final d = _detailsOf(e);
      if (d == null) rethrow;
      body = d;
    }
    return body;
  }

  /// The error body inside a failed function call, as a map, when there is one.
  static Map<String, dynamic>? _detailsOf(Object e) {
    try {
      final details = (e as dynamic).details;
      if (details is Map) return Map<String, dynamic>.from(details);
      if (details is String && details.trim().startsWith('{')) {
        final m = jsonDecode(details);
        if (m is Map) return Map<String, dynamic>.from(m);
      }
    } catch (_) {
      // Not a function error, or nothing readable in it.
    }
    return null;
  }

  /// Asks Google for a code. Returns user_code, verification_url, device_code,
  /// interval and expires_in, or an error key.
  static Future<Map<String, dynamic>> start() => _call('start');

  /// One poll. Returns {pending: true}, {ok: true, channel_title}, or an error.
  static Future<Map<String, dynamic>> poll(String deviceCode) =>
      _call('poll', {'device_code': deviceCode});

  /// {connected, channel_title, connected_at}
  static Future<Map<String, dynamic>> status() => _call('status');

  /// A short-lived access token for an upload, or {error: ...}.
  static Future<Map<String, dynamic>> token() => _call('token');

  /// Revokes the token at Google and forgets it here.
  static Future<Map<String, dynamic>> disconnect() => _call('disconnect');
}
