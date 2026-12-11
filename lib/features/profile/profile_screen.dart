import '../../core/profile_cache.dart';
import '../../core/remote_ui.dart';
import '../../core/cached_avatar.dart';
import '../../core/maintenance.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/tenant.dart';
import '../admin/admin_panel_screen.dart';
import '../admin/data/admin_repo.dart';
import '../certificates/my_certificates_screen.dart';
import '../courses/favorites_screen.dart';
import '../library/downloads_screen.dart';
import '../library/library_screen.dart';
import 'certs_strip.dart';
import 'courses_strip.dart';
import '../support/support_screen.dart';
import '../settings/settings_screen.dart';
import '../tenancy/select_tenant_screen.dart';
import 'edit_profile_screen.dart';
import 'profile_stats.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  // Last loaded profile: the tab shows it at once, then refreshes.
  static Map<String, dynamic>? _cached;

  static Future<Map<String, dynamic>?>? _busy;

  /// Bumped to rebuild the page after a failed load: the tab is stateless,
  /// so it has no setState of its own.
  static final ValueNotifier<int> _retryTick = ValueNotifier<int>(0);

  /// One request at a time: the tab rebuilds often, and every rebuild used to
  /// fire the profile and admin lookups again.
  Future<Map<String, dynamic>?> _load() {
    final b = _busy;
    if (b != null) return b;
    final f = _loadNow();
    _busy = f;
    f.whenComplete(() {
      if (identical(_busy, f)) _busy = null;
    });
    return f;
  }

  Future<Map<String, dynamic>?> _loadNow() async {
    if (Supabase.instance.client.auth.currentUser == null) return null;
    Future<Map<String, dynamic>?> prof() async {
      try {
        return await ProfileCache.get();
      } catch (_) {
        return null;
      }
    }

    // The profile row and the admin check are independent: ask together.
    final fProfile = prof();
    final fAdmin = AdminRepository.hasAdminAccess();
    final profile = await fProfile;
    final admin = await fAdmin;
    return {...?profile, '_is_admin': admin};
  }

  @override
  Widget build(BuildContext context) =>
      MaintenanceGate(pageKey: 'profile', child: Builder(builder: _mtBuild));

  Widget _mtBuild(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('profile')),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: _retryTick,
        builder: (context, _, __) => FutureBuilder<Map<String, dynamic>?>(
        initialData: _cached ?? ProfileCache.cached,
        future: _load().then((v) {
          _cached = v;
          return v;
        }),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            // Loaded with nothing at all: say so, and let them try again.
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.wifi_off_rounded, size: 40),
                    const SizedBox(height: 12),
                    Text(s.t('gate_unreachable'), textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => _retryTick.value++,
                      child: Text(s.t('retry')),
                    ),
                  ],
                ),
              ),
            );
          }
          final profile = snapshot.data;
          final name = profile?['full_name'] as String? ?? '';
          final email = profile?['email'] as String? ?? '';
          final isAdmin = profile?['_is_admin'] == true;
          final scheme = Theme.of(context).colorScheme;
          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
            children: [
              // Coursera-style flat identity header.
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  border: Border.all(color: scheme.outlineVariant),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    _ProfileAvatar(
                        avatarUrl: profile?['avatar_url'] as String?),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if ((profile?['institution'] as String? ?? '')
                              .isNotEmpty)
                            Text(
                              profile!['institution'] as String,
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                          if (email.isNotEmpty)
                            Text(
                              email,
                              style: TextStyle(
                                color: scheme.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const ProfileStats(),
              const SizedBox(height: 8),
              const CoursesStrip(),
              if ((profile?['bio'] as String? ?? '').isNotEmpty) ...[
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.t('cd_about'),
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 15)),
                        const SizedBox(height: 8),
                        Text(profile!['bio'] as String),
                      ],
                    ),
                  ),
                ),
              ],
              if (((profile?['interests'] as List?) ?? const []).isNotEmpty) ...[
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.t('pf_interests'),
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 15)),
                        const SizedBox(height: 8),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          for (final k in (profile!['interests'] as List))
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                      color: scheme.outlineVariant)),
                              child: Text('$k',
                                  style: const TextStyle(fontSize: 12.5)),
                            ),
                        ]),
                      ],
                    ),
                  ),
                ),
              ],
              const CertsStrip(),
              const SizedBox(height: 8),
              if (RemoteUi.visible('profile.edit')) ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(s.t('edit_profile')),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const EditProfileScreen()),
                ),
              ),
              ValueListenableBuilder<String>(
                valueListenable: TenantContext.instance.currentName,
                builder: (context, tenantName, _) => ListTile(
                  leading: const Icon(Icons.business_outlined),
                  title: Text(s.t('tenant_label')),
                  subtitle: Text(tenantName),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const SelectTenantScreen()),
                  ),
                ),
              ),
              if (RemoteUi.visible('profile.favorites')) ListTile(
                leading: const Icon(Icons.favorite_border),
                title: Text(s.t('favorites')),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const FavoritesScreen()),
                ),
              ),
              if (RemoteUi.visible('profile.certs')) ListTile(
                leading: const Icon(Icons.workspace_premium_outlined),
                title: Text(s.t('my_certificates')),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) => const MyCertificatesScreen()),
                ),
              ),
              // The drawer already offers the panel to staff who hold a scope,
              // and the panel itself shows them only their own tiles. Asking the
              // same question here keeps the two doors agreeing instead of
              // hiding the panel from staff who are allowed in.
              FutureBuilder<bool>(
                future: AdminRepository.hasAdminAccess(),
                builder: (context, access) {
                  if (!isAdmin && access.data != true) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Card(
                    color: Theme.of(context).colorScheme.primary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    child: ListTile(
                      leading: Icon(Icons.admin_panel_settings,
                          color: Theme.of(context).colorScheme.onPrimary,
                          size: 32),
                      title: Text(
                        s.t('admin_panel'),
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.onPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 18),
                      ),
                      trailing: Icon(Icons.arrow_forward_ios,
                          color: Theme.of(context).colorScheme.onPrimary),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const AdminPanelScreen()),
                      ),
                    ),
                  ),
                  );
                },
              ),
              if (RemoteUi.visible('profile.library')) ListTile(
                leading: const Icon(Icons.folder_open),
                title: Text(s.t('library_label')),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const LibraryScreen()),
                ),
              ),
              if (RemoteUi.visible('profile.downloads')) ListTile(
                leading: const Icon(Icons.offline_pin_outlined),
                title: Text(s.t('dl_title')),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DownloadsScreen()),
                ),
              ),
              if (RemoteUi.visible('profile.support')) ListTile(
                leading: const Icon(Icons.support_agent),
                title: Text(s.t('support')),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SupportScreen()),
                ),
              ),
              if (RemoteUi.visible('profile.settings')) ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: Text(s.t('settings')),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.logout),
                title: Text(s.t('logout')),
                onTap: () => Supabase.instance.client.auth.signOut(),
              ),
            ],
          );
        },
        ),
      ),
    );
  }
}

