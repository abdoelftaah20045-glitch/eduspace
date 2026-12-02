import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Counts requests, downloaded bytes and time per kind of request, so the
/// real cost of a screen can be read off the phone (About, tap the update
/// number 7 times). Sizes are after decompression, so a little above what
/// went over the network.
class NetStats {
  NetStats._();

  static DateTime since = DateTime.now();
  static final Map<String, _Row> _rows = {};
  static final http.Client client = _StatsClient(http.Client());

  static String _key(Uri u) {
    final p = u.path;
    if (p.contains('/rest/v1/rpc/')) {
      return 'rpc:${p.split('/rpc/').last.split('/').first}';
    }
    if (p.contains('/rest/v1/')) {
      return 'db:${p.split('/rest/v1/').last.split('/').first}';
    }
    if (p.contains('/storage/v1/')) return 'storage';
    if (p.contains('/functions/v1/')) {
      return 'fn:${p.split('/functions/v1/').last.split('/').first}';
    }
    if (p.contains('/auth/v1/')) return 'auth';
    return u.host;
  }

  static void _add(String k, int bytes, int ms) {
    final r = _rows.putIfAbsent(k, () => _Row());
    r.n++;
    r.bytes += bytes;
    r.ms += ms;
  }

  /// (kind, requests, bytes, total ms) sorted by bytes, biggest first.
  static List<(String, int, int, int)> snapshot() {
    final keys = _rows.keys.toList()
      ..sort((a, b) => _rows[b]!.bytes.compareTo(_rows[a]!.bytes));
    return [for (final k in keys) (k, _rows[k]!.n, _rows[k]!.bytes, _rows[k]!.ms)];
  }

  static void reset() {
    _rows.clear();
    since = DateTime.now();
  }

  static Future<void> show(BuildContext context) {
    final keys = _rows.keys.toList()
      ..sort((a, b) => _rows[b]!.bytes.compareTo(_rows[a]!.bytes));
    var n = 0, b = 0, ms = 0;
    for (final r in _rows.values) {
      n += r.n;
      b += r.bytes;
      ms += r.ms;
    }
    String mb(int x) => (x / 1048576).toStringAsFixed(2);
    final secs = DateTime.now().difference(since).inSeconds;
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Network'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              Text('since reset: ${secs}s   requests: $n   MB: ${mb(b)}   '
                  'avg ms: ${n == 0 ? 0 : (ms / n).round()}'),
              const Divider(),
              for (final k in keys)
                Text('$k  x${_rows[k]!.n}  ${mb(_rows[k]!.bytes)} MB  '
                    '${(_rows[k]!.ms / _rows[k]!.n).round()} ms',
                    style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () {
                reset();
                Navigator.pop(ctx);
              },
              child: const Text('Reset')),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      ),
    );
  }
}

class _Row {
  int n = 0;
  int bytes = 0;
  int ms = 0;
}

class _StatsClient extends http.BaseClient {
  _StatsClient(this._inner);
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final t0 = DateTime.now();
    final key = NetStats._key(request.url);
    try {
      final res = await _inner.send(request);
      var bytes = 0;
      final stream = res.stream.transform(StreamTransformer<List<int>, List<int>>.fromHandlers(
        handleData: (d, sink) {
          bytes += d.length;
          sink.add(d);
        },
        handleDone: (sink) {
          NetStats._add(key, bytes, DateTime.now().difference(t0).inMilliseconds);
          sink.close();
        },
      ));
      return http.StreamedResponse(stream, res.statusCode,
          contentLength: res.contentLength,
          request: res.request,
          headers: res.headers,
          isRedirect: res.isRedirect,
          persistentConnection: res.persistentConnection,
          reasonPhrase: res.reasonPhrase);
    } catch (_) {
      NetStats._add(key, 0, DateTime.now().difference(t0).inMilliseconds);
      rethrow;
    }
  }

  @override
  void close() => _inner.close();
}
