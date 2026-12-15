import 'dart:math' as math;
import 'package:supabase_flutter/supabase_flutter.dart';

class TenantMembership {
  TenantMembership({
    required this.tenantId,
    required this.name,
    required this.status,
  });

  final String tenantId;
  final String name;
  final String status;

  bool get isActive => status == 'active';
}

class TenancyRepository {
  TenancyRepository._();

  static SupabaseClient get _c => Supabase.instance.client;

  /// My memberships with tenant names, active first.
  static Future<List<TenantMembership>> fetchMine() async {
    final uid = _c.auth.currentUser!.id;
    try {
      await _c.rpc('accept_my_invitations');
    } catch (_) {}
    final rows = await _c
        .from('tenant_memberships')
        .select('tenant_id, status, tenants(name)')
        .eq('user_id', uid)
        .order('joined_at', ascending: false);
    final list = rows.map((m) {
      final t = m['tenants'];
      return TenantMembership(
        tenantId: m['tenant_id'] as String,
        name: t is Map ? (t['name'] as String? ?? '') : '',
        status: (m['status'] as String?) ?? 'pending',
      );
    }).toList();
    list.sort((a, b) => (b.isActive ? 1 : 0).compareTo(a.isActive ? 1 : 0));
    return list;
  }

  /// Join a tenant with its invite code. Returns the tenant id; the
  /// membership starts as pending until a tenant admin approves it.
  static Future<String> joinByCode(String code) async {
    final result =
        await _c.rpc('join_tenant_by_code', params: {'p_code': code.trim()});
    return result as String;
  }

  /// Whether the current user is on the platform team (super_admins).
  static Future<bool> isSuperAdmin() async {
    try {
      final result = await _c.rpc('is_super_admin');
      return result == true;
    } catch (_) {
      return false;
    }
  }

  // ---------- super admin: manage tenants ----------

  /// Every tenant on the platform (super admin only, enforced by RLS).
  /// Carries the plan when part75 and part80 are run; falls back to the plain
  /// row when they are not, so the list never breaks.
  static Future<List<Map<String, dynamic>>> fetchAllTenants() async {
    try {
      final rows = await _c
          .from('tenants')
          .select('*, platform_plans(name, max_students, max_staff, max_storage_gb)')
          .order('created_at', ascending: true);
      return List<Map<String, dynamic>>.from(rows);
    } catch (_) {
      final rows =
          await _c.from('tenants').select().order('created_at', ascending: true);
      return List<Map<String, dynamic>>.from(rows);
    }
  }

  // ---------- plans and limits (part80) ----------

  /// Active plans for the assign dialog. Empty when part75 is not run yet.
  static Future<List<Map<String, dynamic>>> fetchPlans() async {
    try {
      final rows = await _c
          .from('platform_plans')
          .select('id, name, price, currency, billing_interval, '
              'max_students, max_staff, max_storage_gb')
          .eq('active', true)
          .order('price');
      return List<Map<String, dynamic>>.from(rows);
    } catch (_) {
      return const [];
    }
  }

  static Future<void> assignPlan(String tenantId, String? planId) async {
    final done = await _c
        .from('tenants')
        .update({'plan_id': planId})
        .eq('id', tenantId)
        .select('id');
    if ((done as List).isEmpty) throw Exception('plan not changed');
  }

  /// Plan name and limits for one tenant. Null when part80 is not run yet.
  static Future<Map<String, dynamic>?> fetchLimits(String tenantId) async {
    try {
      final rows =
          await _c.rpc('tenant_limits', params: {'p_tenant': tenantId});
      final list = rows is List ? rows : const [];
      if (list.isEmpty) return null;
      return Map<String, dynamic>.from(list.first as Map);
    } catch (_) {
      return null;
    }
  }

  /// Students, staff and library bytes in use. Null when part80 is not run yet.
  static Future<Map<String, dynamic>?> fetchUsage(String tenantId) async {
    try {
      final rows =
          await _c.rpc('tenant_usage', params: {'p_tenant': tenantId});
      final list = rows is List ? rows : const [];
      if (list.isEmpty) return null;
      return Map<String, dynamic>.from(list.first as Map);
    } catch (_) {
      return null;
    }
  }

  /// Which plan limit the server refused on: 'students', 'staff', 'storage',
  /// or '' when it was a different error.
  static String limitKind(Object error) {
    final text = error.toString();
    const marker = 'DEKI_LIMIT:';
    final at = text.indexOf(marker);
    if (at < 0) return '';
    final rest = text.substring(at + marker.length);
    final kind = rest.split(RegExp('[^a-z]')).first;
    return kind;
  }

  // ---------- danger zone (part81) ----------

