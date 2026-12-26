import 'dart:async';

import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/api/mock_directions_client.dart';
import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/core/db/seed.dart';
import 'package:commute_planner/core/notifications/nightly_job.dart';
import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/plan/data/trip.dart';
import 'package:commute_planner/features/plan/data/trip_planner.dart';
import 'package:commute_planner/features/plan/ui/add_trip_sheet.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/settings/data/prefs.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Deferred extends MockDirectionsClient {
  final calls = <Completer<List<RouteResult>>>[];
  @override
  Future<List<RouteResult>> transitRoutes({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    required DateTime arriveBy,
    String? fromName,
    String? toName,
  }) {
    final next = Completer<List<RouteResult>>();
    calls.add(next);
    return next.future;
  }
}

class _ChangedPins extends PlanActions {
  _ChangedPins(super.ref);

  @override
  Future<Trip> addTrip(Trip trip, {required Place from, required Place to, Place? via}) async {
    throw const DirectionsException('CHANGED');
  }
}

void main() {
  final day = tomorrowDate();
  final end = atTime(day, 10, 0);
  RouteResult sample() => RouteResult([const RouteLeg('BUS', '45B', 'A', 'B', 30, null)], atTime(day, 9, 30), end);
  test('invalid preferences and corrupt cached directions cannot brick startup', () async {
    SharedPreferences.setMockInitialValues({'prefs_v1': '{'});
    expect((await PrefsStore.load()).notifyHour, 21);
    final p = Prefs.fromJson({'notifyHour': 48, 'notifyMinute': -1, 'bufferMinutes': 400, 'priority': 'obsolete'});
    expect([p.notifyHour, p.notifyMinute, p.bufferMinutes, p.priority], [23, 0, 30, 'fastest']);
    final trip = Trip(date: day, fromPlaceId: 1, toPlaceId: 2, arriveBy: end);
    for (final value in ['{', '{}', 'null', '[]', '{"legs":[{}]}', RouteResult([], day, end).toJson()]) {
      trip.cachedRouteJson = value;
      expect(cachedRoute(trip), isNull);
    }
  });

  group('trip actions', () {
    late AppDatabase db;
    late ProviderContainer container;
    late _Deferred source;
    late Place a, b;
    late Trip trip;
    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      source = _Deferred();
      container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db), directionsProvider.overrideWithValue(source)],
      );
      final places = container.read(placeRepoProvider);
      a = await places.save(examplePlaces().first);
      b = await places.save(examplePlaces()[1]);
      trip = Trip(date: day, fromPlaceId: a.id, toPlaceId: b.id, arriveBy: end);
    });
    tearDown(() async {
      container.dispose();
      await db.close();
    });
    test('a renamed stop invalidates the preview even if its coordinates are unchanged', () async {
      final actions = container.read(planActionsProvider);
      final via = await container.read(placeRepoProvider).save(examplePlaces()[2]);
      trip.viaPlaceId = via.id;
      trip.breakMinutes = 15;
      await actions.savePlace(via.copyWith(name: 'Meeting point'));
      await expectLater(actions.addTrip(trip, from: a, via: via, to: b), throwsA(isA<DirectionsException>()));
    });
    test('save commits the accepted preview once and rejects stale pins', () async {
      final actions = container.read(planActionsProvider);
      final incoming = planTrip(trip, from: a, to: b, client: source, prefs: Prefs());
      source.calls.single.complete([sample()]);
      await incoming;
      await actions.addTrip(trip, from: a, to: b);
      expect(source.calls, hasLength(1));
      expect(trip.leaveAt, atTime(day, 9, 25));
      await expectLater(actions.addTrip(trip, from: a, to: b), throwsA(isA<DirectionsException>()));
      trip.id = 0;
      await actions.savePlace(a.copyWith(lat: a.lat + 0.005));
      await expectLater(actions.addTrip(trip, from: a, to: b), throwsA(isA<DirectionsException>()));
      expect(await container.read(planRepoProvider).all(), hasLength(1));
    });
    test('failed replan reports no route and does not replace the last good cache', () async {
      trip.cachedRouteJson = sample().toJson();
      final plans = container.read(planRepoProvider);
      await plans.save(trip);
      final result = container.read(planActionsProvider).replan(trip.id);
      while (source.calls.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      source.calls.single.complete([]);
      await expectLater(result, throwsA(isA<DirectionsException>().having((e) => e.status, 'status', 'ZERO_RESULTS')));
      expect((await plans.byId(trip.id))!.cachedRouteJson, trip.cachedRouteJson);
    });
    test('same-day planning rejects the past and mismatched arrival dates', () async {
      final actions = container.read(planActionsProvider);
      final today = todayDate();
      trip.date = today;
      await expectLater(actions.addTrip(trip, from: a, to: b), throwsA(isA<DirectionsException>()));
      trip.arriveBy = today;
      await expectLater(actions.addTrip(trip, from: a, to: b), throwsA(isA<DirectionsException>()));
      trip.arriveBy = day.subtract(const Duration(milliseconds: 1));
      await actions.addTrip(trip, from: a, to: b);
      final plans = container.read(planRepoProvider);
      expect(await plans.tripsOn(today), hasLength(1));
      expect(await plans.tripsOn(day), isEmpty);
    });
    test('one failed timetable request serves the entire nightly batch', () async {
      final plans = container.read(planRepoProvider);
      await plans.save(trip);
      await plans.save(Trip(date: day, fromPlaceId: b.id, toPlaceId: a.id, arriveBy: end));
      var count = 0;
      final offline = GtfsClient(
        httpClient: MockClient((_) async {
          count++;
          return http.Response('offline', 503);
        }),
      );
      final summary = await runNightlyPlan(db, offline, Prefs());
      expect(count, 1);
      expect(summary.failed, 2);
      expect(summary.firstLeave, isNull);
    });
  });

  testWidgets('a failed save after choosing an alternative clears stale choices and allows retry', (tester) async {
    final source = _Deferred();
    final places = examplePlaces().take(2).toList();
    places.first.id = 1;
    places.last.id = 2;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          placesProvider.overrideWithValue(places),
          directionsProvider.overrideWithValue(source),
          planActionsProvider.overrideWith((ref) => _ChangedPins(ref)),
        ],
        child: const MaterialApp(home: Scaffold(body: AddTripSheet())),
      ),
    );
    await tester.pump();
    final alternative = RouteResult([const RouteLeg('BUS', '11', 'A', 'B', 35, 8)], atTime(day, 9, 25), end);
    source.calls.single.complete([sample(), alternative]);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Next route'));
    await tester.tap(find.byTooltip('Next route'));
    await tester.pumpAndSettle();
    expect(find.text('ROUTES · 2/2'), findsOneWidget);
    await tester.ensureVisible(find.text('Plan it'));
    await tester.tap(find.text('Plan it'));
    await tester.pumpAndSettle();
    expect(find.textContaining('places changed'), findsOneWidget);
    expect(find.byTooltip('Next route'), findsNothing);
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pump();
    source.calls.last.complete([sample()]);
    await tester.pumpAndSettle();
    expect(find.text('Plan it'), findsOneWidget);
    expect(find.textContaining('places changed'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('changing a pin invalidates pending previews and duplicate choices disable saving', (tester) async {
    final source = _Deferred();
    final places = examplePlaces();
    for (var i = 0; i < places.length; i++) {
      places[i].id = i + 1;
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [placesProvider.overrideWithValue(places), directionsProvider.overrideWithValue(source)],
        child: const MaterialApp(home: Scaffold(body: AddTripSheet())),
      ),
    );
    await tester.pump();
    expect(source.calls, hasLength(1));
    await tester.tap(find.text('Gym').last);
    await tester.pump();
    expect(source.calls, hasLength(2));
    await tester.tap(find.text('Home').last);
    await tester.pump();
    source.calls.last.complete([sample()]);
    source.calls.first.completeError(const DirectionsException('TIMEOUT'));
    await tester.pumpAndSettle();
    expect(find.text('Pick two different places'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(find.textContaining('took too long'), findsNothing);
    await tester.tap(find.text('College').last);
    await tester.pump();
    source.calls.last.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('Save without route'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
