import 'dart:convert';

import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/core/api/gtfs_client.dart';
import 'package:commute_planner/core/api/gtfs_router.dart';
import 'package:commute_planner/core/geo/walk_links.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/plan/data/trip.dart';
import 'package:commute_planner/features/plan/data/trip_planner.dart';
import 'package:commute_planner/features/route/data/live_route.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/settings/data/prefs.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/gtfs_sample.dart';

// Synthetic ferry starts at 23:55 IST on Monday Dec 28. Board at its second
// stop at 23:59, pass Mid at 00:06, alight at 00:12:20 the next calendar day.
final _end = DateTime.utc(2026, 12, 28, 18, 42, 20).toLocal();
final _now = _end.subtract(const Duration(minutes: 45));
final _from = Place(id: 1, name: 'A', lat: 22.50, lng: 88.30);
final _to = Place(id: 2, name: 'B', lat: 22.52, lng: 88.31);
typedef _Json = Map<String, Object?>;

GtfsFeed _schedule({bool? exact}) => parseGtfs(
  gtfsSample(
    overrides: {
      'stops': '${gtfsTables["stops"]}start,22.47,88.29,First\r\nmid,22.51,88.305,Mid\r\n',
      'stop_times': '${gtfsTables["stop_times"]}01,start,23:55:00,23:55:00,5\n01,mid,24:06:00,24:07:00,15\n',
      'frequencies': exact == null
          ? null
          : 'trip_id,start_time,end_time,headway_secs,exact_times\n'
                '01,23:45:00,24:15:00,600,${exact ? 1 : 0}\n',
    },
  ),
);

RouteResult _route(GtfsFeed feed) => GtfsRouter(
  feed,
  WalkLinks(),
).plan(origin: (lat: _from.lat, lng: _from.lng), destination: (lat: _to.lat, lng: _to.lng), arriveBy: _end).single;

final _fixed = _schedule();
final _ferry = _route(_fixed);
int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

GtfsRealtime _live({
  GtfsFeed? schedule,
  String? relationship,
  String start = '23:55:00',
  List<_Json>? calls,
  int delay = 0,
}) => parseGtfsRealtime(
  utf8.encode(
    jsonEncode({
      'header': {'gtfsRealtimeVersion': '2.0', 'timestamp': _seconds(_now), 'feedVersion': '001'},
      'entity': [
        {
          'id': 'observation',
          'tripUpdate': {
            'trip': {
              'tripId': '01',
              'startDate': '20261228',
              'startTime': start,
              'scheduleRelationship': ?relationship,
            },
            'timestamp': _seconds(_now),
            'stopTimeUpdate':
                calls ??
                [
                  {
                    'stopSequence': 10,
                    'departure': {'delay': delay},
                  },
                ],
          },
        },
      ],
    }),
  ),
  schedule ?? _fixed,
  now: _now,
);

class _Feed extends GtfsClient {
  _Feed(this.routes, this.snapshot);
  final List<RouteResult> routes;
  final GtfsRealtime? snapshot;

  @override
  Future<GtfsRealtime?> updates({bool force = false}) async => snapshot;

  @override
  Future<List<RouteResult>> transitRoutes({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    required DateTime arriveBy,
    String? fromName,
    String? toName,
  }) async => routes;
}

Trip _trip() => Trip(date: DateTime(_end.year, _end.month, _end.day), fromPlaceId: 1, toPlaceId: 2, arriveBy: _end);

RouteResult _bus(String line, int minutes, {int? fare}) => RouteResult(
  [RouteLeg('BUS', line, 'A', 'B', minutes, fare)],
  _end.subtract(Duration(minutes: minutes)),
  _end,
  feedVersion: '001',
);

Future<RouteResult?> _plan(
  Trip trip,
  List<RouteResult> routes, {
  GtfsRealtime? live,
  Prefs? prefs,
  void Function(List<RouteResult>)? options,
}) => planTrip(
  trip,
  from: _from,
  to: _to,
  client: _Feed(routes, live),
  prefs: prefs ?? Prefs(),
  now: _now,
  onOptions: options,
);

