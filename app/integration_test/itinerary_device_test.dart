// Exercise native networking, routing and SQLite independently of the map and
// permission prompts. No GPS, live provider checks, background jobs or rider data.
import 'dart:convert';

import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/api/loko_client.dart';
import 'package:commute_planner/core/api/train_report.dart';
import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/places/data/place_repository.dart';
import 'package:commute_planner/features/plan/data/plan_repository.dart';
import 'package:commute_planner/features/plan/data/trip.dart';
import 'package:commute_planner/features/plan/data/trip_planner.dart';
import 'package:commute_planner/features/route/data/live_route.dart';
import 'package:commute_planner/features/route/data/local_rail.dart';
import 'package:commute_planner/features/settings/data/prefs.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gtfs_realtime_bindings/gtfs_realtime_bindings.dart' as rt;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:intl/intl.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final client = GtfsClient(realtimeUrl: '');
  testWidgets('network timetable → Kolkata journeys → native database → retrieve', (_) async {
    final feed = await client.schedule();
    final stations = await RailStations.load();
    expect(feed.version, stations.version);
    debugPrint('Downloaded timetable ${feed.version}');
    final db = AppDatabase(AppDatabase.openConnection(name: 'it_routes_${DateTime.now().millisecondsSinceEpoch}'));
    addTearDown(db.close);
    final places = PlaceRepository(db);
    final plans = PlanRepository(db);
    final pins = <String, Place>{};
    Future<Place> pin(String id) async {
      final s = feed.stops.singleWhere((s) => s.id == id);
      return pins[id] ??= await places.save(Place(name: s.name, lat: s.lat, lng: s.lng));
    }

    final day = tomorrowDate();
    for (final (a, b, c) in [
      ('bus_alipore_zoo', 'rail_sealdah', 'rail_dum_dum'),
      ('rail_sealdah', 'rail_dum_dum', 'rail_barrackpore'),
      ('rail_howrah', null, 'rail_bandel'),
      ('rail_sealdah', null, 'rail_baruipur'),
    ]) {
      final from = await pin(a), via = b == null ? null : await pin(b), to = await pin(c);
      final trip = Trip(
        date: day,
        fromPlaceId: from.id,
        viaPlaceId: via?.id,
        breakMinutes: via == null ? 0 : 15,
        toPlaceId: to.id,
        arriveBy: atTime(day, 10, 0),
      );
      final route = await planTrip(trip, from: from, via: via, to: to, client: client, prefs: Prefs());
      expect(route, isNotNull, reason: '$a → $c');
      expect(route!.arriveAt.isAfter(trip.arriveBy), isFalse);
      expect(route.legs.where((l) => l.isBreak), hasLength(via == null ? 0 : 1));
      final trains = route.legs.where((l) => l.mode == 'TRAIN');
      expect(trains, isNotEmpty);
      for (final leg in trains) {
        expect(stations.resolve(feed, route.feedVersion, leg).number, trainNumber(leg));
      }
      if (a.startsWith('bus_')) {
        final buses = route.legs.where((l) => l.mode == 'BUS');
        expect(buses, isNotEmpty);
        expect(buses.every((l) => l.ride?.estimated == true), isTrue);
      }
      await plans.save(trip);
      final saved = (await plans.tripsOn(day)).singleWhere((t) => t.fromPlaceId == from.id && t.toPlaceId == to.id);
      expect(cachedRoute(saved)?.toJson(), route.toJson());
      debugPrint(
        '${from.name} → ${to.name} · ${fmtTime(saved.leaveAt!)}–${fmtTime(route.arriveAt)} · '
        '${route.legs.map((leg) => trainNumber(leg) ?? leg.line ?? leg.mode).join(" → ")}',
      );
    }
  });

  testWidgets('Howrah → duplicate station listings, date boundary and conflicting platforms (synthetic)', (_) async {
    final feed = await client.schedule();
    final stations = await RailStations.load();
    final day = railDay(DateTime.now());
    final trip = feed.trips.singleWhere((t) => t.id == 'rail_37291');
    final run = LocalRun(feed, trip, day, 0);
    final query = stations.resolve(feed, feed.version, run.leg(0, trip.stops.length - 1));
    expect(query.board, 'HWH');
    expect(query.terminus, 'BDC');
    expect(railDate(railClock(query.arriveAt)), isNot(railDate(day)));
    final now = query.departAt.subtract(const Duration(minutes: 5));
    final date = DateFormat('d MMM yyyy', 'en_US');
    Map<String, dynamic> row(String platform, DateTime origin) => {
      'number': query.number,
      'from_code': 'HWH',
      'to_code': 'BDC',
      'from_stop': {'stn_code': 'HWH'},
      'live_data': {
        'startDate': date.format(origin),
        'scheduled_departure': query.departAt.toIso8601String(),
        'cancelled': false,
        'diverted': false,
        'arrived': false,
        'departed': false,
        'last_update_isodate': now.toIso8601String(),
        'platform': platform,
      },
    };
    final rows = [row('3', day.add(const Duration(days: 1))), row('5', day), row('5', day)];
    final loko = LokoClient(
      clock: () => now,
      httpClient: MockClient((req) async {
        expect(jsonDecode(req.body), {'station': 'HWH', 'hrs': 3});
        return http.Response(
          jsonEncode({
            'station': {'code': 'HWH'},
            'trains': rows,
          }),
          200,
        );
      }),
    );
    addTearDown(loko.close);
    final result = await loko.checkStation(query);
    expect(result.platform, '5');
    expect(result.expectedDeparture, isNull);
    expect(
      result.conflictsWith(
        TrainReport(state: TrainState.notStarted, observedAt: now, fetchedAt: now, boardPlatform: '6'),
        now,
      ),
      isTrue,
    );
    rows.add(row('4', day));
    await expectLater(loko.checkStation(query), throwsA(BoardMismatch.duplicate));
  });

  testWidgets('Kolkata bus 230 → synthetic binary position, stale report and wrong variant', (_) async {
    final feed = await client.schedule();
    final from = feed.stops.singleWhere((s) => s.id == 'bus_alipore_zoo');
    final to = feed.stops.singleWhere((s) => s.id == 'bus_sealdah_station');
    const ist = Duration(hours: 5, minutes: 30);
    final day = tomorrowDate(DateTime.now().toUtc().add(ist));
    final routes = await client.transitRoutes(
      fromLat: from.lat,
      fromLng: from.lng,
      toLat: to.lat,
      toLng: to.lng,
      arriveBy: DateTime.utc(day.year, day.month, day.day, 10).subtract(ist),
    );
    final route = routes.firstWhere((r) => r.legs.any((l) => l.ride?.tripId == 'bus_230_d0'));
    final leg = route.legs.firstWhere((l) => l.ride?.tripId == 'bus_230_d0');
    final ride = leg.ride!;
    expect(ride.estimated, isTrue);
    final trip = feed.trips.singleWhere((t) => t.id == ride.tripId);
    // Alipore Zoo → Kamarhati and Alipore Zoo → Agarpara both show "230".
    final other = feed.trips.singleWhere((t) => t.id == 'bus_230_2_d0');
    expect(other.line, trip.line);
    expect(other.routeId, isNot(trip.routeId));
    final date = ride.serviceDate;
    final midnight = DateTime.utc(date ~/ 10000, date ~/ 100 % 100, date % 100).subtract(ist);
    final start = ride.startTime;
    final now = midnight.add(Duration(seconds: start));
    final seconds = now.millisecondsSinceEpoch ~/ 1000;
    final startTime = [start ~/ 3600, start ~/ 60 % 60, start % 60].map((v) => v.toString().padLeft(2, '0')).join(':');

    GtfsRealtime position(String routeId, {int age = 0}) {
      final message = rt.FeedMessage()
        ..mergeFromProto3Json({
          'header': {'gtfsRealtimeVersion': '2.0', 'timestamp': seconds.toString()},
          'entity': [
            {
              'id': 'synthetic-230',
              'vehicle': {
                'trip': {
                  'tripId': ride.tripId,
                  'routeId': routeId,
                  'startDate': date.toString(),
                  'startTime': startTime,
                  'scheduleRelationship': 'UNSCHEDULED',
                },
                'timestamp': (seconds - age).toString(),
                'position': {'latitude': from.lat, 'longitude': from.lng},
                'stopId': from.id,
              },
            },
          ],
        });
      return parseGtfsRealtime(message.writeToBuffer(), feed, now: now);
    }

    final fresh = position(trip.routeId!);
    expect(fresh.format, 'Protobuf');
    expect(fresh.busObservations, 1);
    final run = fresh.nearbyRuns(tripId: ride.tripId, serviceDate: date, stopIndex: ride.board, now: now).single;
    expect(run.startTime, start);
    expect(run.status.lat, closeTo(from.lat, 0.00001));
    expect(run.status.lng, closeTo(from.lng, 0.00001));
    expect(run.status.delaySeconds, isNull);
    expect(run.status.predictedTime, isNull);
    // Even an identical time cannot turn a headway estimate into an exact run.
    expect(observedStop(route, leg, fresh, now), isNull);
    expect(fresh.hasFreshData(now.add(const Duration(seconds: 91))), isFalse);
    expect(position(trip.routeId!, age: 91).vehicleCount, 0);
    expect(position(other.routeId!).vehicleCount, 0);
  });
}