  /// True when the server answered that the object does not exist, which is
  /// what an un-run SQL file looks like. Anything else (network, permission) is
  /// a real failure and must not be reported as "not set up yet".
  static bool isMissingSchema(Object error) {
    final t = error.toString();
    return t.contains('PGRST202') ||
        t.contains('PGRST205') ||
        t.contains('42P01') ||
        t.contains('42883') ||
        t.contains('does not exist') ||
        t.contains('schema cache') ||
        t.contains('Could not find the function') ||
        t.contains('Could not find the table');
  }

  /// How much of each thing this tenant has. Null only when part81 has not been
  /// run yet; a real failure is thrown so the screen can offer a retry.
  static Future<Map<String, dynamic>?> wipeCounts(String tenantId) async {
    try {
      final result = await _c
          .rpc('tenant_wipe_counts', params: {'p_tenant': tenantId});
      if (result is Map) return Map<String, dynamic>.from(result);
      return null;
    } catch (e) {
      if (isMissingSchema(e)) return null;
      rethrow;
    }
  }

  /// Every row the chosen wipe would delete, children included, as
  /// table name -> list of rows. Runs on the server (part84) so read policies
  /// cannot truncate it.
  static Future<Map<String, dynamic>> exportData(
      String tenantId, List<String> scopes) async {
    final result = await _c.rpc('tenant_export', params: {
      'p_tenant': tenantId,
      'p_scopes': scopes,
    });
    if (result is Map) return Map<String, dynamic>.from(result);
    return const {};
  }

  /// Table names an export of these scopes covers (part90). Throws when the
  /// database does not have the helper yet, so the caller can fall back to the
  /// single-call export.
  static Future<List<String>> exportTables(
      String tenantId, List<String> scopes) async {
    final result = await _c.rpc('tenant_export_tables', params: {
      'p_tenant': tenantId,
      'p_scopes': scopes,
    });
    if (result is List) return [for (final t in result) '$t'];
    return const [];
  }

  /// One table's rows for an export (part90). One small call per table keeps a
  /// big export under both the statement and the request limits.
  static Future<List<dynamic>> exportTable(String tenantId, String table) async {
    final result = await _c.rpc('tenant_export_table', params: {
      'p_tenant': tenantId,
      'p_table': table,
    });
    if (result is List) return result;
    return const [];
  }

  /// One page of one table's rows for an export (part91b). Paging keeps every
  /// call small enough that no statement or gateway limit can be reached.
  static Future<List<dynamic>> exportTablePage(
      String tenantId, String table, int offset, int limit) async {
    final result = await _c.rpc('tenant_export_table_page', params: {
      'p_tenant': tenantId,
      'p_table': table,
      'p_offset': offset,
      'p_limit': limit,
    });
    if (result is List) return result;
    return const [];
  }

  /// Puts one chunk of one table back from an export file (part92). The server
  /// decides what is safe: it checks super admin, refuses a table outside its
  /// list, forces the tenant, keeps ids, and updates instead of duplicating.
  /// Returns restored, skipped and the reasons for the skipped rows.
  static Future<Map<String, dynamic>> restoreTable(
      String tenantId, String table, List<Map<String, dynamic>> rows) async {
    final result = await _c.rpc('tenant_restore', params: {
      'p_tenant': tenantId,
      'p_table': table,
      'p_rows': rows,
    });
    if (result is Map) return Map<String, dynamic>.from(result);
    return const {};
  }

  /// Tells the server the export file is written, with the row count of every
  /// table in it (part93). The server will not delete anything for this
  /// organization until one of these is recorded, so the caller must not treat
  /// the delete as unlocked when this throws.
  static Future<void> recordExport(String tenantId, List<String> scopes,
      Map<String, int> exported) async {
    await _c.rpc('tenant_record_export', params: {
      'p_tenant': tenantId,
      'p_scopes': scopes,
      'p_exported': exported,
    });
  }

  /// Deletes the chosen scopes. Returns per-table deleted counts, or null when
  /// the call failed (the caller shows the error).
  ///
  /// The typed word goes to the server too (part93): the server checks it and
  /// the recorded export itself, so a caller that skips this screen skips
  /// neither. There is no older two-argument call to fall back to, by design.
  static Future<Map<String, dynamic>?> wipe(
      String tenantId, List<String> scopes, String confirm) async {
    final result = await _c.rpc('tenant_wipe', params: {
      'p_tenant': tenantId,
      'p_scopes': scopes,
      'p_confirm': confirm,
    });
    if (result is Map) return Map<String, dynamic>.from(result);
    return null;
  }

  static Future<void> createTenant({
    required String name,
    required String slug,
    String? inviteCode,
    String defaultLocale = 'ar',
    String timezone = 'Africa/Cairo',
  }) async {
    await _c.from('tenants').insert({
      'name': name.trim(),
      'slug': slug.trim().toLowerCase(),
      'invite_code': (inviteCode == null || inviteCode.trim().isEmpty)
          ? generateInviteCode()
          : inviteCode.trim().toUpperCase(),
      'default_locale': defaultLocale,
      'timezone': timezone.trim(),
    });
  }

