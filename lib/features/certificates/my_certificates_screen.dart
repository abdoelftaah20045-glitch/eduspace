import '../../core/scoped_cache.dart';
import '../../core/maintenance.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/l10n.dart';
import 'certificate_view_screen.dart';
import 'data/certificates_repo.dart';
import 'verify_certificate_screen.dart';

/// "My certificates": every certificate the student earned.
class MyCertificatesScreen extends StatefulWidget {
  const MyCertificatesScreen({super.key});

  @override
  State<MyCertificatesScreen> createState() => _MyCertificatesScreenState();
}

class _MyCertificatesScreenState extends State<MyCertificatesScreen> {
  static final _cache = ScopedCache<List<Certificate>>();
  List<Certificate>? _certs = _cache.get();

  @override
  void initState() {
    super.initState();
    // The device copy fills the page at once; the live list replaces it.
    if (_certs == null) {
      CertificatesRepository.savedMine().then((saved) {
        if (!mounted || saved.isEmpty) return;
        if (_certs != null && _certs!.isNotEmpty) return;
        setState(() {
          _certs = saved;
          _failed = false;
        });
      }).catchError((_) {});
    }
    if (!_cache.fresh(const Duration(minutes: 5))) _load();
  }

  bool _failed = false;

  Future<void> _load() async {
    try {
      final certs = await CertificatesRepository.fetchMine();
      _cache.set(certs);
      if (mounted) {
        setState(() {
          _certs = certs;
          _failed = false;
        });
      }
    } catch (_) {
      // A failed load is not "no certificates".
      if (mounted) {
        setState(() {
          _certs ??= const [];
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      MaintenanceGate(pageKey: 'certificates', child: Builder(builder: _mtBuild));

  Widget _mtBuild(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('my_certificates')),
        actions: [
          IconButton(
            tooltip: s.t('verify_certificate_title'),
            icon: const Icon(Icons.verified_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => const VerifyCertificateScreen()),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _certs == null
            ? const Center(child: CircularProgressIndicator())
            : _certs!.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(32),
                    children: [
                      const SizedBox(height: 80),
                      Icon(
                          _failed
                              ? Icons.error_outline
                              : Icons.workspace_premium_outlined,
                          size: 56,
                          color: Colors.grey),
                      const SizedBox(height: 12),
                      Center(
                        child: Text(
                          s.t(_failed ? 'generic_error' : 'no_certificates'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.grey),
                        ),
                      ),
                      if (_failed)
                        Center(
                          child: TextButton(
                              onPressed: _load, child: Text(s.t('retry'))),
                        ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
                    itemCount: groupCertsByCourse(_certs!).length,
                    itemBuilder: (context, i) {
                      final group = groupCertsByCourse(_certs!)[i];
                      final c = pickCertLang(group, 'en');
                      return Card(
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: c.isValid
                                ? theme.colorScheme.primary
                                : Colors.grey,
                            child: const Icon(Icons.workspace_premium,
                                color: Colors.white),
                          ),
                          title: Text(
                            c.courseTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${group.map((x) => x.lang == 'ar' ? s.t('lang_arabic') : s.t('lang_english')).join(' / ')}  ·  ${c.certificateNumber}\n'
                            '${DateFormat('d MMM y', s.locale.languageCode).format(c.issuedAt)}'
                            '${c.isValid ? '' : ' · ${s.t('status_cancelled')}'}',
                          ),
                          isThreeLine: true,
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => CertificateViewScreen(cert: c, siblings: group),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}
