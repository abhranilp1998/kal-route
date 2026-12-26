import 'dart:io';

import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/app/theme.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/geo/location_service.dart';
import 'package:commute_planner/features/compare/data/comparison.dart';
import 'package:commute_planner/features/compare/ui/compare_screen.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/route/data/train_checks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

final _start = Place(name: 'Esplanade', lat: 22.5646, lng: 88.3510);
final _stops = <Visit>[
  (place: Place(name: 'A', lat: 22.5014, lng: 88.36175), minutes: 45),
  (place: Place(name: 'B', lat: 22.51951, lng: 88.36610), minutes: 30),
  (place: Place(name: 'C', lat: 22.555128, lng: 88.350044), minutes: 10),
];
final _by = DateTime.utc(2026, 12, 27, 8, 30);

class _Location extends LocationService {
  int requests = 0;
  bool fail = false;
  @override
  Future<({double lat, double lng})> current() async {
    requests++;
    if (fail) throw LocationUnavailable('Location is off');
    return (lat: _start.lat, lng: _start.lng);
  }
}

class _Service extends GtfsClient {
  _Service() : super(realtimeUrl: '');
  String? unavailable;
  int requests = 0;
  bool limited = false;
  @override
  Future<List<RouteResult>> transitRoutes({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    required DateTime arriveBy,
    String? fromName,
    String? toName,
  }) async {
    requests++;
    if (toName == unavailable ||
        (limited && fromName == _start.name && arriveBy.isBefore(_by.subtract(const Duration(minutes: 66))))) {
      return [];
    }
    final bus = arriveBy.subtract(const Duration(minutes: 20));
    final metro = arriveBy.subtract(const Duration(minutes: 30));
    return [
      RouteResult(
        [
          RouteLeg('WALK', null, fromName!, 'Hub', 6, 0),
          RouteLeg(
            'BUS',
            'B1',
            'Hub',
            toName!,
            14,
            10,
            departAt: bus.add(const Duration(minutes: 6)),
            arriveAt: arriveBy,
          ),
        ],
        bus,
        arriveBy,
      ),
      RouteResult(
        [RouteLeg('METRO', 'M1', fromName, toName, 30, null, departAt: metro, arriveAt: arriveBy)],
        metro,
        arriveBy,
      ),
      // Both of these are quicker but outside the permitted travel window.
      RouteResult(
        [RouteLeg('BUS', 'Late', fromName, toName, 10, 15)],
        arriveBy,
        arriveBy.add(const Duration(minutes: 10)),
      ),
      RouteResult(
        [RouteLeg('BUS', 'Past', fromName, toName, 10, 15)],
        arriveBy.subtract(const Duration(days: 3)),
        arriveBy.subtract(const Duration(days: 3, minutes: -10)),
      ),
    ];
  }
}

