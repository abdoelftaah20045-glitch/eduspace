import 'package:flutter/material.dart';
import '../planner/study_planner_screen.dart';
import '../help/help_screen.dart';
import '../performance/performance_screen.dart';
import '../ai/ai_assistant_screen.dart';
import '../leaderboard/leaderboard_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/cached_avatar.dart';
import '../../core/l10n.dart';
import '../admin/admin_panel_screen.dart';
import '../admin/data/admin_repo.dart';
import '../courses/favorites_screen.dart';
import '../courses/courses_screen.dart';
import '../exams/exams_screen.dart';
import '../certificates/my_certificates_screen.dart';
import '../profile/profile_screen.dart';
import '../library/library_screen.dart';
import '../qbank/question_bank_screen.dart';
import '../lives/lives_screen.dart';
import '../discussion/discussion_screen.dart';
import '../notifications/announcements_screen.dart';
import '../notifications/notifications_screen.dart';
import '../schedule/schedule_screen.dart';
import '../settings/about_screen.dart';
import '../../core/remote_ui.dart';
import '../settings/settings_screen.dart';
import '../subscriptions/subscriptions_screen.dart';
import '../support/support_screen.dart';

/// Side drawer with the profile card and the "more" menu (screen 9).
class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key, required this.name, this.avatarUrl});

  final String name;
  final String? avatarUrl;

  void _go(BuildContext context, Widget page) {
    Navigator.of(context).pop();
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  List<Widget> _ordered(
      List<(String, IconData, Widget)> defs,
      Widget Function(IconData, String, Widget) item) {
    final idx = [for (var i = 0; i < defs.length; i++) i]
        .where((i) => RemoteUi.visible('drawer.${defs[i].$1}'))
        .toList();
    idx.sort((a, b) => RemoteUi.order('drawer.${defs[a].$1}', a)
        .compareTo(RemoteUi.order('drawer.${defs[b].$1}', b)));
    return [for (final i in idx) item(defs[i].$2, defs[i].$1, defs[i].$3)];
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final email = Supabase.instance.client.auth.currentUser?.email ?? '';
    Widget item(IconData i, String k, Widget page) => ListTile(
          leading: Icon(i),
          title: Text(s.t(k)),
          onTap: () => _go(context, page),
        );
    return Drawer(
      child: SafeArea(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              color: scheme.primaryContainer,
              child: Row(children: [
                CachedAvatar(
                  url: avatarUrl,
                  radius: 28,
                  backgroundColor: scheme.primaryContainer,
                  fallback: const Icon(Icons.person),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold)),
                      Text(email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
              ]),
            ),
            ..._ordered([
              // His sidebar order starts with these four; they were only
              // reachable from the bottom bar before.
              ('tab_courses', Icons.menu_book_outlined, const CoursesScreen()),
              ('tab_exams', Icons.fact_check_outlined, const ExamsScreen()),
              ('stats_certificates', Icons.school_outlined,
                  const MyCertificatesScreen()),
              ('tab_account', Icons.person, const ProfileScreen()),
              ('qb_title', Icons.quiz_outlined, const QuestionBankScreen()),
              ('sch_title', Icons.event_outlined, const ScheduleScreen()),
              ('planner_title', Icons.checklist_rounded, const StudyPlannerScreen()),
              ('perf_title', Icons.insights_outlined, const PerformanceScreen()),
              ('subs_my_title', Icons.workspace_premium_outlined,
                  const SubscriptionsScreen()),
              ('ai_title', Icons.auto_awesome, const AiAssistantScreen()),
              ('help_title', Icons.help_outline, const HelpScreen()),
              ('lb_title', Icons.emoji_events_outlined, const LeaderboardScreen()),
              ('lv_title', Icons.videocam_outlined, const LivesScreen()),
              ('ann_title', Icons.campaign_outlined, const AnnouncementsScreen()),
              ('mt_page_discussion', Icons.forum_outlined,
                  const DiscussionsHubScreen()),
              ('notifications', Icons.notifications_outlined, const NotificationsScreen()),
              ('dr_library', Icons.folder_outlined, const LibraryScreen()),
              ('dr_favorites', Icons.favorite_border, const FavoritesScreen()),
            ], item),
            const Divider(),
            item(Icons.support_agent_outlined, 'support', const SupportScreen()),
            item(Icons.settings_outlined, 'settings', const SettingsScreen()),
            item(Icons.info_outline, 'dr_about', const AboutScreen()),
            FutureBuilder<bool>(
              future: AdminRepository.hasAdminAccess(),
              builder: (context, snap) => snap.data == true
                  ? item(Icons.admin_panel_settings_outlined, 'dr_admin',
                      const AdminPanelScreen())
                  : const SizedBox.shrink(),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.logout),
              title: Text(s.t('logout')),
              onTap: () async {
                Navigator.of(context).pop();
                await Supabase.instance.client.auth.signOut();
              },
            ),
          ],
        ),
      ),
    );
  }
}