  /// 8 chars, no look-alikes (0/O, 1/I). Unique constraint guards collisions.
  static String generateInviteCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = math.Random.secure();
    return List.generate(8, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static Future<void> updateTenant(String id, Map<String, dynamic> fields) async {
    // A filtered update answers success and changes nothing, and both callers
    // close their dialog or say saved on the strength of this returning.
    final done =
        await _c.from('tenants').update(fields).eq('id', id).select('id');
    if ((done as List).isEmpty) throw Exception('tenant not updated');
  }

  /// One tenant row (members may read their own tenants, including the
  /// invite code so they can share it).
  static Future<Map<String, dynamic>?> fetchTenant(String id) async {
    final row =
        await _c.from('tenants').select().eq('id', id).maybeSingle();
    return row;
  }

  // ---------- tenant admin: manage memberships ----------

  /// Memberships of one tenant with profile info, pending first.
  static Future<List<Map<String, dynamic>>> fetchMemberships(
      String tenantId) async {
    final rows = await _c
        .from('tenant_memberships')
        .select('id, user_id, status, joined_at, profiles!user_id(full_name, email)')
        .eq('tenant_id', tenantId)
        .order('joined_at', ascending: false);
    final list = List<Map<String, dynamic>>.from(rows);
    list.sort((a, b) => (a['status'] == 'pending' ? 0 : 1)
        .compareTo(b['status'] == 'pending' ? 0 : 1));
    return list;
  }

  /// Admin adds an existing user by email (needs migration 0034).
  static Future<void> addMemberByEmail(String tenantId, String email,
      {bool admin = false}) async {
    await _c.rpc('admin_add_member',
        params: {'p_tenant': tenantId, 'p_email': email.trim(), 'p_admin': admin});
  }

  static Future<void> setMembershipStatus(String id, String status) async {
    final values = <String, dynamic>{'status': status};
    if (status == 'active') {
      values['approved_at'] = DateTime.now().toIso8601String();
      values['approved_by'] = _c.auth.currentUser!.id;
    }
    // Approving a member must not report success on a row the rules filtered
    // out: the screen says "approved" and the member stays pending.
    final done = await _c
        .from('tenant_memberships')
        .update(values)
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('membership not updated');
  }

  // ---------- tenant roles ----------

  /// Roles that belong to one tenant (0019), for assignment in the UI.
  static Future<List<Map<String, dynamic>>> fetchTenantRoles(
      String tenantId) async {
    final rows = await _c
        .from('roles')
        .select('id, name, description')
        .eq('tenant_id', tenantId)
        .order('name');
    return rows;
  }

  /// user_id -> role ids they hold inside this tenant.
  static Future<Map<String, List<String>>> fetchTenantRoleAssignments(
      String tenantId) async {
    final rows = await _c
        .from('user_roles')
        .select('user_id, role_id, roles!inner(tenant_id)')
        .eq('roles.tenant_id', tenantId);
    final map = <String, List<String>>{};
    for (final r in rows) {
      (map[r['user_id'] as String] ??= []).add(r['role_id'] as String);
    }
    return map;
  }

  static Future<void> assignRole(String userId, String roleId) async {
    await _c
        .from('user_roles')
        .insert({'user_id': userId, 'role_id': roleId});
  }

  static Future<void> removeRole(String userId, String roleId) async {
    // A filtered delete answers success: without the read-back the member screen
    // shows the role as gone while the user keeps it.
    final done = await _c
        .from('user_roles')
        .delete()
        .eq('user_id', userId)
        .eq('role_id', roleId)
        .select('user_id');
    if ((done as List).isEmpty) throw Exception('role not removed');
  }

  /// Super admin: every profile on the platform, newest first.
  static Future<List<Map<String, dynamic>>> fetchAllProfiles(
      {String query = '', int limit = 200}) async {
    var q = _c
        .from('profiles')
        .select('id, full_name, email, phone, status, country, created_at');
    final term = query.trim().replaceAll(RegExp(r'[(),]'), ' ');
    if (term.isNotEmpty) {
      q = q.or('full_name.ilike.%$term%,email.ilike.%$term%');
    }
    return q.order('created_at', ascending: false).limit(limit);
  }

  /// Organizations each of these users belongs to, keyed by user id.
  static Future<Map<String, List<Map<String, dynamic>>>> fetchMembershipsFor(
      List<String> userIds) async {
    if (userIds.isEmpty) return {};
    final rows = await _c
        .from('tenant_memberships')
        .select('user_id, status, joined_at, tenants(name, slug)')
        .inFilter('user_id', userIds);
    final out = <String, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      final m = Map<String, dynamic>.from(r);
      (out[m['user_id'] as String] ??= []).add(m);
    }
    return out;
  }
}
