import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import 'data/admin_tools_repo.dart';
import 'server_import.dart';

/// Keeps server import jobs moving while the app is open, and says when one
/// finishes.
///
/// The database does the work, but only the app asks it for the next batch, and
/// until now only the imports screen did that, so leaving that screen stalled a
/// running import until somebody opened it again. This runs from the app shell
/// for admins, so a job keeps moving while they are elsewhere in the app, and a
/// finished job announces itself once, wherever they are.
class ImportWatcher {
  ImportWatcher._();

  static Timer? _t;
  static bool _busy = false;
  static bool _started = false;

  /// Jobs already announced, so a finished job does not repeat itself.
  static final Set<String> _told = <String>{};

  static void start() {
    if (_started) return;
    _started = true;
    _t = Timer.periodic(const Duration(seconds: 45), (_) => _tick());
    _tick();
  }

  static void stop() {
    _t?.cancel();
    _t = null;
    _started = false;
  }

  static void _say(String msg) {
    final key = AdminToolsRepository.messengerKey;
    final ctx = key.currentContext;
    if (ctx == null) return;
    key.currentState?.showSnackBar(SnackBar(content: Text(msg)));
  }

  static Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    try {
      var pending = false;
      final jobs = await ServerImport.list();
      for (final j in jobs) {
        final st = '${j['status']}';
        final id = '${j['id']}';
        if (st == 'running' || st == 'queued') pending = true;
        if ((st == 'done' || st == 'error') && _told.add(id)) _announce(j, st);
      }
      try {
        final lists = await ServerPlaylist.list();
        for (final j in lists) {
          final st = '${j['status']}';
          final id = 'pl:${j['id']}';
          if (st == 'running' || st == 'queued') pending = true;
          if ((st == 'done' || st == 'error' || st == 'stopped') &&
              _told.add(id)) {
            _announce(j, st);
          }
        }
      } catch (_) {
        // The playlist part is optional; the plain job list above still runs.
      }
      if (pending) unawaited(ServerImport.kick());
    } catch (_) {
      // Offline or signed out: try again on the next tick.
    } finally {
      _busy = false;
    }
  }

  static void _announce(Map<String, dynamic> j, String status) {
    final ctx = AdminToolsRepository.messengerKey.currentContext;
    if (ctx == null) return;
    final s = S.of(ctx);
    final title = '${j['title'] ?? ''}'.trim();
    final done = (j['done'] as num?)?.toInt() ?? 0;
    final failed = (j['failed'] as num?)?.toInt() ?? 0;
    final who = title.isEmpty ? '${j['kind'] ?? ''}' : title;
    if (status == 'done') {
      _say(s
          .t('imp_done_msg')
          .replaceAll('{t}', who)
          .replaceAll('{n}', '$done')
          .replaceAll('{f}', '$failed'));
    } else if (status == 'stopped') {
      _say(s.t('imp_stopped_msg').replaceAll('{t}', who));
    } else {
      _say(s.t('imp_failed_msg').replaceAll('{t}', who));
    }
  }
}
