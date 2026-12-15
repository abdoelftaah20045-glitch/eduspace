import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n.dart';
import '../../core/youtube_channel.dart';

/// Admin: connect this organization's own YouTube channel so lesson videos can
/// be uploaded from the app.
///
/// The connection is Google's device flow: the app shows a short code and a URL,
/// the admin approves once on any browser, and the function keeps the resulting
/// token. The app never sees the token itself.
class AdminYoutubeScreen extends StatefulWidget {
  const AdminYoutubeScreen({super.key});

  @override
  State<AdminYoutubeScreen> createState() => _AdminYoutubeScreenState();
}

class _AdminYoutubeScreenState extends State<AdminYoutubeScreen> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  bool _connected = false;
  String? _channel;
  // The live code, while waiting for him to approve on the other device.
  String? _code;
  String? _verifyUrl;
  String? _deviceCode;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await YoutubeChannel.status();
      if (!mounted) return;
      setState(() {
        _connected = r['connected'] == true;
        final t = '${r['channel_title'] ?? ''}'.trim();
        _channel = t.isEmpty ? null : t;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = S.of(context).t('yt_not_set_up');
      });
    }
  }

  String _reason(Map<String, dynamic> r) {
    final s = S.of(context);
    final e = '${r['error'] ?? ''}';
    if (e == 'not_configured' || e.isEmpty) return s.t('yt_not_set_up');
    if (e == 'not_admin') return s.t('yt_not_admin');
    if (e == 'expired_token') return s.t('yt_code_expired');
    if (e == 'access_denied') return s.t('yt_denied');
    if (e == 'invalid_grant') return s.t('yt_reconnect_needed');
    return '${s.t('yt_failed')} ($e)';
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await YoutubeChannel.start();
      if (!mounted) return;
      if (r['user_code'] == null) {
        setState(() {
          _busy = false;
          _error = _reason(r);
        });
        return;
      }
      setState(() {
        _busy = false;
        _code = '${r['user_code']}';
        _verifyUrl = '${r['verification_url'] ?? 'https://www.google.com/device'}';
        _deviceCode = '${r['device_code']}';
      });
      final every = (r['interval'] as num?)?.toInt() ?? 5;
      final seconds = (r['expires_in'] as num?)?.toInt() ?? 1800;
      _startPolling(every, seconds);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = S.of(context).t('yt_not_set_up');
      });
    }
  }

  void _startPolling(int everySeconds, int expiresIn) {
    _poll?.cancel();
    final until = DateTime.now().add(Duration(seconds: expiresIn));
    _poll = Timer.periodic(Duration(seconds: everySeconds < 5 ? 5 : everySeconds),
        (t) async {
      if (!mounted) return;
      if (DateTime.now().isAfter(until)) {
        t.cancel();
        setState(() {
          _code = null;
          _deviceCode = null;
          _error = S.of(context).t('yt_code_expired');
        });
        return;
      }
      final dc = _deviceCode;
      if (dc == null) return;
      try {
        final r = await YoutubeChannel.poll(dc);
        if (!mounted) return;
        if (r['pending'] == true) return;
        if (r['ok'] == true) {
          t.cancel();
          final name = '${r['channel_title'] ?? ''}'.trim();
          setState(() {
            _code = null;
            _deviceCode = null;
            _connected = true;
            _channel = name.isEmpty ? null : name;
          });
          return;
        }
        t.cancel();
        setState(() {
          _code = null;
          _deviceCode = null;
          _error = _reason(r);
        });
      } catch (_) {
        // A failed poll is not a failed connection: keep waiting.
      }
    });
  }

  Future<void> _disconnect() async {
    final s = S.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('yt_disconnect')),
        content: Text(s.t('yt_disconnect_q')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('yt_disconnect'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final r = await YoutubeChannel.disconnect();
      if (!mounted) return;
      if (r['ok'] == true) {
        setState(() {
          _connected = false;
          _channel = null;
          _error = null;
        });
      } else {
        // Say what happened instead of looking disconnected when it is not.
        setState(
            () => _error = '${s.t('yt_revoke_failed')} (${r['error'] ?? ''})');
      }
    } catch (_) {
      if (mounted) setState(() => _error = s.t('yt_revoke_failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('yt_admin_title'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Icon(
                            _connected
                                ? Icons.check_circle
                                : Icons.error_outline,
                            color: _connected ? Colors.green : scheme.error),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _connected
                                ? '${s.t('yt_connected')}${_channel == null ? '' : ': $_channel'}'
                                : s.t('yt_not_connected'),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 8),
                      Text(s.t('yt_help')),
                      if (!_connected) ...[
                        const SizedBox(height: 10),
                        // Said before the code appears, so the choice is his
                        // and it is visible at the moment it matters.
                        Row(crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.info_outline,
                                  size: 16, color: scheme.onSurfaceVariant),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(s.t('yt_unlisted_note'),
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: scheme.onSurfaceVariant)),
                              ),
                            ]),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 10),
                        Text(_error!,
                            style: TextStyle(color: scheme.error, fontSize: 13)),
                      ],
                      if (_code != null) ...[
                        const SizedBox(height: 16),
                        Text(s.t('yt_code_label'),
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Row(children: [
                          SelectableText(_code!,
                              style: const TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 2)),
                          const SizedBox(width: 10),
                          IconButton(
                            icon: const Icon(Icons.copy_all_outlined),
                            tooltip: s.t('copy'),
                            onPressed: () =>
                                Clipboard.setData(ClipboardData(text: _code!)),
                          ),
                        ]),
                        const SizedBox(height: 6),
                        Text(s.t('yt_url_label')),
                        InkWell(
                          onTap: () async {
                            final u = Uri.tryParse(_verifyUrl ?? '');
                            var ok = false;
                            if (u != null) {
                              try {
                                ok = await launchUrl(u,
                                    mode: LaunchMode.externalApplication);
                              } catch (_) {
                                ok = false;
                              }
                            }
                            // The verification cannot finish in the app, so a
                            // link that will not open leaves the admin waiting
                            // on a spinner with no reason given.
                            if (!ok && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(s.t('generic_error'))));
                            }
                          },
                          child: Text(_verifyUrl ?? '',
                              style: TextStyle(
                                  color: scheme.primary,
                                  decoration: TextDecoration.underline)),
                        ),
                        const SizedBox(height: 10),
                        const LinearProgressIndicator(),
                        const SizedBox(height: 6),
                        Text(s.t('yt_waiting'),
                            style: const TextStyle(fontSize: 12)),
                      ],
                      const SizedBox(height: 16),
                      Row(children: [
                        if (!_connected)
                          FilledButton(
                            onPressed:
                                (_busy || _code != null) ? null : _connect,
                            child: Text(s.t('yt_connect')),
                          ),
                        if (_connected)
                          OutlinedButton(
                            onPressed: _busy ? null : _disconnect,
                            child: Text(s.t('yt_disconnect')),
                          ),
                      ]),
                    ],
                  ),
                ),
              ),
            ]),
    );
  }
}
