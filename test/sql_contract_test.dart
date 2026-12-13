import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Two rules the app and the migrations have to agree on, checked against the
/// files themselves so a new screen cannot quietly break them.
///
/// 1. A table whose tenant_id defaults to default_tenant_id() would file a row
///    under the original organization whatever organization is on screen, so an
///    insert into one of those tables has to send tenant_id. (An assignment
///    created in a second organization was filed under the first because of
///    this.)
/// 2. A .rpc call must name parameters the function actually declares, when the
///    function is in the repo. A typo there is a button that always fails.

/// Tables that got "tenant_id uuid not null default public.default_tenant_id()"
/// in the tenancy migration: the ones where the column default is the wrong
/// answer for anyone who is not in the original organization.
Set<String> defaultedTenantTables(String sql) {
  final out = <String>{};
  final re = RegExp(
      r'alter table public\.(\w+)\s+add column if not exists tenant_id uuid not null\s+default public\.default_tenant_id\(\)',
      multiLine: true);
  for (final m in re.allMatches(sql)) {
    out.add(m.group(1)!);
  }
  return out;
}

/// Function name -> the parameter sets it is declared with.
Map<String, List<Set<String>>> functionParams(String sql) {
  final out = <String, List<Set<String>>>{};
  // Lazy up to the ")" that is followed by "returns": a default value can
  // itself contain parentheses (public.default_tenant_id()).
  final re = RegExp(
      r'create or replace function public\.(\w+)\s*\((.*?)\)\s*\n?returns',
      dotAll: true);
  for (final m in re.allMatches(sql)) {
    final params = <String>{};
    for (final part in m.group(2)!.split(',')) {
      final t = part.trim();
      if (t.isEmpty) continue;
      params.add(t.split(RegExp(r'\s+')).first);
    }
    out.putIfAbsent(m.group(1)!, () => []).add(params);
  }
  return out;
}

/// Every `from('T')` followed by insert/upsert within a few lines, with the
/// text that follows, so the caller can look for tenant_id.
List<({String table, String body})> writes(String src) {
  final out = <({String table, String body})>[];
  final re = RegExp(r"\.from\('(\w+)'\)\s*\n?\s*\.(insert|upsert)\(");
  for (final m in re.allMatches(src)) {
    final body = src.substring(m.start, (m.start + 900).clamp(0, src.length));
    out.add((table: m.group(1)!, body: body));
  }
  return out;
}

/// Every .rpc('name', params: {...}) with the parameter names it sends.
///
/// The map is walked with a brace depth count instead of a regex: a value can
/// be another map (`p_data: {'images': ...}`) and its keys are not parameters.
List<({String name, Set<String> params})> rpcCalls(String src) {
  final out = <({String name, Set<String> params})>[];
  final head = RegExp(r"\.rpc\(\s*'(\w+)'\s*,\s*params:\s*\{");
  for (final m in head.allMatches(src)) {
    final params = <String>{};
    var depth = 1;
    var i = m.end;
    while (i < src.length && depth > 0) {
      final ch = src[i];
      if (ch == '{') depth++;
      if (ch == '}') depth--;
      if (depth == 1) {
        final key = RegExp(r"'(\w+)'\s*:").matchAsPrefix(src, i);
        if (key != null) {
          params.add(key.group(1)!);
          i = key.end;
          continue;
        }
      }
      i++;
    }
    out.add((name: m.group(1)!, params: params));
  }
  return out;
}

List<File> _dartFiles(String dir) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .toList();

void main() {
  final migrations = Directory('supabase/migrations')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.sql'))
      .map((f) => f.readAsStringSync())
      .join('\n');
  final lib = _dartFiles('lib').map((f) => f.readAsStringSync()).join('\n');

  test('the tenancy default is read out of the migration', () {
    final tables = defaultedTenantTables('''
alter table public.assignments
  add column if not exists tenant_id uuid not null
  default public.default_tenant_id() references public.tenants (id);
alter table public.roles
  add column if not exists tenant_id uuid references public.tenants (id);
''');
    expect(tables, {'assignments'});
  });

  test('an insert into a table that defaults its tenant sends the tenant', () {
    final tables = defaultedTenantTables(migrations);
    expect(tables, isNotEmpty, reason: 'the tenancy migration was not found');
    final missing = <String>[];
    for (final w in writes(lib)) {
      if (!tables.contains(w.table)) continue;
      if (!w.body.contains('tenant_id')) missing.add(w.table);
    }
    expect(missing, isEmpty,
        reason: 'these inserts would file the row under the original '
            'organization: $missing');
  });

  test('every rpc call names parameters its function declares', () {
    final defs = functionParams(migrations);
    final bad = <String>[];
    for (final c in rpcCalls(lib)) {
      final d = defs[c.name];
      if (d == null) continue; // live-only function, not in the repo
      final ok = d.any((params) => c.params.every(params.contains));
      if (!ok) bad.add('${c.name} ${c.params}');
    }
    expect(bad, isEmpty, reason: 'rpc parameters that no definition accepts: $bad');
  });

  test('the parsers find what they are looking for in the real files', () {
    expect(writes(lib), isNotEmpty);
    expect(rpcCalls(lib), isNotEmpty);
    expect(functionParams(migrations), isNotEmpty);
  });
}
