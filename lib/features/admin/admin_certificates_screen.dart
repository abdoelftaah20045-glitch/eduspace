import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/l10n.dart';
import 'certificate_settings_screen.dart';
import 'data/admin_panel_repo.dart';
import 'data/admin_cache.dart';
import 'data/admin_tools_repo.dart';

/// Admin: all issued certificates - search and cancel with a reason.
class AdminCertificatesScreen extends StatefulWidget {
  const AdminCertificatesScreen({super.key});

  @override
  State<AdminCertificatesScreen> createState() =>
      _AdminCertificatesScreenState();
}

class _AdminCertificatesScreenState extends State<AdminCertificatesScreen> {
  final _search = TextEditingController();
  List<Map<String, dynamic>>? _certs;
  Timer? _deb;
  // One query per pause in typing, and only the newest answer may paint: on a
  // slow connection the results for the first letters can land after the ones
  // for the whole word and overwrite them.
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _load();
    _warm();
  }

  /// Shows the last saved list straight away, before the network answers.
  Future<void> _warm() async {
    if (_search.text.trim().isNotEmpty || _certs != null) return;
    final saved = await AdminCache.load('certificates');
    if (!mounted || _certs != null) return;
    if (saved.isNotEmpty) setState(() => _certs = saved);
  }

  @override
  void dispose() {
    _deb?.cancel();
    _search.dispose();
    super.dispose();
  }

  /// The same 350 ms the other search screens wait, so a word is one query.
  void _searchChanged() {
    _deb?.cancel();
    _deb = Timer(const Duration(milliseconds: 350), _load);
  }

  Future<void> _load() async {
    if (!mounted) return;
    final seq = ++_loadSeq;
    try {
      final certs =
          await AdminPanelRepository.fetchCertificates(query: _search.text);
      if (seq != _loadSeq) return;
      if (_search.text.trim().isEmpty) AdminCache.save('certificates', certs);
      if (mounted) setState(() => _certs = certs);
    } catch (_) {
      if (mounted && seq == _loadSeq) {
        setState(() => _certs ??= const []);
        // Say it failed instead of leaving an empty list that looks like no data.
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(S.of(context).t('generic_error'))));
      }
    }
  }

  Future<void> _reissue(Map<String, dynamic> cert) async {
    final s = S.of(context);
    final who = '${cert['student_name'] ?? ''}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('cert_reissue')),
        content: Text(s.t('cert_reissue_q').replaceAll('{n}', who)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('cert_reissue'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final uid = '${cert['user_id'] ?? ''}';
      final fresh = uid.isEmpty
          ? null
          : await AdminPanelRepository.currentProfileName(uid);
      await AdminPanelRepository.reissueCertificate(cert['id'] as String,
          studentName: fresh);
      await AdminToolsRepository.log('certificate.reissue',
          entity: 'certificates',
          entityId: '${cert['id']}',
          details: {
            'number': '${cert['certificate_number'] ?? ''}',
            'name_from': who,
            'name_to': fresh ?? who,
          });
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.t('cert_reissued'))));
      await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
    }
  }

  Future<void> _cancel(Map<String, dynamic> cert) async {
    final s = S.of(context);
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => const _CancelDialog(),
    );
    if (reason == null || reason.trim().isEmpty) return;
    try {
      await AdminPanelRepository.cancelCertificate(
          cert['id'] as String, reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.t('certificate_cancelled'))));
      await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('pref_certificates')),
        actions: [
          IconButton(
            tooltip: s.t('cert_settings'),
            icon: const Icon(Icons.tune),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const CertificateSettingsScreen())),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                hintText: s.t('search_users'),
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: (_) => _searchChanged(),
            ),
          ),
          Expanded(
            child: _certs == null
                ? const Center(child: CircularProgressIndicator())
                : _certs!.isEmpty
                    ? Center(child: Text(s.t('no_certificates')))
                    : RefreshIndicator(onRefresh: _load, child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                        itemCount: _certs!.length,
                        itemBuilder: (context, i) {
                          final c = _certs![i];
                          final status = (c['status'] as String?) ?? 'valid';
                          final issued = DateTime.tryParse(
                                  (c['issued_at'] ?? '').toString())
                              ?.toLocal();
                          return Card(
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              leading: Icon(
                                Icons.workspace_premium,
                                color: status == 'valid' ? null : Colors.grey,
                              ),
                              title: Text(
                                (c['student_name'] as String?) ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style:
                                    const TextStyle(fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text(
                                '${c['course_title'] ?? ''}\n'
                                '${c['certificate_number'] ?? ''} · '
                                '${status == 'valid' ? s.t('status_valid') : s.t('status_cancelled')}'
                                '${issued == null ? '' : ' · ${DateFormat('d MMM y', s.locale.languageCode).format(issued)}'}'
                                '${(c['cancel_reason'] as String?)?.isNotEmpty == true ? '\n${c['cancel_reason']}' : ''}',
                              ),
                              isThreeLine: true,
                              trailing: status == 'valid'
                                  ? IconButton(
                                      tooltip: s.t('cancel_certificate'),
                                      icon: const Icon(Icons.block,
                                          color: Colors.red),
                                      onPressed: () => _cancel(c),
                                    )
                                  : IconButton(
                                      tooltip: s.t('cert_reissue'),
                                      icon: const Icon(Icons.refresh),
                                      onPressed: () => _reissue(c),
                                    ),
                            ),
                          );
                        },
                      )),
          ),
        ],
      ),
    );
  }
}

class _CancelDialog extends StatefulWidget {
  const _CancelDialog();

  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return AlertDialog(
      title: Text(s.t('cancel_certificate')),
      content: TextField(
        controller: _reason,
        decoration: InputDecoration(hintText: s.t('cancel_reason_label')),
        maxLines: 2,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_reason.text),
          child: Text(s.t('save')),
        ),
      ],
    );
  }
}
