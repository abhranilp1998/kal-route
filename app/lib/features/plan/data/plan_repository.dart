import 'package:drift/drift.dart';

import '../../../core/db/app_database.dart';
import '../../../core/geo/coordinates.dart';
import '../../places/data/place.dart';
import 'trip.dart';
import 'trip_planner.dart' show cachedRoute;

class PlanRepository {
  PlanRepository(this._db);
  final AppDatabase _db;

  static Trip _toDomain(TripRow r) => Trip(
    id: r.id,
    date: r.date,
    fromPlaceId: r.fromPlaceId,
    toPlaceId: r.toPlaceId,
    viaPlaceId: r.viaPlaceId,
    breakMinutes: r.breakMinutes,
    arriveBy: r.arriveBy,
    status: r.status,
    leaveAt: r.leaveAt,
    bufferMinutes: r.bufferMinutes,
    cachedRouteJson: r.routeJson,
    routeFetchedAt: r.routeFetchedAt,
    routeSource: r.routeSource,
  );

  TripsCompanion _toCompanion(Trip t) => TripsCompanion(
    id: t.id == 0 ? const Value.absent() : Value(t.id),
    date: Value(DateTime(t.date.year, t.date.month, t.date.day)),
    fromPlaceId: Value(t.fromPlaceId),
    toPlaceId: Value(t.toPlaceId),
    viaPlaceId: Value(t.viaPlaceId),
    breakMinutes: Value(t.breakMinutes),
    arriveBy: Value(t.arriveBy),
    status: Value(t.status),
    leaveAt: Value(t.leaveAt),
    bufferMinutes: Value(t.bufferMinutes),
    routeJson: Value(t.cachedRouteJson),
    routeFetchedAt: Value(t.routeFetchedAt),
    routeSource: Value(t.routeSource),
  );

  SimpleSelectStatement<$TripsTable, TripRow> _onDay(DateTime day) {
    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(day.year, day.month, day.day + 1);
    // Uses trips_date_idx.
    return _db.select(_db.trips)
      ..where((t) => t.date.isBiggerOrEqualValue(start) & t.date.isSmallerThanValue(end))
      ..orderBy([(t) => OrderingTerm.asc(t.arriveBy)]);
  }

  Future<List<Trip>> all() async => (await _db.select(_db.trips).get()).map(_toDomain).toList();
  Future<List<Trip>> tripsOn(DateTime day) async => (await _onDay(day).get()).map(_toDomain).toList();
  Stream<List<Trip>> watchTripsOn(DateTime day) => _onDay(day).watch().map((rows) => rows.map(_toDomain).toList());
  Stream<List<Trip>> watchAll() => _db.select(_db.trips).watch().map((r) => r.map(_toDomain).toList());

  Future<Trip?> byId(int id) async {
    final row = await (_db.select(_db.trips)..where((t) => t.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toDomain(row);
  }

  Stream<Trip?> watchById(int id) => (_db.select(
    _db.trips,
  )..where((t) => t.id.equals(id))).watchSingleOrNull().map((r) => r == null ? null : _toDomain(r));

  Future<Trip> save(Trip t) async {
    if (!t.validBreak) throw ArgumentError('Choose a distinct stop and a break of 5 to 120 minutes.');
    if (t.viaPlaceId != null && t.cachedRouteJson != null && cachedRoute(t) == null) {
      throw ArgumentError('Refresh the route for this stop and break before saving.');
    }
    if (t.id == 0) {
      t.id = await _db.into(_db.trips).insert(_toCompanion(t));
      return t;
    }
    final count = await (_db.update(_db.trips)..where((row) => row.id.equals(t.id))).write(_toCompanion(t));
    if (count == 0) throw StateError('This trip has been deleted.');
    return t;
  }

  /// Check every requested pin before planning and before publishing results.
  static bool matchesPins(Trip t, {required Place from, required Place to, Place? via}) {
    if (!t.validBreak || t.fromPlaceId != from.id || t.toPlaceId != to.id || t.viaPlaceId != via?.id) return false;
    final pins = [from, ?via, to];
    return pins.every((p) => p.id > 0 && validCoordinates(p.lat, p.lng)) &&
        pins.map((p) => p.id).toSet().length == pins.length &&
        pins.map((p) => (p.lat, p.lng)).toSet().length == pins.length;
  }

  /// Publish a route only if the original trip, cache and all pins still
  /// match. The checks and write are one SQL statement, so a background
  /// response can't undo a deletion or replace a newer refresh from the UI.
  Future<bool> saveRefresh(
    Trip t, {
    required Place from,
    required Place to,
    Place? via,
    required DateTime? previousFetch,
    required String? previousRoute,
    bool markNotified = false,
  }) async {
    if (!matchesPins(t, from: from, to: to, via: via)) return false;
    if (t.status == TripStatus.done || t.status == TripStatus.skipped) return false;
    final route = cachedRoute(t);
    if (route == null || (via != null && route.legs.firstWhere((l) => l.isBreak).from != via.name)) return false;

    Expression<bool> unchanged(Place place) => existsQuery(
      _db.select(_db.places)..where(
        (p) =>
            p.id.equals(place.id) &
            p.lat.equals(place.lat) &
            p.lng.equals(place.lng) &
            (place.id == t.viaPlaceId ? p.name.equals(place.name) : const Constant(true)),
      ),
    );
    final update = _db.update(_db.trips)
      ..where(
        (row) =>
            row.id.equals(t.id) &
            row.fromPlaceId.equals(t.fromPlaceId) &
            row.toPlaceId.equals(t.toPlaceId) &
            row.viaPlaceId.equalsNullable(t.viaPlaceId) &
            row.breakMinutes.equals(t.breakMinutes) &
            row.date.equals(t.date) &
            row.arriveBy.equals(t.arriveBy) &
            row.status.equalsValue(t.status) &
            row.routeFetchedAt.equalsNullable(previousFetch) &
            row.routeJson.equalsNullable(previousRoute) &
            unchanged(from) &
            (via == null ? const Constant(true) : unchanged(via)) &
            unchanged(to),
      );
    final count = await update.write(
      TripsCompanion(
        status: markNotified ? const Value(TripStatus.notified) : const Value.absent(),
        leaveAt: Value(t.leaveAt),
        bufferMinutes: Value(t.bufferMinutes),
        routeJson: Value(t.cachedRouteJson),
        routeFetchedAt: Value(t.routeFetchedAt),
        routeSource: Value(t.routeSource),
      ),
    );
    return count == 1;
  }

  Future<void> delete(int id) => (_db.delete(_db.trips)..where((t) => t.id.equals(id))).go();
}
