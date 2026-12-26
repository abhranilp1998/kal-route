import 'dart:async';
import 'dart:convert';

import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/app/theme.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/api/loko_client.dart';
import 'package:commute_planner/core/api/train_report.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/plan/ui/add_trip_sheet.dart';
import 'package:commute_planner/features/route/data/local_rail.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/route/data/train_checks.dart';
import 'package:commute_planner/features/route/ui/local_trains.dart';
import 'package:commute_planner/features/route/ui/rider_links.dart';
import 'package:commute_planner/features/route/ui/service_updates.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _version = '20261006';
final _mapping = RailStations(_version, {'s': 'SDAH', 'p': 'PDPK', 'b': 'KBGB'});
const _ist = Duration(hours: 5, minutes: 30);

class _Schedule extends GtfsClient {
  _Schedule(this.now, {int? start}) : base = start ?? now.difference(railDay(now).subtract(_ist)).inMinutes * 60 + 1200;
  final DateTime now;
  final int base;
  GtfsTrip trip(String id, int offset) => GtfsTrip(
    id: 'rail_$id',
    mode: 'TRAIN',
    line: 'Local',
    headsign: 'Terminus',
    stops: const [0, 1, 2],
    arrivals: [base + offset, base + offset + 420, base + offset + 1200],
    departures: [base + offset, base + offset + 480, base + offset + 1200],
    frequencies: const [],
    calendar: const GtfsCalendar(20200101, 20991231, 127),
  );
  late final feed = GtfsFeed(
    stops: const [
      GtfsStop('s', 'Sealdah', 22.55, 88.35),
      GtfsStop('p', 'Padmapukur', 22.57, 88.34),
      GtfsStop('b', 'Komagata Maru Budge Budge', 22.51, 88.34),
    ],
    trips: [trip('00123', 0), trip('32000', -300)],
    transfers: const [],
    version: _version,
    startDate: 20200101,
    endDate: 20991231,
  );
  @override
  GtfsFeed get loadedFeed => feed;
  @override
  Future<GtfsFeed> schedule({bool refresh = false}) async => feed;
  LocalRun run(int index) => LocalRun(feed, feed.trips[index], railDay(now), 0);
  RouteResult route({int train = 0, int from = 0, int to = 2}) {
    final leg = run(train).leg(from, to);
    return RouteResult([leg], leg.departAt!.subtract(const Duration(minutes: 2)), leg.arriveAt!, feedVersion: _version);
  }

  @override
  Future<List<RouteResult>> transitRoutes({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    required DateTime arriveBy,
    String? fromName,
    String? toName,
  }) async => [route(), route(train: 1)];
}

class _Reports implements TrainClient {
  final calls = <TrainQuery>[];
  var answer = Completer<TrainReport>();
  @override
  Future<TrainReport> check(TrainQuery query) {
    calls.add(query);
    return answer.future;
  }
}

