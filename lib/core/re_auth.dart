import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'l10n.dart';

/// Re-authentication before sensitive operations (spec S49).
///
/// The list of what counts as sensitive is the parent's call: changing the
/// password, changing the account email, deleting the account, changing admin
/// roles or permissions, and anything to do with billing or a paid
/// subscription. Everything else goes through without asking.
///
/// One successful check covers [window], so two sensitive actions in a row ask
/// once rather than twice.
class ReAuth {
  ReAuth._();

  static const Duration window = Duration(minutes: 5);
  static DateTime? _okAt;

  static bool get covered {
    final at = _okAt;
    return at != null && DateTime.now().difference(at) < window;
  }

  /// Forgets the last successful check, for example on sign out.
  static void clear() => _okAt = null;

  /// True when the caller may go ahead: either a check already happened inside
  /// the window, or the user typed their password correctly just now. False
  /// means the user backed out, so the caller must do nothing.
  static Future<bool> confirm(BuildContext context) async {
    if (covered) return true;
    final email = Supabase.instance.client.auth.currentUser?.email;
    if (email == null || email.isEmpty) {
      // Nothing to check against (for example a phone-only account); do not
      // block an action the user cannot verify.
      return true;
    }
    final s = S.of(context);
    final ctl = TextEditingController();
    var busy = false;
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(s.t('reauth_title')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(s.t('reauth_body')),
            const SizedBox(height: 12),
            TextField(
              controller: ctl,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(
                labelText: s.t('password'),
                errorText: error,
              ),
            ),
          ]),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel')),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final p = ctl.text;
                      if (p.isEmpty) return;
                      setState(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        await Supabase.instance.client.auth
                            .signInWithPassword(email: email, password: p);
                        _okAt = DateTime.now();
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (_) {
                        setState(() {
                          busy = false;
                          error = s.t('reauth_wrong');
                        });
                      }
                    },
              child: Text(s.t('reauth_ok')),
            ),
          ],
        ),
      ),
    );
    return ok == true;
  }
}
