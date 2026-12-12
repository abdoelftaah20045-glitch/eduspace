import '../../core/app_state.dart';
import '../../core/profile_cache.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/profile_required.dart';
import '../../core/recovery.dart';
import '../../core/tenant.dart';
import '../profile/edit_profile_screen.dart';
import '../tenancy/data/tenancy_repo.dart';
import '../home/home_shell.dart';
import 'account_status_screen.dart';
import 'login_screen.dart';
import 'onboarding_screen.dart';
import 'set_new_password_screen.dart';

/// Routes by auth state, then by profile status (pending/rejected/suspended).
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  static bool _tenantChecked = false;

  /// The organization stored on the device can belong to the previous account
  /// on this phone: a sign-out resets it, but an expired session or a fresh
  /// install does not, and every list would then filter on an organization this
  /// account is not in. Runs once, without ever delaying the gate.
  static void _checkStoredTenant() {
    if (_tenantChecked) return;
    _tenantChecked = true;
    TenancyRepository.fetchMine().then((mine) {
      if (mine.isEmpty) return;
      final current = TenantContext.instance.currentId.value;
      if (mine.any((m) => m.tenantId == current)) return;
      final pick = mine.firstWhere(
        (m) => m.tenantId == TenantContext.defaultTenantId,
        orElse: () => mine.first,
      );
      TenantContext.instance.setTenant(pick.tenantId, pick.name);
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: recoveryMode,
      builder: (context, recovering, _) {
        // Recovery email link opened the app: always land on the
        // set-new-password screen, even when already signed in.
        if (recovering) return const SetNewPasswordScreen();
        return StreamBuilder<AuthState>(
          stream: Supabase.instance.client.auth.onAuthStateChange,
          builder: (context, snapshot) {
            final session = Supabase.instance.client.auth.currentSession;
            if (session == null) {
              // A sign-out must not leave the organization behind for the next
              // account on this phone (see TenantContext.reset).
              if (snapshot.data?.event == AuthChangeEvent.signedOut) {
                TenantContext.instance.reset();
              }
              return const _UnauthenticatedFlow();
            }
            _checkStoredTenant();
            return const _ProfileStatusLoader();
          },
        );
      },
    );
  }
}

/// Shows the first-run onboarding once, then the login screen.
class _UnauthenticatedFlow extends StatelessWidget {
  const _UnauthenticatedFlow();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: OnboardingScreen.seen(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return snapshot.data! ? const LoginScreen() : const OnboardingScreen();
      },
    );
  }
}

class _ProfileStatusLoader extends StatefulWidget {
  const _ProfileStatusLoader();

  @override
  State<_ProfileStatusLoader> createState() => _ProfileStatusLoaderState();
}

class _ProfileStatusLoaderState extends State<_ProfileStatusLoader> {
  late Future<Map<String, dynamic>?> _future;

  @override
  void initState() {
    super.initState();
    _future = _loadProfile();
  }

  Future<Map<String, dynamic>?> _loadProfile() async {
    Map<String, dynamic>? row;
    try {
      row = await ProfileCache.get();
    } catch (_) {
      row = null;
    }
    // A device that never had a language picked for it follows the profile, so
    // the same person gets the same language on a new phone.
    final code = row?['locale'] as String?;
    if (code != null &&
        !AppState.instance.chosenOnThisDevice &&
        S.supportedLocales.any((l) => l.languageCode == code)) {
      await AppState.instance.setLocale(Locale(code), mirror: false);
    }
    return row;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _future,
      builder: (context, snapshot) {
        final waiting =
            snapshot.connectionState != ConnectionState.done && !snapshot.hasData;
        if (waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        // The profile could not be read at all (no network and nothing saved).
        // Never leave the app on a spinner: say so and offer a retry.
        if (!snapshot.hasData) {
          final s = S.of(context);
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.wifi_off_rounded, size: 44),
                    const SizedBox(height: 12),
                    Text(s.t('gate_unreachable'), textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () =>
                          setState(() => _future = _loadProfile()),
                      child: Text(s.t('retry')),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        final status = snapshot.data?['status'] as String? ?? 'active';
        if (status == 'active') return const _RequiredProfileGate();
        return AccountStatusScreen(
          status: status,
          reason: snapshot.data?['status_reason'] as String?,
        );
      },
    );
  }
}

/// S11: when the admin marked profile fields as required and this account has
/// not filled them, offer the profile form once per app session. Skippable, so
/// nobody is locked out; any error simply opens the app.
class _RequiredProfileGate extends StatefulWidget {
  const _RequiredProfileGate();

  static bool _offered = false;

  @override
  State<_RequiredProfileGate> createState() => _RequiredProfileGateState();
}

class _RequiredProfileGateState extends State<_RequiredProfileGate> {
  late final Future<bool> _needs = _check();
  bool _skipped = false;

  Future<bool> _check() async {
    if (_RequiredProfileGate._offered) return false;
    try {
      final required = await ProfileRequired.required();
      if (required.isEmpty) return false;
      final c = Supabase.instance.client;
      final r = await c
          .from('profiles')
          .select('phone, birth_date, country, governorate, institution, specialization')
          .eq('id', c.auth.currentUser!.id)
          .maybeSingle();
      if (r == null) return false;
      final values = {
        for (final f in ProfileRequired.fields) f: r[f] == null ? '' : '${r[f]}'
      };
      return ProfileRequired.missing(required, values).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _needs,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (!snap.data! || _skipped) return const HomeShell();
        _RequiredProfileGate._offered = true;
        final s = S.of(context);
        return Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(s.t('profile_first_title'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 12),
                  Text(s.t('profile_first_body'), textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: () async {
                      await Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const EditProfileScreen()));
                      if (mounted) setState(() => _skipped = true);
                    },
                    child: Text(s.t('profile_first_go')),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _skipped = true),
                    child: Text(s.t('skip')),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
