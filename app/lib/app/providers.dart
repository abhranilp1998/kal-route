import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api/directions_client.dart';
import '../core/api/directions_source.dart';
import '../core/api/gtfs_client.dart';
import '../core/db/app_database.dart';
import '../core/geo/geocoding_service.dart';
import '../core/geo/location_service.dart';
import '../core/utils/time_utils.dart';
import '../features/places/data/place.dart';
import '../features/places/data/place_repository.dart';
import '../features/plan/data/plan_repository.dart';
import '../features/plan/data/trip.dart';
import '../features/plan/data/trip_planner.dart';
import '../features/route/data/route_result.dart';
import '../features/route/data/train_checks.dart';
import '../features/settings/data/prefs.dart';

/// Overridden in bootstrap() with the opened database.
final databaseProvider = Provider<AppDatabase>((ref) => throw UnimplementedError('override databaseProvider'));
final initialPrefsProvider = Provider<Prefs>((ref) => Prefs());
final directionsProvider = Provider<DirectionsSource>((ref) => directionsFromEnv());
final geocoderProvider = Provider<Geocoder>((ref) => geocoderFromEnv());
final locationServiceProvider = Provider<LocationService>((ref) => const LocationService());

final placeRepoProvider = Provider((ref) => PlaceRepository(ref.watch(databaseProvider)));
final planRepoProvider = Provider((ref) => PlanRepository(ref.watch(databaseProvider)));

class PrefsNotifier extends Notifier<Prefs> {
  @override
  Prefs build() => ref.watch(initialPrefsProvider);

  Future<void> update(Prefs p) async {
    state = p;
    await PrefsStore.save(p);
  }
}

final prefsProvider = NotifierProvider<PrefsNotifier, Prefs>(PrefsNotifier.new);

/// Live list of saved places (drift watch query).
final placesStreamProvider = StreamProvider<List<Place>>((ref) => ref.watch(placeRepoProvider).watchAll());
final placesProvider = Provider<List<Place>>((ref) => ref.watch(placesStreamProvider).value ?? const []);

final tomorrowProvider = Provider<DateTime>((ref) {
  final now = DateTime.now();
  final next = tomorrowDate(now);
  final timer = Timer(next.difference(now), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return next;
});

final todayTripsProvider = StreamProvider<List<Trip>>((ref) {
  final next = ref.watch(tomorrowProvider);
  final day = DateTime(next.year, next.month, next.day - 1);
  return ref.watch(planRepoProvider).watchTripsOn(day).map(_byDeparture);
});

List<Trip> _byDeparture(List<Trip> trips) =>
    trips..sort((a, b) => (a.leaveAt ?? a.arriveBy).compareTo(b.leaveAt ?? b.arriveBy));

/// Live list of tomorrow's trips, ordered by leave time.
final tomorrowTripsStreamProvider = StreamProvider<List<Trip>>(
  (ref) => ref.watch(planRepoProvider).watchTripsOn(ref.watch(tomorrowProvider)).map(_byDeparture),
);
final tomorrowTripsProvider = Provider<List<Trip>>((ref) => ref.watch(tomorrowTripsStreamProvider).value ?? const []);

final tripProvider = StreamProvider.family<Trip?, int>((ref, id) => ref.watch(planRepoProvider).watchById(id));

/// Write-side actions. Reads go through the stream providers above, which
/// update automatically when the database changes.
class PlanActions {
  PlanActions(this.ref);
  final Ref ref;

  Future<void> savePlace(Place p) => ref.read(placeRepoProvider).save(p);
  Future<void> deletePlace(int id) => ref.read(placeRepoProvider).delete(id);

  /// Commit exactly the preview the user accepted, without a second request.
  Future<Trip> addTrip(Trip trip, {required Place from, required Place to, Place? via}) {
    final places = ref.read(placeRepoProvider);
    final plans = ref.read(planRepoProvider);
    return ref.read(databaseProvider).transaction(() async {
      Future<bool> unchanged(Place old) async {
        final p = await places.byId(old.id);
        // The stop's label is embedded in the cached break and timeline.
        return p != null && p.lat == old.lat && p.lng == old.lng && (old.id != trip.viaPlaceId || p.name == old.name);
      }

      final now = DateTime.now();
      if (trip.id != 0 ||
          (trip.date != tomorrowDate(now) && trip.date != todayDate(now)) ||
          todayDate(trip.arriveBy) != trip.date ||
          !trip.arriveBy.isAfter(now) ||
          (trip.leaveAt != null && !trip.leaveAt!.isAfter(now)) ||
          !PlanRepository.matchesPins(trip, from: from, to: to, via: via) ||
          !await unchanged(from) ||
          (via != null && !await unchanged(via)) ||
          !await unchanged(to)) {
        throw const DirectionsException('CHANGED');
      }
      _checkTrain(trip, cachedRoute(trip));
      return plans.save(trip);
    });
  }

  // A timetable refresh cannot override a rider's current train alert or
  // commit while their check of that train is still pending.
  void _checkTrain(Trip trip, RouteResult? route) {
    if (route == null || !route.legs.any((leg) => leg.mode == 'TRAIN')) return;
    final checks = ref.read(trainChecksProvider);
    if (awaitingTrain(route, checks) || trainRisk(route, trip.arriveBy, checks, DateTime.now())) {
      throw const DirectionsException('TRAIN_RISK');
    }
  }

  Future<void> replan(int id) async {
    final repo = ref.read(planRepoProvider);
    final places = ref.read(placeRepoProvider);
    final client = ref.read(directionsProvider);
    final prefs = ref.read(prefsProvider);
    final t = await repo.byId(id);
    if (t == null) throw const DirectionsException('CHANGED');
    final from = await places.byId(t.fromPlaceId), to = await places.byId(t.toPlaceId);
    final via = t.viaPlaceId == null ? null : await places.byId(t.viaPlaceId!);
    if (from == null || to == null || !PlanRepository.matchesPins(t, from: from, to: to, via: via)) {
      throw const DirectionsException('CHANGED');
    }
    final previousFetch = t.routeFetchedAt, previousRoute = t.cachedRouteJson;
    if (client is GtfsClient) await client.refresh();
    final result = await planTrip(t, from: from, to: to, via: via, client: client, prefs: prefs);
    if (result == null) throw const DirectionsException('ZERO_RESULTS');
    _checkTrain(t, result);
    final saved = await repo.saveRefresh(
      t,
      from: from,
      to: to,
      via: via,
      previousFetch: previousFetch,
      previousRoute: previousRoute,
    );
    if (!saved) throw const DirectionsException('CHANGED');
  }

  Future<void> deleteTrip(int id) => ref.read(planRepoProvider).delete(id);
}

final planActionsProvider = Provider((ref) => PlanActions(ref));
