import 'dart:io';

import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/app/theme.dart';
import 'package:commute_planner/core/api/directions_source.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/api/mock_directions_client.dart';
import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/core/db/seed.dart';
import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/places/data/place_repository.dart';
import 'package:commute_planner/features/plan/data/plan_repository.dart';
import 'package:commute_planner/features/plan/data/trip_planner.dart';
import 'package:commute_planner/features/plan/ui/add_trip_sheet.dart';
import 'package:commute_planner/features/plan/ui/route_options.dart';
import 'package:commute_planner/features/route/data/local_rail.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/route/data/train_checks.dart';
import 'package:commute_planner/features/route/ui/service_updates.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class _ShortJourneys extends MockDirectionsClient {
  String? unavailable;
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
    if (unavailable == fromName) return [];
    final leave = arriveBy.subtract(const Duration(minutes: 20));
    return [
      RouteResult(
        [RouteLeg('BUS', 'Test', fromName!, toName!, 20, 10, departAt: leave, arriveAt: arriveBy)],
        leave,
        arriveBy,
      ),
    ];
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<PlanRepository> _open(WidgetTester tester, DirectionsSource client, List<Place> pins) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final db = AppDatabase(NativeDatabase.memory());
  addTearDown(db.close);
  final places = PlaceRepository(db);
  final saved = [for (final pin in pins) await places.save(pin)];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        placesProvider.overrideWithValue(saved),
        directionsProvider.overrideWithValue(client),
        ntesProvider.overrideWithValue(null),
        railcoreProvider.overrideWithValue(null),
        lokoProvider.overrideWith((_) => fail('Planning must not contact Loko')),
      ],
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(onPressed: () => showAddTripSheet(context), child: const Text('Plan')),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, find.text('Plan'));
  return PlanRepository(db);
}

final _toggle = find.byKey(const Key('toggle-trip-stop'));
final _shorter = find.ancestor(of: find.byTooltip('Shorten break by 5 min'), matching: find.byType(IconButton));
final _longer = find.ancestor(of: find.byTooltip('Extend break by 5 min'), matching: find.byType(IconButton));
final _save = find.widgetWithText(FilledButton, 'Plan it');
RouteResult _preview(WidgetTester tester) => tester.widget<ServiceUpdates>(find.byType(ServiceUpdates)).route;

RouteLeg _break(RouteResult route, String stop, int minutes) {
  final leg = route.legs.singleWhere((l) => l.isBreak);
  final index = route.legs.indexOf(leg);
  expect((leg.from, leg.to, leg.minutes), (stop, stop, minutes));
  expect(index, inInclusiveRange(1, route.legs.length - 2));
  expect(leg.arriveAt!.difference(leg.departAt!).inMinutes, greaterThanOrEqualTo(minutes));
  expect(route.legs[index - 1].arriveAt?.isAfter(leg.departAt!), isNot(true));
  expect(route.legs[index + 1].departAt?.isBefore(leg.arriveAt!), isNot(true));
  return leg;
}

