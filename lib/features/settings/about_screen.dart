import 'package:flutter/material.dart';
import '../../core/app_logo.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n.dart';
import '../../core/updater.dart';


class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  /// A phone with no mail app answers false and nothing opens: say so instead of
  /// leaving the tap looking dead.
  Future<void> _mail(BuildContext context, String to) async {
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse('mailto:$to'),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).t('generic_error'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('about_app'))),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
        children: [
          const SizedBox(height: 12),
          const Center(
            child: AppLogo(size: 84),
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(s.t('app_name'),
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold)),
          ),
          Center(child: Text('${s.t('app_version')} 0.2.0 (build $kAppBuild)')),
          if (kAppCommit.isNotEmpty)
            Center(
                child: Text(
                    '${s.t('about_update_no')} ${kAppCommit.length > 7 ? kAppCommit.substring(0, 7) : kAppCommit}',
                    style: const TextStyle(fontWeight: FontWeight.w700))),
          if (kAppVersionCode > 0)
            Center(
                child: Text(
                    '${s.t('about_base_version')} $kAppVersionCode')),
          const SizedBox(height: 8),
          Center(child: Text(s.t('about_legalese'), textAlign: TextAlign.center)),
          const SizedBox(height: 20),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(s.t('terms_label')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: Text(s.t('terms_label')),
                content: Text(s.t('about_legalese')),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: Text(s.t('privacy_label')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: Text(s.t('privacy_label')),
                content: Text(s.t('about_legalese')),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.gavel_outlined),
            title: Text(s.t('licenses')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showLicensePage(
                context: context, applicationName: s.t('app_name')),
          ),
          ListTile(
            leading: const Icon(Icons.mail_outline),
            title: Text(s.t('contact_us')),
            subtitle: const Text('abdoelftaah20045@gmail.com'),
            onTap: () => _mail(context, 'abdoelftaah20045@gmail.com'),
          ),
        ],
      ),
    );
  }
}
