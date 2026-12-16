import '../../../core/disk_cache.dart';
import '../../../core/scoped_cache.dart';
import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/tenant.dart';

class SupportTicket {
  SupportTicket({
    required this.id,
    required this.userId,
    required this.subject,
    required this.category,
    required this.status,
    required this.createdAt,
    this.studentName,
  });

  final String id;
  final String userId;
  final String subject;
  final String category;
  final String status;
  final DateTime createdAt;

  /// Admin side: filled from the profiles embed.
  final String? studentName;

  factory SupportTicket.fromMap(Map<String, dynamic> m) {
    final profile = m['profiles'];
    return SupportTicket(
      id: m['id'] as String,
      userId: m['user_id'] as String,
      subject: (m['subject'] as String?) ?? '',
      category: (m['category'] as String?) ?? 'general',
      status: (m['status'] as String?) ?? 'new',
      createdAt:
          DateTime.tryParse((m['created_at'] ?? '').toString())?.toLocal() ??
              DateTime.now(),
      studentName: profile is Map ? profile['full_name'] as String? : null,
    );
  }
}

class SupportMessage {
  SupportMessage({
    required this.id,
    required this.senderId,
    required this.body,
    required this.isAdmin,
    required this.createdAt,
    this.attachmentPath,
    this.attachmentName,
  });

  final String? attachmentPath;
  final String? attachmentName;
  final String id;
  final String senderId;
  final String body;
  final bool isAdmin;
  final DateTime createdAt;

  factory SupportMessage.fromMap(Map<String, dynamic> m) => SupportMessage(
        id: m['id'] as String,
        senderId: m['sender_id'] as String,
        body: (m['body'] as String?) ?? '',
        isAdmin: (m['is_admin'] as bool?) ?? false,
        attachmentPath: m['attachment_path'] as String?,
        attachmentName: m['attachment_name'] as String?,
        createdAt:
            DateTime.tryParse((m['created_at'] ?? '').toString())?.toLocal() ??
                DateTime.now(),
      );
}

class SupportRepository {
  SupportRepository._();

  static SupabaseClient get _c => Supabase.instance.client;

  /// My tickets (student) or every ticket (admin).
  /// Admin badge: number of distinct people whose open ticket is waiting
  /// for an admin reply (no messages yet, or the last message is theirs).
  static Future<int> awaitingAdminCount() async {
    final tickets = await _c
        .from('support_tickets')
        .select('id, user_id, status')
        .eq('tenant_id', TenantContext.id)
        .inFilter('status', ['new', 'in_progress', 'waiting_user']);
    if (tickets.isEmpty) return 0;
    final ids = [for (final t in tickets) t['id'] as String];
    final msgs = await _c
        .from('support_messages')
        .select('ticket_id, is_admin, created_at')
        .inFilter('ticket_id', ids)
        .order('created_at', ascending: false)
        .limit(1000).timeout(const Duration(seconds: 20));
    final lastAdmin = <String, bool>{};
    for (final m in msgs) {
      lastAdmin.putIfAbsent(m['ticket_id'] as String, () => m['is_admin'] == true);
    }
    final people = <String>{};
    for (final t in tickets) {
      if (lastAdmin[t['id']] != true) people.add(t['user_id'] as String);
    }
    return people.length;
  }

  static Future<List<SupportTicket>> fetchTickets({bool admin = false}) async {
    if (admin) {
      final rows = await _c
          .from('support_tickets')
          .select('*, profiles(full_name)')
          .eq('tenant_id', TenantContext.id)
          .order('updated_at', ascending: false)
          .limit(200).timeout(const Duration(seconds: 20));
      // Keep a copy on the device, so the admin list opens without a spinner.
      DiskCache.save('admin_tickets', [
        for (final m in rows) Map<String, dynamic>.from(m as Map),
      ]);
      return rows.map(SupportTicket.fromMap).toList();
    }
    final rows = await _c
        .from('support_tickets')
        .select()
        .eq('tenant_id', TenantContext.id)
        .order('updated_at', ascending: false)
        .limit(100).timeout(const Duration(seconds: 20));
    // Keep a copy on the device so the list shows at once on a cold start
    // and when there is no connection.
    DiskCache.save('tickets', [
      for (final m in rows) Map<String, dynamic>.from(m as Map),
    ]);
    return rows.map(SupportTicket.fromMap).toList();
  }

  /// The device copy of the admin ticket list.
  static Future<List<SupportTicket>> savedAdminTickets() async {
    final rows = await DiskCache.load('admin_tickets');
    if (rows.isEmpty) return const [];
    final out = <SupportTicket>[];
    for (final m in rows) {
      try {
        out.add(SupportTicket.fromMap(m));
      } catch (_) {}
    }
    return out;
  }

  /// The device copy of my tickets.
  static Future<List<SupportTicket>> savedTickets() async {
    final rows = await DiskCache.load('tickets');
    if (rows.isEmpty) return const [];
    final out = <SupportTicket>[];
    for (final m in rows) {
      try {
        out.add(SupportTicket.fromMap(m));
      } catch (_) {}
    }
    return out;
  }

