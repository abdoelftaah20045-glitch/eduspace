import 'dart:async';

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

  static void _add(String k, int bytes, int ms, [String screen = '']) {
    final r = _rows.putIfAbsent(k, () => _Row());
    r.n++;
    r.bytes += bytes;
    r.ms += ms;
    if (screen.isNotEmpty) {
      final m = _scr.putIfAbsent(screen, () => {});
      final q = m.putIfAbsent(k, () => _Row());
      q.n++;
      q.bytes += bytes;
      q.ms += ms;
    }
  }

  static final Map<String, Map<String, _Row>> _scr = {};

  /// Which screen file asked for this request (best effort, from the call
  /// stack): the first features/ file that is not a repository.
  static const Symbol _zk = #netStatsScreen;

  static final Map<String, int> _wallLast = {};
  static final Map<String, int> _wallTotal = {};
  static final Map<String, int> _wallCount = {};

  /// Run [f] so every request it (and the futures it starts) makes is
  /// counted under [name] in the by-screen list.
  ///
  /// The wall-clock time is kept too: the summed request time cannot say how
  /// long a screen actually took to fill, and that is the number the home
  /// timing question needs.
  static Future<T> scope<T>(String name, Future<T> Function() f) async {
    final t0 = DateTime.now();
    try {
      return await runZoned(f, zoneValues: {_zk: name});
    } finally {
      final ms = DateTime.now().difference(t0).inMilliseconds;
      _wallLast[name] = ms;
      _wallTotal[name] = (_wallTotal[name] ?? 0) + ms;
      _wallCount[name] = (_wallCount[name] ?? 0) + 1;
    }
  }

  /// (last load in ms, average ms, how many loads) for one screen scope.
  static (int, int, int) wall(String screen) {
    final n = _wallCount[screen] ?? 0;
    return (
      _wallLast[screen] ?? 0,
      n == 0 ? 0 : (_wallTotal[screen]! / n).round(),
      n
    );
  }

  static String _screenOf(StackTrace st) {
    final z = Zone.current[_zk];
    if (z is String) return z;
    final re = RegExp(r'package:[a-z_0-9]+/((?:features/[a-z_0-9]+|core)/[a-z_0-9]+)\.dart');
    String first = '';
    for (final l in st.toString().split('\n')) {
      final m = re.firstMatch(l);
      if (m == null) continue;
      final f = m.group(1)!;
      if (f.contains('net_stats') || f.contains('scoped_cache') || f.contains('client')) continue;
      if (first.isEmpty) first = f;
      if (f.startsWith('features/') && !f.contains('_repo') && !f.contains('data')) {
        return f.substring(9);
      }
    }
    return first.isEmpty ? 'other' : first;
  }

  /// (screen, requests, bytes, ms, [(kind, n, bytes, ms)]) biggest first.
  static List<(String, int, int, int, List<(String, int, int, int)>)> screens() {
    final out = <(String, int, int, int, List<(String, int, int, int)>)>[];
    _scr.forEach((sc, m) {
      var n = 0, b = 0, ms = 0;
      final kinds = <(String, int, int, int)>[];
      m.forEach((k, r) {
        n += r.n;
        b += r.bytes;
        ms += r.ms;
        kinds.add((k, r.n, r.bytes, r.ms));
      });
      kinds.sort((a, c) => c.$3.compareTo(a.$3));
      out.add((sc, n, b, ms, kinds));
    });
    out.sort((a, c) => c.$3.compareTo(a.$3));
    return out;
  }

  /// (kind, requests, bytes, total ms) sorted by bytes, biggest first.
  static List<(String, int, int, int)> snapshot() {
    final keys = _rows.keys.toList()
      ..sort((a, b) => _rows[b]!.bytes.compareTo(_rows[a]!.bytes));
    return [for (final k in keys) (k, _rows[k]!.n, _rows[k]!.bytes, _rows[k]!.ms)];
  }

  static void reset() {
    _rows.clear();
    _scr.clear();
    _wallLast.clear();
    _wallTotal.clear();
    _wallCount.clear();
    since = DateTime.now();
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
    var scr = 'other';
    try {
      scr = NetStats._screenOf(StackTrace.current);
    } catch (_) {}
    try {
      final res = await _inner.send(request);
      var bytes = 0;
      final stream = res.stream.transform(StreamTransformer<List<int>, List<int>>.fromHandlers(
        handleData: (d, sink) {
          bytes += d.length;
          sink.add(d);
        },
        handleDone: (sink) {
          NetStats._add(key, bytes, DateTime.now().difference(t0).inMilliseconds, scr);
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
      NetStats._add(key, 0, DateTime.now().difference(t0).inMilliseconds, scr);
      rethrow;
    }
  }

  @override
  void close() => _inner.close();
}