/// Avatar with a camera badge. Tapping opens a gallery/camera sheet, uploads
/// to the public `avatars` bucket under the user's own folder, and saves the
/// public URL (with a cache buster) on profiles.avatar_url.
class _ProfileAvatar extends StatefulWidget {
  const _ProfileAvatar({this.avatarUrl});

  final String? avatarUrl;

  @override
  State<_ProfileAvatar> createState() => _ProfileAvatarState();
}

class _ProfileAvatarState extends State<_ProfileAvatar> {
  String? _url;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _url = widget.avatarUrl;
  }

  Future<void> _pick(ImageSource source) async {
    Navigator.of(context).pop(); // close the sheet
    final picker = ImagePicker();
    final file = await picker.pickImage(
      source: source,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 85,
    );
    if (file == null || !mounted) return;
    setState(() => _busy = true);
    final s = S.of(context);
    try {
      final client = Supabase.instance.client;
      final uid = client.auth.currentUser!.id;
      final bytes = await file.readAsBytes();
      final path = '$uid/avatar.jpg';
      await client.storage.from('avatars').uploadBinary(
            path,
            bytes,
            fileOptions:
                const FileOptions(upsert: true, contentType: 'image/jpeg'),
          );
      final base = client.storage.from('avatars').getPublicUrl(path);
      final url =
          '$base?v=${DateTime.now().millisecondsSinceEpoch}';
      final saved = await client
          .from('profiles')
          .update({'avatar_url': url}).eq('id', uid).select('id');
      // A refused update (a suspended account, for one) used to still say the
      // photo was updated, and the old picture came back on the next load.
      if ((saved as List).isEmpty) {
        throw Exception('avatar not saved');
      }
      ProfileCache.clear();
      if (mounted) {
        setState(() => _url = url);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.t('photo_updated'))),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(s.t('photo_failed'))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _chooseSource() {
    final s = S.of(context);
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(s.t('photo_gallery')),
              onTap: () => _pick(ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(s.t('photo_camera')),
              onTap: () => _pick(ImageSource.camera),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final url = _url;
    return Center(
      child: Stack(
        children: [
          ClipOval(
            child: SizedBox(
              width: 116,
              height: 116,
              child: _busy
                  ? const Center(child: CircularProgressIndicator())
                  : (url == null || url.isEmpty)
                      ? Container(
                          color: Theme.of(context)
                              .colorScheme
                              .primaryContainer,
                          child: Icon(Icons.person,
                              size: 64,
                              color: Theme.of(context).colorScheme.primary))
                      : CachedImage(url,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primaryContainer,
                              child: const Icon(Icons.person, size: 64))),
            ),
          ),
          Positioned(
            bottom: 0,
            right: 0,
            child: Semantics(
              button: true,
              label: s.t('change_photo'),
              child: InkWell(
                onTap: _busy ? null : _chooseSource,
                customBorder: const CircleBorder(),
                child: CircleAvatar(
                  radius: 15,
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  child: const Icon(Icons.photo_camera_outlined,
                      size: 16, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