  static Future<String> createTicket(
      String subject, String body, String category) async {
    ScopedCache.invalidateAll();
    final uid = _c.auth.currentUser!.id;
    final row = await _c
        .from('support_tickets')
        .insert({
          'user_id': uid,
          'subject': subject,
          'category': category,
          'tenant_id': TenantContext.id,
        })
        .select('id')
        .single();
    final id = row['id'] as String;
    // The ticket row exists the moment the first insert returns, so the message
    // that goes with it is the only thing standing between the student and an
    // empty ticket in the staff queue. A blip between the two writes is the
    // common failure and a retry that works leaves nothing behind.
    Future<void> writeMessage() => _c.from('support_messages').insert({
          'ticket_id': id,
          'sender_id': uid,
          'body': body,
          'is_admin': false,
        });
    // A write whose answer was lost on the way back did land. Retrying that
    // blindly would post the student's question twice, so the thread is read
    // before any retry decides it failed.
    Future<bool> landed() async {
      try {
        final rows = await _c
            .from('support_messages')
            .select('body')
            .eq('ticket_id', id)
            .limit(5);
        return rows.any((r) => '${r['body']}'.trim() == body.trim());
      } catch (_) {
        return false;
      }
    }

    try {
      await writeMessage();
    } catch (_) {
      if (await landed()) return id;
      try {
        await writeMessage();
      } catch (_) {
        if (await landed()) return id;
        // Still nothing written: the student sees an error and sends again,
        // which would leave a second ticket. A student can update their own
        // ticket even though they cannot delete it, so the empty one is closed
        // instead of sitting in the queue as new.
        try {
          await _c
              .from('support_tickets')
              .update({'status': 'closed'}).eq('id', id);
        } catch (_) {}
        rethrow;
      }
    }
    return id;
  }

  static Future<List<SupportMessage>> fetchMessages(String ticketId) async {
    final rows = await _c
        .from('support_messages')
        .select()
        .eq('ticket_id', ticketId)
        .order('created_at');
    final list = rows.map(SupportMessage.fromMap).toList();
    // Keep a copy of the thread on the device, so opening a ticket with no
    // connection still shows the conversation.
    DiskCache.save('ticket_$ticketId', [
      for (final m in rows) Map<String, dynamic>.from(m as Map),
    ]);
    // Oldest first; on equal timestamps the student's message comes first.
    final indexed = list.asMap().entries.toList()
      ..sort((a, b) {
        final c = a.value.createdAt.compareTo(b.value.createdAt);
        if (c != 0) return c;
        if (a.value.isAdmin != b.value.isAdmin) return a.value.isAdmin ? 1 : -1;
        return a.key.compareTo(b.key);
      });
    return [for (final e in indexed) e.value];
  }

  /// The device copy of one ticket's thread.
  static Future<List<SupportMessage>> savedMessages(String ticketId) async {
    final rows = await DiskCache.load('ticket_$ticketId');
    if (rows.isEmpty) return const [];
    final out = <SupportMessage>[];
    for (final m in rows) {
      try {
        out.add(SupportMessage.fromMap(m));
      } catch (_) {}
    }
    return out;
  }

  /// Reply on a ticket. Admins also mark it in_progress and notify the
  /// student; students replying set it back to new.
  /// Sends a reply and returns the ticket status the server now holds, or null
  /// when the ticket row cannot be read back. The status is read rather than
  /// assumed: an update that a row rule filters out matches nothing and still
  /// reports success, and the screen used to paint the new status anyway - the
  /// student saw "new" while the admin's queue still said "waiting for user",
  /// so the reply was never picked up.
  static Future<String?> reply({
    required SupportTicket ticket,
    required String body,
    required bool asAdmin,
    String? fileName,
    List<int>? fileBytes,
  }) async {
    ScopedCache.invalidateAll();
    final uid = _c.auth.currentUser!.id;
    String? path;
    if (fileBytes != null && fileName != null) {
      final dot = fileName.lastIndexOf('.');
      final ext = dot > 0 && fileName.length - dot <= 6
          ? fileName.substring(dot).replaceAll(RegExp(r'[^A-Za-z0-9.]'), '')
          : '';
      path =
          '${ticket.id}/${DateTime.now().millisecondsSinceEpoch}$ext';
      await _c.storage
          .from('ticket-files')
          .uploadBinary(path, Uint8List.fromList(fileBytes));
    }
    await _c.from('support_messages').insert({
      'ticket_id': ticket.id,
      'sender_id': uid,
      'body': body,
      'is_admin': asAdmin,
      if (path != null) 'attachment_path': path,
      if (path != null) 'attachment_name': fileName,
    });
    final moved = await _c.from('support_tickets').update({
      'status': asAdmin ? 'waiting_user' : 'new',
      'updated_at': DateTime.now().toIso8601String(),
    }).eq('id', ticket.id).select('status');
    String? nowStatus;
    if ((moved as List).isNotEmpty) {
      nowStatus = '${(moved.first as Map)['status']}';
    } else {
      // The update was filtered: read what the queue actually says.
      final back = await _c
          .from('support_tickets')
          .select('status')
          .eq('id', ticket.id)
          .limit(1);
      if (back.isNotEmpty) nowStatus = '${back.first['status']}';
    }
    if (asAdmin) {
      try {
        await _c.from('notifications').insert({
          'user_id': ticket.userId,
          'title': 'رد جديد من الدعم',
          'body': ticket.subject,
          'type': 'general',
          'tenant_id': TenantContext.id,
        });
      } catch (_) {}
    }
    return nowStatus;
  }

  static Future<String> signedAttachmentUrl(String path) =>
      _c.storage.from('ticket-files').createSignedUrl(path, 600);

  /// Sets a ticket's status and throws when the server took nothing, so the
  /// screen does not show a ticket as closed while the row still says open.
  static Future<void> setStatus(String ticketId, String status) async {
    ScopedCache.invalidateAll();
    final rows = await _c.from('support_tickets').update({
      'status': status,
      'updated_at': DateTime.now().toIso8601String(),
    }).eq('id', ticketId).select('id');
    if ((rows as List).isEmpty) {
      throw Exception('ticket status not saved');
    }
  }
}