void main() {
  group('scheduled and observed stops', () {
    test('router identity, intermediate times and explicit choice survive cache round-trip', () {
      final route = RouteResult.fromJson(_ferry.asChosen().toJson());
      expect(route.chosen, isTrue);
      expect(_ferry.chosen, isFalse);
      expect(route.variant, _ferry.variant);
      expect(route.knownFare, 6);
      final leg = route.legs.single;
      final ride = leg.ride!;
      expect((ride.tripId, ride.serviceDate, ride.startTime, ride.board, ride.alight), ('01', 20261228, 86100, 1, 3));
      expect(ride.calls.single.name, 'Mid');
      expect(ride.calls.single.at.toUtc(), DateTime.utc(2026, 12, 28, 18, 36));
      final live = _live(delay: 90);
      expect(observedStop(route, leg, live, _now)!.predictedTime!.toUtc(), DateTime.utc(2026, 12, 28, 18, 30, 30));
      expect(observedStop(route, leg, live, _now, arrival: true, index: 2)!.delaySeconds, 90);
      expect(observedStop(route, leg, live, _now, arrival: true)!.predictedTime, _end.add(const Duration(seconds: 90)));
      expect(route.toJson(), _ferry.asChosen().toJson());
    });

    test('missing, stale or incompatible observations cannot alter the schedule', () {
      final leg = _ferry.legs.single;
      final canceled = _live(relationship: 'CANCELED');
      final old = RouteResult([leg], _ferry.leaveAt, _end, feedVersion: 'older');
      final untracked = _bus('Untracked', 10);
      expect(observedStop(_ferry, leg, null, _now), isNull);
      expect(observedStop(_ferry, leg, canceled, _now, index: 4), isNull);
      expect(observedStop(old, leg, canceled, _now), isNull);
      expect(observedStop(untracked, untracked.legs.single, canceled, _now), isNull);
      expect(disruption(old, canceled, _end, _now), isNull);
      expect(disruption(_ferry, canceled, _end, _now.add(const Duration(seconds: 91))), isNull);
      for (final changes in [
        {'tripId': 'different'},
        {'serviceDate': 20261229},
        {'startTime': 86101},
      ]) {
        final copy = jsonDecode(_ferry.toJson());
        copy['legs'][0]['ride'].addAll(changes);
        final other = RouteResult.fromJson(jsonEncode(copy));
        expect(observedStop(other, other.legs.single, canceled, _now), isNull);
        expect(disruption(other, canceled, _end, _now), isNull);
      }
    });

    test('only the matching run of an exact frequency timetable can be canceled', () {
      final grid = _schedule(exact: true);
      final route = _route(grid);
      expect(route.legs.single.ride!.estimated, isFalse);
      final other = _live(schedule: grid, relationship: 'CANCELED', start: '23:45:00');
      expect(other.matchedTrips, 1);
      expect(disruption(route, other, _end, _now), isNull);
      final same = _live(schedule: grid, relationship: 'CANCELED');
      expect(disruption(route, same, _end, _now), contains('canceled'));
    });

    test('an actual frequency-based vehicle with the same start time remains contextual', () {
      final feed = _schedule(exact: false);
      final route = _route(feed);
      final leg = route.legs.single;
      final ride = leg.ride!;
      expect(ride.estimated, isTrue);
      final live = _live(
        schedule: feed,
        relationship: 'UNSCHEDULED',
        calls: [
          {
            'stopSequence': 10,
            'scheduleRelationship': 'UNSCHEDULED',
            'departure': {'time': _seconds(leg.departAt!)},
          },
        ],
      );
      final nearby = live.nearbyRuns(
        tripId: ride.tripId,
        serviceDate: ride.serviceDate,
        stopIndex: ride.board,
        now: _now,
      );
      expect(nearby.single.startTime, ride.startTime);
      expect(observedStop(route, leg, live, _now), isNull);
      expect(disruption(route, live, _end, _now), isNull);
    });

    test('skipping a required stop invalidates the trip, skipping an intermediate stop does not', () {
      GtfsRealtime skip(int sequence) => _live(
        calls: [
          {'stopSequence': sequence, 'scheduleRelationship': 'SKIPPED'},
        ],
      );
      final leg = _ferry.legs.single;
      expect(disruption(_ferry, skip(10), _end, _now), contains(leg.from));
      expect(disruption(_ferry, skip(20), _end, _now), contains(leg.to));
      expect(disruption(_ferry, skip(15), _end, _now), isNull);
      expect(observedStop(_ferry, leg, skip(15), _now, index: 2)!.skipped, isTrue);
    });
  });

  group('disruptions', () {
    test('departure can move up only as far as the ready time', () {
      expect(disruption(_ferry, _live(delay: -120), _end, _now), isNull);
      expect(disruption(_ferry, _live(delay: -121), _end, _now), contains('miss'));
    });

    test('arrival deadline includes egress walking and permits equality', () {
      final end = _end.add(const Duration(minutes: 5));
      final route = RouteResult(
        [..._ferry.legs, const RouteLeg('WALK', null, 'B', 'Home', 5, 0)],
        _ferry.leaveAt,
        end,
        feedVersion: _ferry.feedVersion,
      );
      expect(disruption(route, _live(), end, _now), isNull);
      expect(disruption(route, _live(delay: 1), end, _now), contains('arrival'));
      expect(disruption(route, _live(delay: 60), end.add(const Duration(minutes: 1)), _now), isNull);
    });

    test('a transfer walk uses the remaining wait before flagging a missed connection', () {
      final end = _end.add(const Duration(minutes: 25));
      final route = RouteResult(
        [
          ..._ferry.legs,
          const RouteLeg('WALK', null, 'B', 'C', 3, 0),
          RouteLeg('BUS', 'Next bus', 'C', 'D', 20, 10, departAt: _end.add(const Duration(minutes: 5)), arriveAt: end),
        ],
        _ferry.leaveAt,
        end,
        feedVersion: _ferry.feedVersion,
      );
      expect(disruption(route, _live(delay: 120), end, _now), isNull);
      expect(disruption(route, _live(delay: 121), end, _now), contains('Next bus'));
    });

    test('a departure after scheduled arrival remains a risk when the exit prediction is missing', () {
      final live = _live(
        calls: [
          {
            'stopSequence': 10,
            'departure': {'delay': 900},
          },
          {'stopSequence': 15, 'scheduleRelationship': 'NO_DATA'},
        ],
      );
      expect(disruption(_ferry, live, _end, _now), contains('risk'));
    });
  });

  group('planning and selection', () {
    test(
      'filters disruptions and unusable departures before ranking, hides duplicate lines and caps choices',
      () async {
        final trip = _trip();
        final options = <RouteResult>[];
        final selected = await _plan(
          trip,
          [
            _ferry,
            _bus('Too late to leave', 40),
            _bus('A', 25),
            _bus('A', 20),
            for (var n = 1; n <= 6; n++) _bus('B$n', 20 + n),
          ],
          live: _live(delay: 1),
          options: options.addAll,
        );
        expect(options.map((r) => r.legs.single.line), ['A', 'B1', 'B2', 'B3', 'B4']);
        expect(selected, same(options.first));
        expect(selected!.totalMinutes, 20);
        expect(trip.leaveAt, _end.subtract(const Duration(minutes: 25)));
        expect(trip.routeFetchedAt, _now);
        expect(trip.routeSource, 'gtfs');
      },
    );

    test('a disrupted explicit choice is replaced by the best safe route', () async {
      final trip = _trip();
      applyRoute(trip, _ferry.asChosen(), Prefs(), 'gtfs', _now);
      final backup = _bus('Backup', 20);
      final best = await _plan(trip, [_ferry, backup], live: _live(relationship: 'CANCELED'));
      expect(best, same(backup));
      expect(cachedRoute(trip)!.chosen, isFalse);
    });

    test('a default plan follows preference changes and unknown fares are never ranked as free', () async {
      final trip = _trip();
      final options = <RouteResult>[];
      final quick = _bus('Unknown fare', 10);
      final cheap = _bus('Economy', 25, fare: 5);
      final routes = [quick, _ferry, cheap];
      expect(await _plan(trip, routes), same(quick));
      final next = await _plan(
        trip,
        routes,
        prefs: Prefs(priority: 'cheapest'),
        options: options.addAll,
      );
      expect(next, same(cheap));
      expect(options, [cheap, _ferry, quick]);
      expect(cachedRoute(trip)!.chosen, isFalse);
    });

    test('slashes in route and stop names cannot merge distinct choices', () async {
      RouteResult service(String line, String from) =>
          RouteResult([RouteLeg('BUS', line, from, 'D', 10, 5)], _end.subtract(const Duration(minutes: 10)), _end);
      final alternatives = <RouteResult>[];
      await _plan(_trip(), [service('A/B', 'C'), service('A', 'B/C')], options: alternatives.addAll);
      expect(alternatives, hasLength(2));
    });

    test('an explicit line choice survives retiming, a new preference and an updated buffer', () async {
      final trip = _trip();
      applyRoute(trip, _bus('Selected', 18).asChosen(), Prefs(), 'gtfs', _now);
      final retimed = _bus('Selected', 24);
      final chosen = await _plan(trip, [_ferry, retimed], prefs: Prefs(priority: 'cheapest', bufferMinutes: 7));
      expect(chosen!.chosen, isTrue);
      expect(chosen.variant, retimed.variant);
      expect(chosen.leaveAt, retimed.leaveAt);
      expect(trip.leaveAt, retimed.leaveAt.subtract(const Duration(minutes: 7)));
      expect(cachedRoute(trip)!.chosen, isTrue);
    });

    test('an all-disrupted result reports the cause without replacing an existing cache', () async {
      final trip = _trip();
      applyRoute(trip, _ferry.asChosen(), Prefs(), 'gtfs', _now);
      final saved = trip.cachedRouteJson;
      await expectLater(
        _plan(trip, [_ferry], live: _live(relationship: 'CANCELED')),
        throwsA(isA<DirectionsException>().having((e) => e.status, 'status', 'DISRUPTED')),
      );
      expect(trip.cachedRouteJson, saved);
      expect(await _plan(trip, []), isNull);
      expect(trip.cachedRouteJson, saved);
    });
  });
}
