import '../../core/net_stats.dart';
import 'dart:async';
import '../../core/push_service.dart';
import '../../core/cached_avatar.dart';
import '../../core/maintenance.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/empty_illustration.dart';
import '../../core/image_carousel.dart';
import '../../core/l10n.dart';
import 'data/notifications_repo.dart';
import 'notification_router.dart';

/// In-app notifications: search, All/Unread filter, mark-all-read, grouped
/// by Today / Yesterday / date (per the user's design reference).
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _search = TextEditingController();
  List<AppNotification>? _items;
  bool _unreadOnly = false;

  @override
  void initState() {
    super.initState();
    // The device copy fills the list at once; the live list replaces it.
    if (_items == null) {
      NotificationsRepository.savedMine().then((saved) {
        if (!mounted || saved.isEmpty) return;
        if (_items != null && _items!.isNotEmpty) return;
        setState(() => _items = saved);
      }).catchError((_) {});
    }
    _load();
    PushService.arrived.addListener(_load);
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => _load());
  }

  Timer? _poll;

  @override
  void dispose() {
    _poll?.cancel();
    PushService.arrived.removeListener(_load);
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() => NetStats.scope('notifications', _loadZ);

  bool _failed = false;

  Future<void> _loadZ() async {
    try {
      final items = await NotificationsRepository.fetchMine();
      if (mounted) {
        setState(() {
          _items = items;
          _failed = false;
        });
      }
    } catch (_) {
      // A failed load is not "no notifications".
      if (mounted) {
        setState(() {
          _items ??= const [];
          _failed = true;
        });
      }
    }
  }

  List<AppNotification> get _filtered {
    final items = _items ?? const <AppNotification>[];
    final q = _search.text.trim();
    return items.where((n) {
      if (_unreadOnly && n.isRead) return false;
      if (q.isNotEmpty && !n.title.contains(q) && !n.body.contains(q)) {
        return false;
      }
      return true;
    }).toList();
  }

  (Color, IconData) _styleFor(String type) => switch (type) {
        'exam' => (const Color(0xFF7C4DFF), Icons.quiz_outlined),
        'assignment' => (const Color(0xFFFF9800), Icons.assignment_outlined),
        'certificate' => (const Color(0xFFC9A227), Icons.workspace_premium),
        'course' => (const Color(0xFF26A69A), Icons.menu_book_outlined),
        'live' => (const Color(0xFFEF5350), Icons.video_camera_front_outlined),
        _ => (const Color(0xFF42A5F5), Icons.notifications_outlined),
      };

  /// Builds rows with Today / Yesterday / date group headers.
  List<Widget> _grouped(S s, ThemeData theme) {
    final items = _filtered;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final rows = <Widget>[];
    String? lastHeader;
    for (final n in items) {
      final day = DateTime(n.createdAt.year, n.createdAt.month, n.createdAt.day);
      final header = day == today
          ? s.t('today')
          : day == yesterday
              ? s.t('yesterday')
              : DateFormat('EEEE, d MMMM y', s.locale.languageCode)
                  .format(n.createdAt);
      if (header != lastHeader) {
        lastHeader = header;
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
          child: Text(header,
              style: theme.textTheme.labelLarge
                  ?.copyWith(color: theme.colorScheme.primary)),
        ));
      }
      rows.add(_tile(n, s, theme));
    }
    return rows;
  }

  /// A few notifications are written by the app itself with a fixed title in
  /// the sender's language; those get the reader's language instead.
  String _title(S s, String raw) {
    switch (raw.trim()) {
      case 'تم تقييم تكليفك':
        return s.t('notif_graded');
      case 'رد جديد من الدعم':
        return s.t('notif_support_reply');
    }
    return raw;
  }

  Widget _tile(AppNotification n, S s, ThemeData theme) {
    final (color, icon) = _styleFor(n.type);
    return Material(
      color: n.isRead
          ? null
          : theme.colorScheme.primary.withValues(alpha: .05),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor:
              n.isRead ? Colors.grey.withValues(alpha: .18) : color.withValues(alpha: .16),
          child: Icon(icon,
              color: n.isRead ? Colors.grey : color, size: 20),
        ),
        title: Text(
          _title(s, n.title),
          style: TextStyle(
              fontWeight: n.isRead ? FontWeight.normal : FontWeight.bold),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (n.body.isNotEmpty)
              Text(n.body, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (n.images.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: CachedImage(n.images.first,
                      height: 90, width: 160, fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                ),
              ),
            Text(
              DateFormat('h:mm a', s.locale.languageCode).format(n.createdAt),
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        trailing: n.isRead
            ? null
            : Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    shape: BoxShape.circle),
              ),
        onTap: () async {
          if (!n.isRead) {
            try {
              await NotificationsRepository.markRead(n.id);
            } catch (_) {
              // The dot stays, so say why it did not clear instead of leaving a
              // tap that appears to do nothing.
              if (mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(content: Text(S.of(context).t('generic_error'))));
              }
            }
            if (!mounted) return;
            _load();
          }
          if (!mounted) return;
          if (openNotificationTarget(
              context: context, type: n.type, title: n.title, data: n.data)) {
            return;
          }
          showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (ctx) => SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_title(s, n.title),
                        style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    if (n.images.isNotEmpty) ...[
                      ImageCarousel(urls: n.images),
                      const SizedBox(height: 12),
                    ],
                    Text(n.body),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      MaintenanceGate(pageKey: 'notifications', child: Builder(builder: _mtBuild));

  Widget _mtBuild(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final hasUnread = (_items ?? []).any((n) => !n.isRead);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('notifications')),
        actions: [
          if (hasUnread)
            TextButton(
              onPressed: () async {
                // Read before the await: after it the build context is only
                // usable behind a guard the analyzer cannot see through here.
                final messenger = ScaffoldMessenger.maybeOf(context);
                final failed = S.of(context).t('generic_error');
                try {
                  final changed =
                      await NotificationsRepository.markAllRead();
                  // The button only shows while something is unread, so zero
                  // changed rows means the server took nothing: say so instead
                  // of leaving the tap looking dead.
                  if (changed == 0 && hasUnread) {
                    messenger?.showSnackBar(SnackBar(content: Text(failed)));
                  }
                } catch (_) {
                  messenger?.showSnackBar(SnackBar(content: Text(failed)));
                }
                await _load();
              },
              child: Text(s.t('mark_all_read')),
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(104),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: s.t('search_label'),
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Row(
                  children: [
                    ChoiceChip(
                      label: Text(s.t('filter_all')),
                      selected: !_unreadOnly,
                      onSelected: (_) =>
                          setState(() => _unreadOnly = false),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text(s.t('unread_label')),
                      selected: _unreadOnly,
                      onSelected: (_) => setState(() => _unreadOnly = true),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _items == null
            ? const Center(child: CircularProgressIndicator())
            : _filtered.isEmpty
                ? (_failed
                    ? ListView(children: [
                        const SizedBox(height: 90),
                        Center(
                          child: EmptyIllustration(
                              icon: Icons.error_outline,
                              text: s.t('generic_error')),
                        ),
                        Center(
                          child: TextButton(
                              onPressed: _load, child: Text(s.t('retry'))),
                        ),
                      ])
                    : ListView(
                        children: [
                          const SizedBox(height: 90),
                          Center(
                            child: EmptyIllustration(
                                icon: Icons.notifications_none,
                                text: s.t('no_notifications')),
                          ),
                        ],
                      ))
                : ListView(children: _grouped(s, theme)),
      ),
    );
  }
}