void main() {
  testWidgets('break controls enforce both limits and removing the stop saves a direct journey', (tester) async {
    final plans = await _open(tester, _ShortJourneys(), examplePlaces().take(3).toList());
    expect(find.text('25 min · ₹10'), findsOneWidget);
    await _tap(tester, _toggle);
    _break(_preview(tester), 'Gym', 15);
    expect(find.text('60 min · ₹20'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await _tap(tester, _shorter);
    }
    _break(_preview(tester), 'Gym', 5);
    expect(find.text('50 min · ₹20'), findsOneWidget);
    expect(tester.widget<IconButton>(_shorter).onPressed, isNull);
    for (var i = 5; i < 120; i += 5) {
      await _tap(tester, _longer);
    }
    _break(_preview(tester), 'Gym', 120);
    expect(tester.widget<IconButton>(_longer).onPressed, isNull);
    await _tap(tester, _toggle);
    expect(find.text('Minimum break'), findsNothing);
    expect(_preview(tester).legs.single.isBreak, isFalse);
    await _tap(tester, _save);
    final saved = (await plans.all()).single;
    expect((saved.viaPlaceId, saved.breakMinutes), (null, 0));
    expect(cachedRoute(saved)!.legs.single.isBreak, isFalse);
  });

  testWidgets('unavailable section never saves a direct or partial journey behind the selected stop', (tester) async {
    final source = _ShortJourneys();
    final plans = await _open(tester, source, examplePlaces().take(3).toList());
    for (final missing in ['Home', 'Gym']) {
      source.unavailable = missing;
      await _tap(tester, _toggle);
      expect(find.textContaining('No route fits'), findsOneWidget);
      expect(find.text('Save without route'), findsNothing);
      expect(tester.widget<FilledButton>(_save).onPressed, isNull);
      expect(find.byType(ServiceUpdates), findsNothing);
      expect(await plans.all(), isEmpty);
      source.unavailable = null;
      await _tap(tester, _toggle);
      expect(tester.widget<FilledButton>(_save).onPressed, isNotNull);
    }
  });

  testWidgets('two pins explain how to add a stop without changing the existing preview', (tester) async {
    await _open(tester, _ShortJourneys(), examplePlaces().take(2).toList());
    final before = _preview(tester);
    await _tap(tester, _toggle);
    expect(find.textContaining('third pin'), findsOneWidget);
    expect(_preview(tester), same(before));
    expect(find.text('Minimum break'), findsNothing);
  });

  const path = String.fromEnvironment('RAIL_TEST_FEED');
  if (path.isNotEmpty) {
    for (final (start, stop, end) in [
      ('rail_sealdah', 'rail_dum_dum', 'rail_barrackpore'),
      ('bus_gariahat', 'rail_sealdah', 'rail_dum_dum'),
      ('bus_alipore_zoo', 'rail_sealdah', 'rail_dum_dum'),
    ]) {
      testWidgets('offline GTFS preview and save $start → $stop → $end', (tester) async {
        // Prewarm the production loader and parser with an intercepted ZIP.
        // Test only public station pins, with no location or live traffic.
        int loads = 0;
        final local = MockClient((request) async {
          expect(request.url.toString(), GtfsClient.defaultFeed);
          loads++;
          return http.Response.bytes(File(path).readAsBytesSync(), 200);
        });
        addTearDown(local.close);
        final client = GtfsClient(httpClient: local, endpoint: GtfsClient.defaultFeed, realtimeUrl: '');
        final feed = (await tester.runAsync(() => client.schedule()))!;
        Place pin(String id) {
          final s = feed.stops.singleWhere((s) => s.id == id);
          return Place(name: s.name, lat: s.lat, lng: s.lng);
        }

        final via = pin(stop);
        final plans = await _open(tester, client, [pin(start), pin(end), via]);
        await _tap(tester, _toggle);
        expect(find.text('Minimum break'), findsOneWidget);
        final options = tester.widget<RouteOptions>(find.byType(RouteOptions));
        for (final candidate in options.routes) {
          _break(candidate, via.name, 15);
        }
        await _tap(tester, find.byTooltip('Next route'));
        final chosen = _preview(tester);
        expect(chosen.chosen, isTrue);
        expect(chosen.variant, options.routes[1].variant);
        final pause = _break(chosen, via.name, 15);
        expect(
          find.textContaining('${via.name} · ${fmtTime(pause.departAt!)}–${fmtTime(pause.arriveAt!)}'),
          findsOneWidget,
        );
        final modes = chosen.legs.map((leg) => leg.mode);
        expect(modes, contains('TRAIN'));
        if (start == 'bus_alipore_zoo') {
          expect(modes, contains('BUS'));
          expect(chosen.legs.where((l) => l.mode == 'BUS').every((l) => l.ride?.estimated == true), isTrue);
        }
        await _tap(tester, find.text('All stops and times'));
        expect(find.textContaining('Timetable ${feed.version}'), findsOneWidget);
        await _tap(tester, _save);
        expect(find.byType(AddTripSheet), findsNothing);
        final trip = (await plans.all()).single;
        expect((trip.viaPlaceId, trip.breakMinutes), (3, 15));
        expect(trip.arriveBy, atTime(tomorrowDate(), 10, 0));
        expect(trip.leaveAt, chosen.leaveAt.subtract(const Duration(minutes: 5)));
        expect(chosen.arriveAt.isAfter(trip.arriveBy), isFalse);
        expect(cachedRoute(trip)!.toJson(), chosen.toJson());
        expect(loads, 1);
        debugPrint(
          'Checked ${fmtShortDay(trip.date)} · ${fmtTime(trip.leaveAt!)} → ${fmtTime(chosen.arriveAt)} · '
          '${chosen.legs.map((l) => trainNumber(l) ?? l.line ?? l.mode).join(' → ')} · '
          '${via.name} ${fmtTime(pause.departAt!)}–${fmtTime(pause.arriveAt!)}',
        );
      });
    }
  }
}
