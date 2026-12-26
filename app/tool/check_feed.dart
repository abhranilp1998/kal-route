import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/db/seed.dart';
import 'package:commute_planner/core/geo/geocoding_service.dart';
import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/plan/data/trip_planner.dart';
import 'package:commute_planner/features/route/data/route_service.dart';
import 'package:commute_planner/features/route/data/local_rail.dart';
import 'package:commute_planner/features/settings/data/prefs.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dart:io';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Opt-in integration check using the production providers and public landmarks.
  HttpOverrides.global = null;
  test('public Kolkata feed, live address lookup and routing', () async {
    final client = directionsFromEnv();
    expect(client, isA<GtfsClient>());
    final geocoder = geocoderFromEnv();
    final office = (await geocoder.search('Park Street, Kolkata')).first;
    expect(office.lat, closeTo(22.55, 0.05));
    final places = examplePlaces();
    final day = tomorrowDate(DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)));
    final feed = await (client as GtfsClient).schedule();
    final mapping = await RailStations.load();
    expect(mapping.version, feed.version, reason: 'Review the Kolkata rail mapping before enabling checks.');
    final rail = feed.trips.where((t) => t.mode == 'TRAIN');
    final ids = {
      for (final t in rail)
        for (final stop in t.stops) feed.stops[stop].id,
    };
    expect(ids, isNotEmpty);
    expect(mapping.codes.keys.toSet(), ids);
    expect(mapping.codes.values.toSet().length, ids.length);
    var matched = 0;
    for (final trip in rail) {
      final date = DateTime.utc(day.year, day.month, day.day);
      if (!trip.calendar.runsOn(date)) continue;
      final run = LocalRun(feed, trip, date, 0);
      final segment = run.leg(0, trip.stops.length - 1);
      final query = mapping.resolve(feed, feed.version, segment);
      expect('rail_${query.number}', trip.id);
      expect(query.origin, isNot(query.terminus));
      matched++;
    }
    expect(matched, greaterThan(0));
    stdout.writeln(
      'Rail identity check · ${ids.length} stations · $matched active timetable runs · no live API requests',
    );
    for (final (from, to, hour) in [
      (places[0], places[1], 10),
      (places[1], places[2], 17),
      (places[0], places[2].copyWith(name: 'Office', lat: office.lat, lng: office.lng), 10),
    ]) {
      final by = DateTime.utc(day.year, day.month, day.day, hour).subtract(const Duration(hours: 5, minutes: 30));
      final options = await client.transitRoutes(
        fromLat: from.lat,
        fromLng: from.lng,
        toLat: to.lat,
        toLng: to.lng,
        arriveBy: by,
      );
      expect(options, isNotEmpty, reason: '${from.name} to ${to.name}');
      if (from == places[0]) expect(options.any((r) => r.transitLegs > 0), isTrue);
      for (final r in options) {
        expect(r.arriveAt.isAfter(by), isFalse);
        expect(r.leaveAt.isBefore(r.arriveAt), isTrue);
        expect(r.feedVersion, isNotEmpty);
      }
      final best = pickBest(options, Prefs());
      printOnFailure(best.toJson());
      stdout.writeln(
        '${best.feedVersion} · ${from.name} → ${to.name} · ${best.totalMinutes} min · ${best.legs.map((l) => l.line ?? l.mode).join(" → ")}',
      );
    }
  });
}