Future<List<Comparison>> _run({
  GtfsClient? source,
  List<Visit>? stops,
  bool together = true,
  CompareSettings settings = const CompareSettings(),
  DateTime? now,
  bool Function()? cancelled,
}) => compareTrips(
  source: source ?? _Service(),
  origin: _start,
  destinations: stops ?? _stops,
  together: together,
  by: _by,
  settings: settings,
  clock: () => now ?? _by.subtract(const Duration(hours: 15)),
  cancelled: cancelled,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Each outing has three reachable legs and counts all visits and one early start', () async {
    final all = await _run();
    expect(all.map((c) => c.order.map((v) => v.place.name).join()).toSet(), {'ABC', 'ACB', 'BAC', 'BCA', 'CAB', 'CBA'});
    for (final c in all) {
      expect(c.problem, isNull);
      expect(c.minutes, 3 * 20 + 85 + 5);
      expect(c.visits, 85);
      expect(c.finish, _by.add(Duration(minutes: c.order.last.minutes)));
      expect(c.walking, 18);
      expect(c.fare, 30);
      expect(c.sections.first.from, _start);
      for (var i = 1; i < c.sections.length; i++) {
        final prev = c.sections[i - 1];
        expect(c.sections[i].from, prev.visit.place);
        expect(c.sections[i].best.leaveAt.difference(prev.best.arriveAt).inMinutes, prev.visit.minutes);
      }
    }
  });

  test('Separate trips do not include visits, and an unavailable trip leaves others intact', () async {
    final all = await _run(source: _Service()..unavailable = 'B', together: false);
    expect(all.length, 3);
    expect(all[1].problem, contains('to B'));
    expect(all[1].sections, isEmpty);
    for (final c in [all.first, all.last]) {
      expect(c.sections.single.from, _start);
      expect(c.minutes, 25);
      expect(c.sections.single.options.length, 2);
    }
  });

  test('Walking speed and road allowance affect totals without moving timetable times', () async {
    final c = (await _run(together: false, settings: const CompareSettings(speed: 3, roadPercent: 30))).first;
    expect(c.walking, 9);
    expect(c.extra, 8);
    expect(c.minutes, 33);
    expect(c.arrive, _by);
    expect(c.finish, _by.add(const Duration(minutes: 8)));
    expect(c.leave, _by.subtract(const Duration(minutes: 25)));
    final low = (await _run(together: false, settings: const CompareSettings(speed: 3, walkLimit: 8))).first;
    expect(low.walking, 0);
    expect(low.fare, isNull);
    expect(low.sections.single.options.length, 1);
    final delayed = (await _run(
      together: false,
      settings: const CompareSettings(speed: 3, roadPercent: 50, priority: Priority.road),
    )).first;
    expect(delayed.road, 0);
  });

  test('Retry with a later departure when a preferred onward connection cannot be reached', () async {
    final all = await _run(
      source: _Service()..limited = true,
      stops: _stops.take(2).toList(),
      settings: const CompareSettings(priority: Priority.walking),
    );
    final ab = all.singleWhere((c) => c.order.first.place.name == 'A');
    expect(ab.problem, isNull);
    expect(ab.sections.last.best.walkMinutes, 6);
  });

  test('No expired starts, duplicate pins, fourth stops, or requests after cancellation', () async {
    final expired = await _run(together: false, now: _by.subtract(const Duration(minutes: 25)));
    expect(expired.every((c) => c.problem != null), isTrue);
    await expectLater(
      _run(stops: [_stops.first, (place: _stops.first.place.copyWith(lat: 22.501401), minutes: 1)]),
      throwsArgumentError,
    );
    await expectLater(_run(stops: [..._stops, (place: _start, minutes: 0)]), throwsArgumentError);
    final source = _Service();
    expect(await _run(source: source, cancelled: () => source.requests > 0), isEmpty);
    expect(source.requests, 1);
  });

  test('Transfer warning accounts for the walk across a station', () {
    final r = RouteResult(
      [
        RouteLeg('BUS', 'B', 'Start', 'Corner', 10, 10, arriveAt: _by),
        const RouteLeg('WALK', null, 'Corner', 'Station', 6, 0),
        RouteLeg('TRAIN', 'Rail', 'Station', 'End', 10, 15, departAt: _by.add(const Duration(minutes: 9))),
      ],
      _by.subtract(const Duration(minutes: 10)),
      _by.add(const Duration(minutes: 19)),
    );
    expect(tightTransfer(r), contains('3 min'));
  });

  const path = String.fromEnvironment('RAIL_TEST_FEED');
  if (path.isNotEmpty) {
    test('Real Kolkata timetable, public Esplanade start, all three destinations and six orders', () async {
      int loads = 0;
      final local = MockClient((request) async {
        expect(request.url.toString(), GtfsClient.defaultFeed);
        loads++;
        return http.Response.bytes(File(path).readAsBytesSync(), 200);
      });
      addTearDown(local.close);
      final client = GtfsClient(httpClient: local, endpoint: GtfsClient.defaultFeed, realtimeUrl: '');
      for (final together in [false, true]) {
        final all = await _run(source: client, together: together);
        expect(all.length, together ? 6 : 3);
        for (final c in all) {
          expect(c.problem, isNull, reason: c.problem);
          for (final s in c.sections) {
            expect(s.best.arriveAt.isAfter(s.deadline), isFalse);
            expect(s.best.legs, isNotEmpty);
          }
        }
      }
      expect(loads, 1);
    });
  }

  testWidgets('Small phone, GPS on demand, recover after denial, compare all orders and inspect a leg', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final location = _Location()..fail = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          directionsProvider.overrideWithValue(_Service()),
          placesProvider.overrideWithValue(<Place>[]),
          locationServiceProvider.overrideWithValue(location),
          ntesProvider.overrideWithValue(null),
          railcoreProvider.overrideWithValue(null),
        ],
        child: MaterialApp(theme: buildTheme(), home: const CompareScreen()),
      ),
    );
    Future<void> tap(String label) async {
      final target = find.text(label).first;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    expect(location.requests, 0);
    await tap('Use my location');
    expect(find.text('Location is off'), findsOneWidget);
    location.fail = false;
    await tap('Use my location');
    expect(find.text('My location'), findsOneWidget);
    expect(find.textContaining('Checked at'), findsOneWidget);
    await tap('Use Kolkata outing');
    await tester.drag(find.byType(ListView).first, const Offset(0, 600));
    await tester.pumpAndSettle();
    await tap('All orders');
    await tap('Compare 6 orders');
    expect(find.textContaining('6 of 6 available'), findsOneWidget);
    expect(find.textContaining('Scheduled arrival'), findsWidgets);
    expect(location.requests, 2);
    await tap('See leg & start journey');
    expect(find.text('Start journey'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
