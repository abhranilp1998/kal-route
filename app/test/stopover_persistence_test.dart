import 'package:commute_planner/app/providers.dart';
import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/core/api/mock_directions_client.dart';
import 'package:commute_planner/core/api/train_report.dart';
import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/core/db/seed.dart';
import 'package:commute_planner/core/notifications/nightly_job.dart';
import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/places/data/place_repository.dart';
import 'package:commute_planner/features/plan/data/plan_repository.dart';
import 'package:commute_planner/features/plan/data/trip.dart';
import 'package:commute_planner/features/plan/data/trip_planner.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/route/data/train_checks.dart';
import 'package:commute_planner/features/settings/data/prefs.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Routes extends MockDirectionsClient {
  final sections = <(String?, String?)>[];
  bool failFirstSection = false;
  RouteResult? train;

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
    sections.add((fromName, toName));
    if (failFirstSection && fromName == 'Home') return [];
    if (train case final route?) return [route];
    final start = arriveBy.subtract(const Duration(minutes: 20));
    return [
      RouteResult(
        [RouteLeg('BUS', '45B', fromName!, toName!, 20, 10, departAt: start, arriveAt: arriveBy)],
        start,
        arriveBy,
      ),
    ];
  }
}

class _Checks extends TrainChecks {
  void setChecks(Checks checks) => state = checks;
}

