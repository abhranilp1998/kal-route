import 'dart:async';

import 'package:commute_planner/app/theme.dart';
import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/features/settings/ui/feed_settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures/gtfs_sample.dart';

const _url = 'https://transit.example.org/realtime/kolkata';

class _Snapshot extends Fake implements GtfsRealtime {
  _Snapshot({this.matchedTrips = 1, this.vehicleCount = 1, this.predictionCount = 0, this.updateCount = 0});
  bool fresh = true;
  @override
  String get feedVersion => '001';
  @override
  String get format => 'JSON';
  @override
  int get busObservations => vehicleCount;
  @override
  final timestamp = DateTime.now();
  @override
  final int matchedTrips, vehicleCount, predictionCount, updateCount;
  @override
  bool hasFreshData(DateTime now) => fresh;
}

class _Client extends GtfsClient {
  _Client() : super(realtimeUrl: '');

  int tests = 0;
  bool offline = false, rejectSave = false;
  final _feed = parseGtfs(gtfsSample());
  _Snapshot snapshot = _Snapshot();
  Completer<GtfsRealtime>? pending;

  @override
  Future<GtfsFeed> schedule({bool refresh = false}) async {
    if (offline) throw const DirectionsException('TIMEOUT');
    fetchedAt = DateTime.utc(2026, 12, 25, 8);
    return _feed;
  }

  @override
  Future<GtfsRealtime> testRealtime(String url, {String? webOrigin}) async {
    tests++;
    if (pending != null) return pending!.future;
    return snapshot;
  }

  @override
  Future<void> saveRealtime(String url, GtfsRealtime verified) async {
    if (rejectSave) throw const DirectionsException('UNVERIFIED');
    expect(verified, same(snapshot));
    realtimeUrl = url;
  }

  @override
  Future<void> resetRealtime() async => realtimeUrl = '';
}

void main() {
  final field = find.byKey(const Key('feed-url'));
  final test = find.byKey(const Key('feed-test'));
  final save = find.byKey(const Key('feed-save'));
  late _Client client;
  setUp(() => client = _Client());

  Future<void> open(WidgetTester tester, {double scale = 1}) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: MediaQuery(
          data: MediaQueryData.fromView(tester.view).copyWith(textScaler: TextScaler.linear(scale)),
          child: FeedSettingsScreen(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder button) async {
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('shows actual schedule coverage and supports testing, saving and removing a live provider', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Timetable only'), findsOneWidget);
    expect(find.text('1 Jan 2026 – 31 Dec 2026'), findsOneWidget);
    expect(find.text('Version 001'), findsOneWidget);
    expect(find.text('Downloaded 25 Dec 2026, 13:30:00 IST'), findsOneWidget);
    expect(find.text('ferry · 1'), findsOneWidget);
    expect(find.textContaining('in Kolkata'), findsOneWidget);
    await tester.enterText(field, _url);
    expect(save, findsNothing);
    await tap(tester, test);
    expect(find.text('Matching trips'), findsOneWidget);
    expect(find.text('Format · JSON'), findsOneWidget);
    expect(find.text('Bus runs with positions or predictions'), findsOneWidget);
    expect(find.text('Matched against timetable 001'), findsOneWidget);
    expect(client.realtimeUrl, isEmpty);
    await tap(tester, save);
    expect(client.realtimeUrl, _url);
    expect(save, findsNothing);
    expect(find.text('Live provider saved'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tap(tester, find.byKey(const Key('feed-reset')));
    expect(client.realtimeUrl, isEmpty);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.text('Timetable only'), findsOneWidget);
  });

  testWidgets('invalid URLs never reach the provider and missing matches cannot be saved', (tester) async {
    await open(tester, scale: 1.5);
    for (final url in ['http://example.org', 'https://user:pass@example.org', '$_url?key=abc', '$_url#secret']) {
      await tester.enterText(field, url);
      await tap(tester, test);
      expect(find.textContaining('public HTTPS URL'), findsOneWidget);
    }
    expect(client.tests, 0);
    client.snapshot = _Snapshot(matchedTrips: 0, vehicleCount: 0);
    await tester.enterText(field, _url);
    await tap(tester, test);
    expect(save, findsNothing);
    expect(find.textContaining('No usable updates'), findsOneWidget);
    client.snapshot = _Snapshot(vehicleCount: 0, updateCount: 2);
    await tap(tester, test);
    expect(save, findsNothing);
    await tap(tester, find.text('Provider setup'));
    expect(find.text('GTFS Realtime reference'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing a URL invalidates pending and completed tests, including erase and paste back', (tester) async {
    await open(tester);
    client.pending = Completer<GtfsRealtime>();
    await tester.enterText(field, _url);
    await tester.pump();
    await tester.tap(test);
    await tester.pump();
    await tester.enterText(field, '$_url/new');
    await tester.enterText(field, _url);
    client.pending!.complete(client.snapshot);
    await tester.pumpAndSettle();
    expect(save, findsNothing);
    client.pending = null;
    await tap(tester, test);
    expect(save, findsOneWidget);
    await tester.enterText(field, '$_url/changed');
    await tester.pump();
    expect(save, findsNothing);
    expect(client.realtimeUrl, isEmpty);
  });

  testWidgets('prediction-only results expire, including between build and Save', (tester) async {
    await open(tester);
    client.snapshot = _Snapshot(vehicleCount: 0, updateCount: 1, predictionCount: 1);
    await tester.enterText(field, _url);
    await tap(tester, test);
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    client.snapshot.fresh = false;
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(client.realtimeUrl, isEmpty);
    expect(find.textContaining('Test expired'), findsOneWidget);
    expect(save, findsNothing);

    client.snapshot = _Snapshot();
    await tap(tester, test);
    client.snapshot.fresh = false;
    await tester.pump(const Duration(seconds: 2));
    expect(save, findsNothing);
  });

  testWidgets('failed timetable requests can be retried without losing a saved provider', (tester) async {
    client.offline = true;
    client.realtimeUrl = _url;
    await open(tester);
    expect(find.textContaining('respond in time'), findsOneWidget);
    client.offline = false;
    await tap(tester, find.text('Retry timetable'));
    expect(find.text('Version 001'), findsOneWidget);
    expect(client.realtimeUrl, _url);
  });

  testWidgets('a rejected save loses verification and leaves the previous live provider untouched', (tester) async {
    client.realtimeUrl = _url;
    client.rejectSave = true;
    await open(tester);
    await tester.enterText(field, '$_url/other');
    await tap(tester, test);
    await tap(tester, save);
    expect(save, findsNothing);
    expect(client.realtimeUrl, _url);
    expect(find.text(feedMessage(const DirectionsException('UNVERIFIED'))), findsOneWidget);
  });
}
