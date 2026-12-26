import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/places/data/place_repository.dart';
import 'package:commute_planner/features/plan/data/plan_repository.dart';
import 'package:commute_planner/features/plan/data/trip.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late PlaceRepository places;
  late PlanRepository plans;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    places = PlaceRepository(db);
    plans = PlanRepository(db);
  });
  tearDown(() => db.close());

  test('invalid place coordinates are refused before insertion or update', () async {
    final p = Place(name: 'Station', lat: 22.56, lng: 88.4);
    await expectLater(places.save(p.copyWith(lat: double.nan)), throwsArgumentError);
    await expectLater(places.save(p.copyWith(lng: double.infinity)), throwsArgumentError);
    final saved = await places.save(p);
    await expectLater(places.save(saved.copyWith(lat: -91)), throwsArgumentError);
    await expectLater(places.save(saved.copyWith(lng: 181)), throwsArgumentError);
    expect((await places.all()).single.lat, 22.56);
  });

  test('saving a stale edit cannot recreate a deleted place', () async {
    final p = await places.save(Place(name: 'Home', lat: 22.5, lng: 88.3));
    await places.delete(p.id);
    await expectLater(places.save(p.copyWith(name: 'Other')), throwsStateError);
    expect(await places.all(), isEmpty);
  });

  test(
    'moving a pin clears both incoming and outgoing active routes, preserving unrelated and completed trips',
    () async {
      final a = await places.save(Place(name: 'Station', lat: 22.56, lng: 88.4));
      final b = await places.save(Place(name: 'Home', lat: 22.5, lng: 88.3));
      final c = await places.save(Place(name: 'Office', lat: 22.58, lng: 88.41));
      final day = DateTime(2027, 2, 1);
      Future<Trip> trip(Place from, Place to, TripStatus status) => plans.save(
        Trip(
          date: day,
          fromPlaceId: from.id,
          toPlaceId: to.id,
          status: status,
          arriveBy: day.add(const Duration(hours: 10)),
          leaveAt: day.add(const Duration(hours: 9)),
          bufferMinutes: 5,
          routeFetchedAt: day,
          cachedRouteJson: '{"old":true}',
          routeSource: 'google',
        ),
      );
      final outgoing = await trip(a, b, TripStatus.planned);
      final incoming = await trip(c, a, TripStatus.notified);
      final unrelated = await trip(b, c, TripStatus.notified);
      final done = await trip(b, a, TripStatus.done);
      final skipped = await trip(a, b, TripStatus.skipped);

      final renamed = await places.save(a.copyWith(name: 'Station road', address: 'Gate 4'));
      expect((await plans.all()).every((t) => t.cachedRouteJson != null), isTrue);

      await places.save(renamed.copyWith(lng: 88.42));
      for (final t in [incoming, outgoing]) {
        final saved = (await plans.byId(t.id))!;
        expect(saved.arriveBy, t.arriveBy);
        expect(saved.status, TripStatus.planned);
        expect(saved.leaveAt, isNull);
        expect(saved.bufferMinutes, 0);
        expect(saved.routeSource, isNull);
        expect(saved.routeFetchedAt, isNull);
        expect(saved.cachedRouteJson, isNull);
      }
      for (final t in [unrelated, done, skipped]) {
        final saved = (await plans.byId(t.id))!;
        expect(saved.status, t.status);
        expect(saved.cachedRouteJson, t.cachedRouteJson);
      }
    },
  );
}