void main() {
  late AppDatabase db;
  late ProviderContainer scope;
  late PlaceRepository places;
  late PlanRepository plans;
  late PlanActions actions;
  late _Routes source;
  late Place from, via, to;
  late Trip trip;
  final changed = throwsA(isA<DirectionsException>().having((e) => e.status, 'status', 'CHANGED'));

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    source = _Routes();
    scope = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        directionsProvider.overrideWithValue(source),
        trainChecksProvider.overrideWith(_Checks.new),
      ],
    );
    places = scope.read(placeRepoProvider);
    plans = scope.read(planRepoProvider);
    actions = scope.read(planActionsProvider);
    final pins = examplePlaces();
    from = await places.save(pins[0]);
    via = await places.save(pins[1]);
    to = await places.save(pins[2]);
    final day = tomorrowDate();
    trip = Trip(
      date: day,
      fromPlaceId: from.id,
      toPlaceId: to.id,
      viaPlaceId: via.id,
      breakMinutes: 15,
      arriveBy: atTime(day, 10, 0),
    );
  });
  tearDown(() async {
    scope.dispose();
    await db.close();
  });

  test('one saved trip survives manual and nightly refresh with both sections and one break', () async {
    await planTrip(trip, from: from, via: via, to: to, client: source, prefs: Prefs());
    await actions.addTrip(trip, from: from, via: via, to: to);
    expect((await plans.all()).single.id, trip.id);
    await actions.replan(trip.id);
    final summary = await runNightlyPlan(db, source, Prefs());
    expect((summary.failed, summary.tripCount), (0, 1));
    expect(summary.firstLeave, trip.arriveBy.subtract(const Duration(hours: 1)));
    expect(source.sections, [
      for (var i = 0; i < 3; i++) ...[('College', 'Gym'), ('Home', 'College')],
    ]);
    final saved = (await plans.all()).single;
    expect((saved.viaPlaceId, saved.breakMinutes, saved.status), (via.id, 15, TripStatus.notified));
    expect(cachedRoute(saved)!.legs.map((l) => l.mode), ['BUS', 'BREAK', 'BUS']);
    expect(cachedRoute(saved)!.legs[1].from, 'College');
  });

  test('unavailable first section cannot replace a complete itinerary in either refresh path', () async {
    await planTrip(trip, from: from, via: via, to: to, client: source, prefs: Prefs());
    await actions.addTrip(trip, from: from, via: via, to: to);
    source.failFirstSection = true;
    await expectLater(actions.replan(trip.id), throwsA(isA<DirectionsException>()));
    final summary = await runNightlyPlan(db, source, Prefs());
    expect((summary.failed, summary.firstLeave), (1, null));
    final saved = (await plans.all()).single;
    expect((saved.cachedRouteJson, saved.status), (trip.cachedRouteJson, TripStatus.planned));
    expect(source.sections.every((s) => s != ('Home', 'Gym')), isTrue);
  });

  test('missing, duplicate and changed stop pins and invalid breaks cannot be committed', () async {
    Future<Trip> save(Place? stop) => actions.addTrip(trip, from: from, to: to, via: stop);
    await expectLater(save(null), changed);
    await expectLater(save(from), changed);
    await expectLater(save(via.copyWith(lat: double.nan)), changed);
    final duplicate = await places.save(via.copyWith(lat: from.lat, lng: from.lng));
    await expectLater(save(duplicate), changed);
    await expectLater(save(via), changed);
    await places.save(via);
    for (final minutes in [-1, 0, 4, 121]) {
      trip.breakMinutes = minutes;
      await expectLater(save(via), changed);
      await expectLater(plans.save(trip), throwsArgumentError);
    }
    trip
      ..breakMinutes = 15
      ..viaPlaceId = null;
    await expectLater(save(null), changed);
    expect(await plans.all(), isEmpty);
    trip
      ..breakMinutes = 5
      ..viaPlaceId = via.id;
    await save(via);
    trip.breakMinutes = 120;
    await plans.save(trip);
    expect((await plans.all()).single.breakMinutes, 120);
  });

  test('moving a stop clears cached times, keeps the stop and rejects a late stale refresh', () async {
    await planTrip(trip, from: from, via: via, to: to, client: source, prefs: Prefs());
    trip.status = TripStatus.notified;
    await plans.save(trip);
    await places.save(via.copyWith(lat: via.lat + 0.001));
    final saved = (await plans.all()).single;
    expect((saved.viaPlaceId, saved.breakMinutes, saved.status), (via.id, 15, TripStatus.planned));
    expect((saved.cachedRouteJson, saved.leaveAt, saved.routeFetchedAt, saved.routeSource), (null, null, null, null));
    expect(
      await plans.saveRefresh(
        trip,
        from: from,
        to: to,
        via: via,
        previousFetch: trip.routeFetchedAt,
        previousRoute: trip.cachedRouteJson,
      ),
      isFalse,
    );
    await actions.replan(trip.id);
    expect(cachedRoute((await plans.all()).single)!.legs[1].mode, 'BREAK');
    await places.delete(via.id);
    expect(await plans.all(), isEmpty);
    expect((await places.all()).map((p) => p.id), [from.id, to.id]);
  });

  test('a refresh cannot overwrite a newer break, replacement stop or changed pin even with identical cache', () async {
    await plans.save(trip);
    final newer = (await plans.byId(trip.id))!;
    await planTrip(trip, from: from, via: via, to: to, client: source, prefs: Prefs());
    Future<bool> refresh() =>
        plans.saveRefresh(trip, from: from, to: to, via: via, previousFetch: null, previousRoute: null);
    await plans.save(newer..breakMinutes = 45);
    expect(await refresh(), isFalse);
    final other = await places.save(examplePlaces().last);
    await plans.save(
      newer
        ..breakMinutes = 15
        ..viaPlaceId = other.id,
    );
    expect(await refresh(), isFalse);
    await plans.save(newer..viaPlaceId = via.id);
    await places.save(via.copyWith(lng: via.lng + 0.02));
    expect(await refresh(), isFalse);
  });

  test('renaming a stop invalidates its timeline and rejects late previews and refreshes', () async {
    await planTrip(trip, from: from, via: via, to: to, client: source, prefs: Prefs());
    await plans.save(trip..status = TripStatus.notified);
    final id = trip.id;
    // Address and icon changes alone do not affect the route.
    await places.save(via.copyWith(address: 'Gate 2', emoji: '🚌'));
    expect((await plans.byId(id))!.cachedRouteJson, trip.cachedRouteJson);
    final renamed = await places.save(via.copyWith(name: 'Clinic'));
    final saved = (await plans.byId(id))!;
    expect((saved.viaPlaceId, saved.breakMinutes, saved.status), (via.id, 15, TripStatus.planned));
    expect((saved.cachedRouteJson, saved.leaveAt, saved.routeFetchedAt, saved.routeSource), (null, null, null, null));
    // Even an empty original cache and matching status cannot bypass the name check.
    trip.status = TripStatus.planned;
    for (final stop in [via, renamed]) {
      expect(
        await plans.saveRefresh(trip, from: from, to: to, via: stop, previousFetch: null, previousRoute: null),
        isFalse,
      );
    }
    await expectLater(actions.addTrip(trip..id = 0, from: from, via: via, to: to), changed);
    expect(await plans.all(), hasLength(1));
    await actions.replan(id);
    expect(cachedRoute((await plans.byId(id))!)!.legs[1].from, 'Clinic');
  });

  test('an old preview cannot bypass a longer break or a different stop with the same label', () async {
    await planTrip(trip, from: from, via: via, to: to, client: source, prefs: Prefs());
    await plans.save(trip);
    final replacement = await places.save(via.copyWith(id: 0, lng: via.lng + 0.01));
    expect(cachedRoute(trip)!.legs[1].viaPlaceId, via.id);
    trip.breakMinutes = 120;
    expect(cachedRoute(trip), isNull);
    await expectLater(plans.save(trip), throwsArgumentError);
    trip
      ..breakMinutes = 15
      ..viaPlaceId = replacement.id;
    expect(cachedRoute(trip), isNull);
    await expectLater(plans.save(trip), throwsArgumentError);
    final saved = (await plans.byId(trip.id))!;
    expect((saved.viaPlaceId, saved.breakMinutes), (via.id, 15));
    expect(cachedRoute(saved), isNotNull);
    trip
      ..viaPlaceId = null
      ..breakMinutes = 0;
    expect(cachedRoute(trip), isNull);
  });

  test('a cached break must be unique, timed and between both sections, including overnight', () async {
    final midnight = trip.date;
    final start = midnight.subtract(const Duration(minutes: 25));
    final end = midnight.add(const Duration(minutes: 25));
    final before = midnight.subtract(const Duration(minutes: 10));
    final after = midnight.add(const Duration(minutes: 10));
    final first = RouteLeg('TRAIN', '1', 'Home', via.name, 15, null, departAt: start, arriveAt: before);
    final last = RouteLeg('TRAIN', '2', via.name, 'Gym', 15, null, departAt: after, arriveAt: end);
    RouteLeg stop(DateTime? a, DateTime? b) =>
        RouteLeg('BREAK', null, via.name, via.name, 15, 0, departAt: a, arriveAt: b, viaPlaceId: via.id);
    final valid = stop(before, after);
    for (final legs in [
      [first, last],
      [first, valid, valid, last],
      [valid, last],
      [first, valid],
      [first, stop(null, after), last],
      [first, stop(before, null), last],
      [first, stop(after, before), last],
      [first, stop(before, midnight), last],
      [first, stop(start, after), last],
      [first, stop(before, end), last],
      [first, stop(before.subtract(const Duration(minutes: 1)), after), last],
      [first, stop(before, after.add(const Duration(minutes: 1))), last],
    ]) {
      trip.cachedRouteJson = RouteResult(legs, start, end).toJson();
      expect(cachedRoute(trip), isNull);
      await expectLater(plans.save(trip), throwsArgumentError);
    }
    expect(await plans.all(), isEmpty);
    trip.cachedRouteJson = RouteResult([first, valid, last], start, end).toJson();
    await plans.save(trip);
    expect(cachedRoute((await plans.all()).single)!.legs[1].minutes, 15);
  });

  test('a pending or cancelled train blocks refresh of an existing trip without changing the saved route', () async {
    trip
      ..breakMinutes = 0
      ..viaPlaceId = null;
    await planTrip(trip, from: from, to: to, client: source, prefs: Prefs());
    await plans.save(trip);
    final start = trip.arriveBy.subtract(const Duration(minutes: 20));
    final leg = RouteLeg(
      'TRAIN',
      'Local',
      'Home',
      'Gym',
      20,
      null,
      departAt: start,
      arriveAt: trip.arriveBy,
      ride: const ScheduledRide(
        tripId: 'rail_00123',
        serviceDate: 20261225,
        startTime: 34800,
        board: 0,
        alight: 1,
        estimated: false,
        calls: [],
      ),
    );
    source.train = RouteResult([leg], start, trip.arriveBy, feedVersion: 'mock');
    final key = checkKey('mock', leg, RailSource.loko);
    final checks = scope.read(trainChecksProvider.notifier) as _Checks;
    final now = DateTime.now();
    for (final report in [
      const CheckResult(busy: true),
      CheckResult(
        report: TrainReport(state: TrainState.cancelled, observedAt: now, fetchedAt: now),
      ),
    ]) {
      checks.setChecks({key: report});
      await expectLater(
        actions.replan(trip.id),
        throwsA(isA<DirectionsException>().having((e) => e.status, 'status', 'TRAIN_RISK')),
      );
      expect((await plans.byId(trip.id))!.cachedRouteJson, trip.cachedRouteJson);
    }
    checks.setChecks({});
    await actions.replan(trip.id);
    expect(cachedRoute((await plans.byId(trip.id))!)!.legs.single.mode, 'TRAIN');
  });
}
