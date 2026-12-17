import '../../../core/html_text.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../tenancy/data/tenancy_repo.dart';

import '../../../core/disk_cache.dart';

import '../../../core/tenant.dart';

class AppNotification {
  AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.type,
    required this.isRead,
    required this.createdAt,
    this.images = const [],
    this.data,
  });

  final Map<String, dynamic>? data;
  final List<String> images;
  final String id;
  final String title;
  final String body;
  final String type;
  final bool isRead;
  final DateTime createdAt;

  factory AppNotification.fromMap(Map<String, dynamic> m) => AppNotification(
        id: m['id'] as String,
        title: decodeHtml(m['title'] as String?),
        body: decodeHtml(m['body'] as String?),
        type: (m['type'] as String?) ?? 'general',
        isRead: (m['is_read'] as bool?) ?? false,
        createdAt:
            DateTime.tryParse((m['created_at'] ?? '').toString())?.toLocal() ??
                DateTime.now(),
        images: (m['data'] is Map && (m['data'] as Map)['images'] is List)
            ? [for (final u in (m['data'] as Map)['images'] as List) u.toString()]
            : const [],
        data: m['data'] is Map ? Map<String, dynamic>.from(m['data'] as Map) : null,
      );
}

class Announcement {
  Announcement({
    required this.id,
    required this.title,
    required this.body,
    this.images = const [],
    this.slideSeconds = 4,
    this.showText = false,
  });

  final String id;
  final String title;
  final String body;
  final List<String> images;
  final int slideSeconds;
  final bool showText;

  factory Announcement.fromMap(Map<String, dynamic> m) => Announcement(
        id: m['id'] as String,
        title: decodeHtml(m['title'] as String?),
        body: decodeHtml(m['body'] as String?),
        images: [
          if (m['images'] is List)
            for (final u in m['images'] as List) u.toString(),
        ],
        slideSeconds: (m['slide_seconds'] as num?)?.toInt() ?? 4,
        showText: m['show_text'] == true,
      );
}

/// Supabase access for notifications and announcements. RLS is the gate.
class NotificationsRepository {
  NotificationsRepository._();

  static SupabaseClient get _c => Supabase.instance.client;

  static Future<List<AppNotification>> fetchMine({int limit = 50}) async {
    final uid = _c.auth.currentUser?.id;
    if (uid == null) return [];
    final rows = await _c
        .from('notifications')
        .select()
        .eq('user_id', uid)
        .eq('tenant_id', TenantContext.id)
        .order('created_at', ascending: false)
        .limit(limit).timeout(const Duration(seconds: 20));
    // Keep a copy on the device so the bell opens with its list at once.
    DiskCache.save(
        'notifications', [for (final m in rows) Map<String, dynamic>.from(m)]);
    return rows.map(AppNotification.fromMap).toList();
  }

  /// The device copy of this user's notifications: shown at once on a cold
  /// start while the live list loads.
  static Future<List<AppNotification>> savedMine({int limit = 50}) async {
    final rows = await DiskCache.load('notifications');
    if (rows.isEmpty) return const [];
    final out = <AppNotification>[];
    for (final m in rows.take(limit)) {
      try {
        out.add(AppNotification.fromMap(m));
      } catch (_) {}
    }
    return out;
  }

  static Future<int> unreadCount() async {
    final uid = _c.auth.currentUser?.id;
    if (uid == null) return 0;
    final rows = await _c
        .from('notifications')
        .select('id')
        .eq('user_id', uid)
        .eq('tenant_id', TenantContext.id)
        .eq('is_read', false);
    return rows.length;
  }

  static Future<void> markRead(String id) async {
    // A refused or stale update matches no row and still reports success, so the
    // row is read back: the screen would otherwise reload and show the unread
    // dot again with no reason given.
    final done = await _c
        .from('notifications')
        .update({'is_read': true})
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('notification not marked read');
  }

  /// Marks every unread notification read and returns how many rows actually
  /// changed. An update that matches nothing comes back as a success with no
  /// error, so the count is the only way the caller can tell a real update from
  /// one the server refused.
  static Future<int> markAllRead() async {
    final uid = _c.auth.currentUser?.id;
    if (uid == null) return 0;
    final rows = await _c
        .from('notifications')
        .update({'is_read': true})
        .eq('user_id', uid)
        // The badge counts this organization only (unreadCount filters the same
        // way), so marking all read must not clear another organization's
        // unread items behind the person's back.
        .eq('tenant_id', TenantContext.id)
        .eq('is_read', false)
        .select('id');
    return (rows as List).length;
  }

  /// The current user's notification preferences, or all-true defaults.
  static Future<Map<String, bool>> fetchPrefs() async {
    const defaults = {
      'announcements': true,
      'courses': true,
      'exams': true,
      'certificates': true,
      'general': true,
    };
    final uid = _c.auth.currentUser?.id;
    if (uid == null) return defaults;
    try {
      final row = await _c
          .from('notification_preferences')
          .select()
          .eq('user_id', uid)
          .maybeSingle();
      if (row == null) return defaults;
      return {
        for (final k in defaults.keys)
          k: (row[k] as bool?) ?? true,
      };
    } catch (e) {
      // A failed read must not come back as "everything on": the screen would
      // show those as the saved values, and the next save would write them over
      // the person's real choices. A table that is not there yet is the one
      // case where the defaults are the honest answer.
      if (TenancyRepository.isMissingSchema(e)) return defaults;
      rethrow;
    }
  }

  static Future<void> savePrefs(Map<String, bool> prefs) async {
    final uid = _c.auth.currentUser?.id;
    if (uid == null) return;
    final saved = await _c.from('notification_preferences').upsert({
      'user_id': uid,
      ...prefs,
      'updated_at': DateTime.now().toIso8601String(),
    }).select('user_id');
    // A refused write comes back as no rows and no error; the screen would
    // confirm the choices were saved when they were not.
    if (saved.isEmpty) throw Exception('prefs_not_saved');
  }

  /// Latest currently-active announcement, or null.
  static Future<Announcement?> fetchActiveAnnouncement() async {
    final now = DateTime.now().toUtc().toIso8601String();
    final rows = await _c
        .from('announcements')
        .select()
        .eq('tenant_id', TenantContext.id)
        .lte('starts_at', now)
        .order('created_at', ascending: false)
        .limit(5).timeout(const Duration(seconds: 20));
    for (final m in rows) {
      final ends = m['ends_at'];
      if (ends == null ||
          DateTime.tryParse(ends.toString()) == null ||
          DateTime.parse(ends.toString()).isAfter(DateTime.now().toUtc())) {
        return Announcement.fromMap(m);
      }
    }
    return null;
  }

  /// All currently active announcements (newest first) for the home banner.
  static Future<List<Announcement>> fetchActiveAnnouncements() async {
    final now = DateTime.now().toUtc().toIso8601String();
    final rows = await _c
        .from('announcements')
        .select()
        .eq('tenant_id', TenantContext.id)
        .lte('starts_at', now)
        .order('created_at', ascending: false)
        .limit(10).timeout(const Duration(seconds: 20));
    final out = <Announcement>[];
    for (final m in rows) {
      final ends = m['ends_at'];
      final e = ends == null ? null : DateTime.tryParse(ends.toString());
      if (e == null || e.isAfter(DateTime.now().toUtc())) {
        out.add(Announcement.fromMap(m));
      }
    }
    return out;
  }
}