Future<void> _open(
  WidgetTester tester,
  _Schedule client,
  _Reports source,
  Widget body, {
  double scale = 1,
  _Reports? pilot,
  _Reports? official,
}) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        directionsProvider.overrideWithValue(client),
        stationCodesProvider.overrideWith((ref) async => _mapping),
        placesProvider.overrideWithValue([
          Place(id: 1, name: 'Home', lat: 22.55, lng: 88.35),
          Place(id: 2, name: 'Work', lat: 22.51, lng: 88.34),
        ]),
        lokoProvider.overrideWithValue(source),
        railcoreProvider.overrideWithValue(pilot),
        ntesProvider.overrideWithValue(official),
      ],
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData.fromView(tester.view).copyWith(textScaler: TextScaler.linear(scale)),
            child: body,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target.first);
  await tester.pumpAndSettle();
  await tester.tap(target.first);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('boarding labels keep the scheduled train number and actual direction', () {
    final schedule = _Schedule(DateTime.utc(2026, 12, 25, 3));
    final leg = schedule.run(0).leg(0, 1);
    expect(boardingLabel(leg), 'Train 00123 towards Terminus');
    expect(boardingLabel(const RouteLeg('TRAIN', 'Local', 'A', 'B', 20, null)), 'Local');
  });
  test('reviewed station mapping is bundled and unambiguous', () async {
    final mapping = await RailStations.load();
    expect(mapping.version, _version);
    expect(mapping.codes.length, 355);
    expect(mapping.codes.values.toSet().length, 355);
    expect(mapping.codes['rail_sealdah'], 'SDAH');
    expect(mapping.codes['rail_howrah'], 'HWH');
  });
  test('after midnight a station search uses boarding date and keeps original train date', () {
    final evening = DateTime.utc(2026, 12, 31, 17, 0);
    final client = _Schedule(evening, start: 23 * 3600 + 55 * 60);
    final feed = client.feed;
    expect(searchLocalTrains(feed, _mapping, evening, 'PDPK').where((r) => r.trip.id == 'rail_00123'), isEmpty);
    final future = searchLocalTrains(
      feed,
      _mapping,
      evening,
      'Padma',
      tomorrow: true,
    ).firstWhere((r) => r.trip.id == 'rail_00123');
    expect(railDate(railClock(future.departure)), 20270101);
    final midnight = DateTime.utc(2026, 12, 31, 18, 31);
    final run = searchLocalTrains(feed, _mapping, midnight, 'pdpk').firstWhere((r) => r.trip.id == 'rail_00123');
    final query = _mapping.resolve(feed, _version, run.leg(1, 2));
    expect([query.number, query.serviceDate, query.board, query.alight], ['00123', '2026-12-31', 'PDPK', 'KBGB']);
    expect(query.departAt, DateTime.utc(2026, 12, 31, 18, 33));
    expect(dayRestriction(20261231, midnight), isNull);
    expect(dayRestriction(20270102, midnight), isNotNull);
    expect(dayRestriction(20261230, midnight), isNotNull);
    expect(searchLocalTrains(feed, _mapping, midnight, '00123'), hasLength(2));
    expect(searchLocalTrains(feed, _mapping, midnight, 'missing'), isEmpty);
  });
  test('rejects changed times, version, bad IDs, stop indices and off-calendar days', () {
    final client = _Schedule(DateTime.utc(2026, 12, 25, 2));
    final route = client.route();
    final leg = route.legs.single;
    expect(() => _mapping.resolve(client.feed, 'other', leg), throwsA(TrainProblem.mismatch));
    for (final change in [
      {'tripId': 'rail_00321'},
      {'board': -1},
      {'alight': 8},
      {'board': 2},
      {'startTime': 12},
      {'estimated': true},
      {'serviceDate': 20260230},
      {'serviceDate': 20190101},
    ]) {
      final json = leg.toJson();
      (json['ride'] as Map).addAll(change);
      expect(() => _mapping.resolve(client.feed, _version, RouteLeg.fromJson(json)), throwsA(TrainProblem.mismatch));
    }
    final wrong = RouteLeg.fromJson(leg.toJson()..['departAt'] = client.now.toIso8601String());
    expect(() => _mapping.resolve(client.feed, _version, wrong), throwsA(TrainProblem.mismatch));
    expect(() => RailStations(_version, {}).resolve(client.feed, _version, leg), throwsA(TrainProblem.mismatch));
  });

  test('late arrival uses walk time, connection slack and only explicit fresh forecasts', () {
    final now = DateTime.utc(2026, 12, 25, 2);
    final route = _Schedule(now).route();
    final leg = route.legs.first;
    final key = checkKey(_version, leg, RailSource.loko);
    final arrival = route.arriveAt;
    const walk = RouteLeg('WALK', null, 'Pier', 'Market', 3, 0);
    final through = RouteResult(
      [leg, walk],
      route.leaveAt,
      arrival.add(const Duration(minutes: 3)),
      feedVersion: _version,
    );
    final limit = arrival.add(const Duration(minutes: 7));
    Checks checks(int? after, {int age = 0}) => {
      key: CheckResult(
        report: TrainReport(
          state: TrainState.running,
          observedAt: now.subtract(Duration(seconds: age)),
          fetchedAt: now,
          delayMinutes: 23,
          expectedArrival: after == null ? null : arrival.add(Duration(minutes: after)),
        ),
      ),
    };
    expect(trainRisk(through, limit, checks(null), now), isFalse);
    expect(trainRisk(through, limit, checks(4), now), isFalse);
    expect(trainRisk(through, limit, checks(5), now), isTrue);
    expect(trainRisk(through, limit, checks(6, age: 90), now), isFalse);
    expect(trainRisk(through, limit, checks(6, age: -6), now), isFalse);
    final connection = RouteResult(
      [...through.legs, RouteLeg('BUS', '45B', 'Market', 'Home', 12, null, departAt: limit)],
      route.leaveAt,
      limit.add(const Duration(minutes: 12)),
      feedVersion: _version,
    );
    expect(trainWarning(connection, connection.arriveAt, checks(5), RailSource.loko, now), contains('miss 45B'));
    expect(trainWarning(connection, connection.arriveAt, checks(4), RailSource.loko, now), isNull);
  });

  test('a timetable mismatch warns for the checked segment without implying cancellation', () {
    final now = DateTime.now();
    final schedule = _Schedule(now);
    final route = schedule.route();
    final checks = {
      checkKey(_version, route.legs.single, RailSource.loko): const CheckResult(error: TrainProblem.mismatch),
    };
    expect(trainWarning(route, route.arriveAt, checks, RailSource.loko, now), contains('could not be verified'));
    expect(trainRisk(schedule.route(train: 1), route.arriveAt, checks, now), isFalse);
  });

  test('a confirmed late arrival may consume spare time but never the requested break', () {
    final now = DateTime.now();
    final train = _Schedule(now).route();
    final at = train.arriveAt;
    final end = at.add(const Duration(minutes: 20));
    final route = RouteResult(
      [
        ...train.legs,
        RouteLeg('BREAK', null, 'Station', 'Station', 15, 0, departAt: at, arriveAt: end),
        const RouteLeg('WALK', null, 'Station', 'Office', 5, 0),
      ],
      train.leaveAt,
      end.add(const Duration(minutes: 5)),
      feedVersion: _version,
    );
    Checks checks(int minutes) => {
      checkKey(_version, train.legs.single, RailSource.loko): CheckResult(
        report: TrainReport(
          state: TrainState.running,
          observedAt: now,
          fetchedAt: now,
          expectedArrival: at.add(Duration(minutes: minutes)),
        ),
      ),
    };
    expect(trainRisk(route, route.arriveAt, checks(5), now), isFalse);
    expect(trainWarning(route, route.arriveAt, checks(6), RailSource.loko, now), contains('less than 15 min'));
    expect(route.transitLegs, 1);
    expect(route.walkMinutes, 5);
  });

  test('only a whole-run cancellation or ended run follows the same train across stops', () {
    final now = DateTime.now();
    final client = _Schedule(now);
    final key = checkKey(_version, client.route().legs.single, RailSource.loko);
    final other = client.route(from: 1);
    final segment = checkKey(_version, other.legs.single, RailSource.loko);
    for (final state in TrainState.values) {
      final checks = {
        key: CheckResult(
          report: TrainReport(state: state, observedAt: now, fetchedAt: now, boardPlatform: '4'),
        ),
      };
      expect(trainRisk(other, other.arriveAt, checks, now), [TrainState.cancelled, TrainState.ended].contains(state));
      expect(resultFor(checks, segment, now)?.report?.boardPlatform, isNull);
      expect(trainRisk(client.route(train: 1), other.arriveAt, checks, now), isFalse);
    }
    final conflict = {
      segment: CheckResult(
        report: TrainReport(state: TrainState.running, observedAt: now, fetchedAt: now, boardPlatform: '1'),
      ),
      key: CheckResult(
        report: TrainReport(state: TrainState.cancelled, observedAt: now, fetchedAt: now),
      ),
    };
    expect(trainRisk(other, other.arriveAt, conflict, now), isTrue);
    expect(resultFor(conflict, segment, now)?.report?.boardPlatform, isNull);
  });

  testWidgets('preview waits for user tap, blocks unsafe save and lets rider choose another train on same line', (
    tester,
  ) async {
    final schedule = _Schedule(DateTime.now());
    final provider = _Reports();
    await _open(tester, schedule, provider, const AddTripSheet(initialFromId: 1));
    expect(provider.calls, isEmpty);
    expect(find.text('Train 00123'), findsWidgets);
    await _tap(tester, find.text('Check train'));
    expect(provider.calls.single.number, '00123');
    expect(find.text('Checking train…'), findsOneWidget);
    provider.answer.complete(
      TrainReport(state: TrainState.cancelled, observedAt: schedule.now, fetchedAt: schedule.now),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('00123 is cancelled'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Plan it')).onPressed, isNull);
    await _tap(tester, find.text('View route 2'));
    expect(find.textContaining('is cancelled'), findsNothing);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Plan it')).onPressed, isNotNull);
    expect(provider.calls, hasLength(1));
  });

  test('map links require coordinates near the reported station on the same train', () {
    final now = DateTime.now();
    final schedule = _Schedule(now);
    final leg = schedule.route().legs.first;
    String? url(String code, double lat) => _mapping.positionUrl(
      schedule.feed,
      leg,
      TrainReport(
        state: TrainState.running,
        observedAt: now,
        fetchedAt: now,
        currentStation: code,
        position: (lat: lat, lng: 88.35),
      ),
    );
    expect(url('SDAH', 22.55), 'https://www.openstreetmap.org/?mlat=22.550&mlon=88.350');
    expect(url('SDAH', 23.55), isNull);
    expect(url('XYZ', 22.55), isNull);
  });

  testWidgets('reports expire in place without polling and never enter a cached itinerary', (tester) async {
    final now = DateTime.now();
    final schedule = _Schedule(now);
    final provider = _Reports();
    final pilot = _Reports();
    final route = schedule.route();
    final json = route.toJson();
    await _open(
      tester,
      schedule,
      provider,
      SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ServiceUpdates(route: route, arriveBy: route.arriveAt),
      ),
      scale: 1.55,
      pilot: pilot,
    );
    provider.answer.complete(
      TrainReport(
        state: TrainState.running,
        observedAt: now,
        fetchedAt: now,
        currentStation: 'SDAH',
        delayMinutes: 4,
        boardPlatform: '2A',
        expectedArrival: route.arriveAt.add(const Duration(minutes: 2)),
      ),
    );
    await _tap(tester, find.text('Check train'));
    expect(pilot.calls, isEmpty);
    expect(find.text('Train data by Loko'), findsOneWidget);
    expect(find.textContaining('4 min late'), findsOneWidget);
    expect(find.textContaining('Platform 2A (listed)'), findsOneWidget);
    expect(find.textContaining('Listings can differ from NTES'), findsOneWidget);
    expect(find.textContaining('Platform unknown'), findsOneWidget);
    expect(find.textContaining('2 min after your target'), findsOneWidget);
    pilot.answer.complete(TrainReport(state: TrainState.running, observedAt: now, fetchedAt: now, boardPlatform: '5'));
    await _tap(tester, find.text('Check RailCore · pilot'));
    expect(find.textContaining('Platform 5 (expected)'), findsOneWidget);
    expect(find.textContaining('Delay unknown'), findsOneWidget);
    await tester.pump(const Duration(seconds: 91));
    await tester.pumpAndSettle();
    expect(find.textContaining('No current report'), findsNWidgets(2));
    expect(find.textContaining('Last known · Sealdah (SDAH)'), findsOneWidget);
    expect(find.textContaining('4 min late at that time'), findsOneWidget);
    expect(find.textContaining('after your target'), findsNothing);
    expect(find.textContaining('Platform'), findsNothing);
    expect(provider.calls, hasLength(1));
    expect(pilot.calls, hasLength(1));
    expect(jsonDecode(route.toJson()), jsonDecode(json));
  });

  testWidgets('an old matched observation expires without influencing a plan, copying keeps leading zeroes', (
    tester,
  ) async {
    final now = DateTime.now();
    final schedule = _Schedule(now);
    final source = _Reports();
    String? clipboard;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = call.arguments['text'];
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _open(tester, schedule, source, const AddTripSheet(initialFromId: 1));
    expect(
      tester
          .widgetList<RiderLink>(find.byType(RiderLink))
          .any((link) => link.url == 'https://enquiry.indianrail.gov.in/mntes/'),
      isTrue,
    );
    await _tap(tester, find.text('Copy 00123 & open NTES'));
    expect(clipboard, '00123');
    expect(source.calls, isEmpty);
    await _tap(tester, find.text('Check train'));
    source.answer.completeError(
      LastLokoObservation.from(
        TrainReport(
          state: TrainState.running,
          observedAt: now.subtract(const Duration(minutes: 5)),
          fetchedAt: now,
          currentStation: 'PDPK',
          delayMinutes: 9,
          boardPlatform: '4',
          boardPassed: true,
          expectedArrival: schedule.route().arriveAt.add(const Duration(minutes: 15)),
        ),
      )!,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Last known · Padmapukur (PDPK)'), findsOneWidget);
    expect(find.text('9 min late at that time'), findsOneWidget);
    expect(find.textContaining('Platform 4'), findsNothing);
    expect(find.textContaining('has left'), findsNothing);
    expect(find.textContaining('after your target'), findsNothing);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Plan it')).onPressed, isNotNull);
    await tester.pump(const Duration(minutes: 10, seconds: 1));
    await tester.pumpAndSettle();
    expect(find.textContaining('Last known'), findsNothing);
    expect(find.textContaining('9 min late'), findsNothing);
    expect(source.calls, hasLength(1));
  });

  testWidgets('a fresh official result wins with no gap filling, even when refreshed offline', (tester) async {
    final now = DateTime.now();
    final schedule = _Schedule(now);
    final loko = _Reports(), official = _Reports();
    final route = schedule.route();
    await _open(
      tester,
      schedule,
      loko,
      SingleChildScrollView(
        child: ServiceUpdates(route: route, arriveBy: route.arriveAt),
      ),
      official: official,
      scale: 1.55,
    );
    expect(official.calls, isEmpty);
    await _tap(tester, find.text('Check NTES'));
    expect(official.calls.single.number, '00123');
    expect(loko.calls, isEmpty);
    official.answer.complete(
      TrainReport(
        state: TrainState.running,
        observedAt: now,
        fetchedAt: now,
        delayMinutes: 6,
        boardPlatform: '1A',
        expectedArrival: route.arriveAt.add(const Duration(minutes: 4)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('NTES · Reported'), findsOneWidget);
    expect(find.textContaining('Platform 1A (expected)'), findsOneWidget);
    expect(find.textContaining('4 min late · Platform unknown'), findsOneWidget);
    expect(find.textContaining('4 min after your target'), findsOneWidget);
    expect(loko.calls, isEmpty);
    official.answer = Completer<TrainReport>();
    await _tap(tester, find.text('Check again'));
    official.answer.completeError(TrainProblem.offline);
    await tester.pumpAndSettle();
    expect(find.textContaining('Refresh failed'), findsOneWidget);
    expect(find.textContaining('NTES · Reported'), findsOneWidget);
    expect(loko.calls, isEmpty);
    await tester.pump(const Duration(seconds: 91));
    await tester.pumpAndSettle();
    expect(find.textContaining('Last known'), findsNothing);
    expect(find.textContaining('Platform 1A'), findsNothing);
    expect(loko.calls, isEmpty);
  });

  testWidgets('one explicit check tries Loko once on a stale official report and labels its source', (tester) async {
    final now = DateTime.now();
    final schedule = _Schedule(now);
    final loko = _Reports(), official = _Reports();
    final route = schedule.route();
    await _open(
      tester,
      schedule,
      loko,
      SingleChildScrollView(
        child: ServiceUpdates(route: route, arriveBy: route.arriveAt),
      ),
      official: official,
    );
    await _tap(tester, find.text('Check NTES'));
    official.answer.complete(
      TrainReport(
        state: TrainState.running,
        observedAt: now.subtract(const Duration(seconds: 91)),
        fetchedAt: now,
        boardPlatform: '7',
        expectedArrival: route.arriveAt.add(const Duration(minutes: 55)),
      ),
    );
    await tester.pumpAndSettle();
    expect(loko.calls.single, same(official.calls.single));
    loko.answer.complete(
      TrainReport(state: TrainState.running, observedAt: now, fetchedAt: now, delayMinutes: 2, boardPlatform: '3'),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('NTES report expired. Fallback · Loko'), findsOneWidget);
    expect(find.textContaining('Loko · Reported'), findsOneWidget);
    expect(find.textContaining('Platform 3 (listed)'), findsOneWidget);
    expect(find.textContaining('Platform 7'), findsNothing);
    expect(find.textContaining('55 min'), findsNothing);
    expect(find.text('Train data by Loko'), findsOneWidget);
  });

  test('a fresh NTES cancellation outranks a later fallback for a different stop', () {
    final now = DateTime.now();
    final schedule = _Schedule(now);
    final first = checkKey(_version, schedule.route().legs.single, RailSource.ntes);
    final next = schedule.route(from: 1);
    final second = checkKey(_version, next.legs.single, RailSource.ntes);
    final checks = {
      first: CheckResult(
        report: TrainReport(
          state: TrainState.cancelled,
          observedAt: now.subtract(const Duration(seconds: 50)),
          fetchedAt: now,
        ),
      ),
      second: CheckResult(
        fallbackReason: TrainProblem.offline,
        report: TrainReport(state: TrainState.running, observedAt: now, fetchedAt: now, boardPlatform: '4'),
      ),
    };
    for (final key in [first, second]) {
      expect(resultFor(checks, key, now)?.report?.state, TrainState.cancelled);
      expect(resultFor(checks, key, now)?.fallbackReason, isNull);
      expect(resultFor(checks, key, now)?.report?.boardPlatform, isNull);
    }
    expect(trainRisk(next, next.arriveAt, checks, now), isTrue);
  });

  test('a current NTES movement supersedes a conflicting fallback without carrying stop details', () {
    final now = DateTime.now();
    final schedule = _Schedule(now);
    final first = checkKey(_version, schedule.route().legs.single, RailSource.ntes);
    final second = checkKey(_version, schedule.route(from: 1).legs.single, RailSource.ntes);
    final checks = {
      first: CheckResult(
        report: TrainReport(
          state: TrainState.running,
          observedAt: now,
          fetchedAt: now,
          currentStation: 'SDAH',
          delayMinutes: 3,
          boardPassed: true,
          alightPlatform: '2',
          expectedArrival: now.add(const Duration(minutes: 20)),
        ),
      ),
      second: CheckResult(
        fallbackReason: TrainProblem.offline,
        report: TrainReport(state: TrainState.cancelled, observedAt: now, fetchedAt: now),
      ),
    };
    final current = resultFor(checks, second, now)!;
    expect(current.fallbackReason, isNull);
    expect(current.report?.state, TrainState.running);
    expect(current.report?.currentStation, 'SDAH');
    expect(current.report?.delayMinutes, 3);
    expect(current.report?.alightPlatform, isNull);
    expect(current.report?.expectedArrival, isNull);
    expect(current.report?.boardPassed, isFalse);
  });

  for (final stationFirst in [true, false]) {
    test('conflicting reports stay tied to the same boarding leg, station first = $stationFirst', () async {
      final now = DateTime.now().toUtc();
      final schedule = _Schedule(now);
      final route = schedule.route();
      final leg = route.legs.single;
      final query = _mapping.resolve(schedule.feed, _version, leg);
      final stationClient = LokoClient(
        clock: () => now,
        httpClient: MockClient(
          (req) async => http.Response(
            jsonEncode({
              'station': {'code': 'SDAH'},
              'trains': [
                {
                  'number': query.number,
                  'from_code': query.origin,
                  'to_code': query.terminus,
                  'from_stop': {'stn_code': query.board},
                  'live_data': {
                    'cancelled': false,
                    'diverted': false,
                    'departed': false,
                    'arrived': false,
                    'scheduled_departure': query.departAt.toIso8601String(),
                    'startDate': query.serviceDate,
                    'last_update_isodate': now.toIso8601String(),
                    'platform': '3',
                  },
                },
              ],
            }),
            200,
          ),
        ),
      );
      addTearDown(stationClient.close);
      final train = _Reports()
        ..answer.complete(TrainReport(state: TrainState.running, observedAt: now, fetchedAt: now, boardPlatform: '4'));
      final scope = ProviderContainer(
        overrides: [
          directionsProvider.overrideWithValue(schedule),
          stationCodesProvider.overrideWith((ref) async => _mapping),
          lokoProvider.overrideWithValue(train),
        ],
      );
      addTearDown(scope.dispose);
      final key = checkKey(_version, leg, RailSource.loko);
      final notifier = scope.read(trainChecksProvider.notifier);
      Future<void> board() async => notifier.recordStation(key, await stationClient.checkStation(query));
      if (stationFirst) {
        await board();
        expect(scope.read(trainChecksProvider)[key]!.stationOnly, isTrue);
      }
      await notifier.check(_version, leg, RailSource.loko, stillVisible: () => true);
      if (!stationFirst) await board();
      final results = scope.read(trainChecksProvider);
      expect(results[key]!.conflicting(now), isTrue);
      expect(trainWarning(route, null, results, RailSource.loko, now), contains('Reports disagree'));
      expect(trainWarning(schedule.route(from: 1), null, results, RailSource.loko, now), isNull);
      expect(trainWarning(route, null, results, RailSource.loko, now.add(const Duration(seconds: 91))), isNull);
    });
  }

  for (final problem in [
    TrainProblem.offline,
    TrainProblem.denied,
    TrainProblem.limited,
    TrainProblem.unavailable,
    TrainProblem.mismatch,
    TrainProblem.invalid,
  ]) {
    test('official $problem respects run matching and visibility before fallback', () async {
      final schedule = _Schedule(DateTime.now());
      final loko = _Reports(), official = _Reports();
      final scope = ProviderContainer(
        overrides: [
          directionsProvider.overrideWithValue(schedule),
          stationCodesProvider.overrideWith((ref) async => _mapping),
          ntesProvider.overrideWithValue(official),
          lokoProvider.overrideWithValue(loko),
        ],
      );
      addTearDown(scope.dispose);
      final leg = schedule.route().legs.single;
      final pending = scope
          .read(trainChecksProvider.notifier)
          .check(_version, leg, RailSource.ntes, stillVisible: () => true);
      await Future<void>.delayed(Duration.zero);
      official.answer.completeError(problem);
      await Future<void>.delayed(Duration.zero);
      final block = problem == TrainProblem.mismatch || problem == TrainProblem.invalid;
      expect(loko.calls.length, block ? 0 : 1);
      if (!block) loko.answer.completeError(TrainProblem.unavailable);
      await pending;
      final result = scope.read(trainChecksProvider).values.single;
      expect(result.error, block ? problem : TrainProblem.unavailable);
      expect(result.fallbackReason, block ? null : problem);
    });
  }

  test('no second provider request after leaving a train during an NTES lookup', () async {
    final schedule = _Schedule(DateTime.now());
    final loko = _Reports(), official = _Reports();
    final scope = ProviderContainer(
      overrides: [
        directionsProvider.overrideWithValue(schedule),
        stationCodesProvider.overrideWith((ref) async => _mapping),
        ntesProvider.overrideWithValue(official),
        lokoProvider.overrideWithValue(loko),
      ],
    );
    addTearDown(scope.dispose);
    bool visible = true;
    final pending = scope
        .read(trainChecksProvider.notifier)
        .check(_version, schedule.route().legs.single, RailSource.ntes, stillVisible: () => visible);
    await Future<void>.delayed(Duration.zero);
    expect(official.calls, hasLength(1));
    visible = false;
    official.answer.completeError(TrainProblem.offline);
    await pending;
    expect(loko.calls, isEmpty);
  });

  testWidgets('a cancellation follows the rider back to the right day with credit and no extra requests', (
    tester,
  ) async {
    final now = DateTime.now();
    final schedule = _Schedule(now, start: 36000);
    final provider = _Reports();
    await _open(tester, schedule, provider, const LocalTrains());
    await tester.enterText(find.byKey(const Key('train-search')), '00123');
    await tester.pumpAndSettle();
    await _tap(tester, find.textContaining('Train 00123'));
    await _tap(tester, find.text('Check train'));
    provider.answer.complete(TrainReport(state: TrainState.cancelled, observedAt: now, fetchedAt: now));
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('Back to trains'));
    expect(find.textContaining('Cancelled · Loko'), findsOneWidget);
    expect(find.text('Train data by Loko'), findsOneWidget);
    await _tap(tester, find.text('Tomorrow'));
    expect(find.textContaining('Cancelled'), findsNothing);
    await _tap(tester, find.text('Today'));
    expect(find.textContaining('Cancelled · Loko'), findsOneWidget);
    await tester.pump(const Duration(seconds: 91));
    await tester.pumpAndSettle();
    expect(find.textContaining('Cancelled'), findsNothing);
    expect(provider.calls, hasLength(1));
  });

  testWidgets('a not-started report after boarding time warns without inventing a delay', (tester) async {
    final now = DateTime.now();
    final schedule = _Schedule(now, start: 0);
    final route = schedule.route();
    final provider = _Reports();
    await _open(
      tester,
      schedule,
      provider,
      SingleChildScrollView(
        child: ServiceUpdates(route: route, arriveBy: route.arriveAt),
      ),
    );
    await _tap(tester, find.text('Check train'));
    provider.answer.complete(TrainReport(state: TrainState.notStarted, observedAt: now, fetchedAt: now));
    await tester.pumpAndSettle();
    expect(find.textContaining('Departure is unconfirmed'), findsOneWidget);
    expect(find.textContaining('min late'), findsNothing);
  });

  testWidgets('search number, day switch, schedule details, no calls for future service', (tester) async {
    final schedule = _Schedule(DateTime.now());
    final provider = _Reports();
    await _open(tester, schedule, provider, const LocalTrains());
    await tester.enterText(find.byKey(const Key('train-search')), '00123');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Tomorrow'));
    await _tap(tester, find.textContaining('Train 00123'));
    expect(find.text('Check train'), findsNothing);
    expect(find.textContaining('Check on the day'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Scheduled stops · IST'),
      160,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );
    await _tap(tester, find.text('Scheduled stops · IST'));
    expect(find.textContaining('Arr '), findsWidgets);
    expect(provider.calls, isEmpty);
  });
}
