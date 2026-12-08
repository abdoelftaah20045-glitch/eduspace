import 'package:eduspace_app/features/assignments/data/assignments_repo.dart';
import 'package:eduspace_app/features/home/home_activity.dart';
import 'package:eduspace_app/features/home/home_announcements.dart';
import 'package:eduspace_app/features/home/home_assignments.dart';
import 'package:eduspace_app/features/home/home_stats.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

/// The four new Home sections are loaded through a loader, so a test can feed
/// them nothing, feed them data, or make one of them fail the way a broken
/// query would. Whatever happens, the rest of the home must still render.

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('en'),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

Future<HomeCounts> _noCounts() async => const HomeCounts(0, 0, 0);
Future<HomeCounts> _someCounts() async => const HomeCounts(3, 7, 1);
Future<HomeCounts> _brokenCounts() async => throw StateError('stats failed');

Future<List<Assignment>> _noAssignments() async => const [];
Future<List<Assignment>> _someAssignments() async => [
      Assignment(id: 'a1', courseId: 'c1', title: 'First task'),
    ];
Future<List<Assignment>> _brokenAssignments() async =>
    throw StateError('assignments failed');

Future<List<Map<String, dynamic>>> _noRows() async => const [];
Future<List<Map<String, dynamic>>> _someRows() async => [
      {
        'id': 'n1',
        'title': 'First notice',
        'body': 'Body of the notice',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      },
    ];
Future<List<Map<String, dynamic>>> _brokenRows() async =>
    throw StateError('announcements failed');

Future<List<HomeActivityItem>> _noActivity() async => const [];
Future<List<HomeActivityItem>> _someActivity() async => [
      HomeActivityItem('lesson', 'First lesson', 'First course', DateTime.now()),
    ];
Future<List<HomeActivityItem>> _brokenActivity() async =>
    throw StateError('activity failed');

void main() {
  // The app gets date data from the localization delegates; a bare MaterialApp
  // in a test does not, and every section that formats a date throws without it.
  setUpAll(() async {
    await initializeDateFormatting();
  });

  testWidgets('home sections render with no data at all', (t) async {
    await t.pumpWidget(_wrap(const Column(children: [
      HomeStats(loader: _noCounts),
      HomeAssignments(loader: _noAssignments),
      HomeAnnouncements(loader: _noRows),
      HomeActivity(loader: _noActivity),
    ])));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    // Stats still shows its three cards, at zero.
    expect(find.text('0'), findsWidgets);
  });

  testWidgets('home sections render with typical data', (t) async {
    await t.pumpWidget(_wrap(const Column(children: [
      HomeStats(loader: _someCounts),
      HomeAssignments(loader: _someAssignments),
      HomeAnnouncements(loader: _someRows),
      HomeActivity(loader: _someActivity),
    ])));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('7'), findsOneWidget);
    expect(find.text('First task'), findsOneWidget);
    expect(find.text('First notice'), findsOneWidget);
    expect(find.text('First lesson'), findsOneWidget);
  });

  testWidgets('a failing section leaves the rest of the home rendering',
      (t) async {
    await t.pumpWidget(_wrap(const Column(children: [
      HomeStats(loader: _brokenCounts),
      HomeAssignments(loader: _brokenAssignments),
      HomeAnnouncements(loader: _brokenRows),
      HomeActivity(loader: _brokenActivity),
    ])));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('one failing section does not stop a working one', (t) async {
    await t.pumpWidget(_wrap(const Column(children: [
      HomeStats(loader: _brokenCounts),
      HomeAssignments(loader: _someAssignments),
      HomeAnnouncements(loader: _brokenRows),
      HomeActivity(loader: _someActivity),
    ])));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('First task'), findsOneWidget);
    expect(find.text('First lesson'), findsOneWidget);
  });
}
