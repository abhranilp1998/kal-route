import 'package:commute_planner/core/api/directions_client.dart';
import 'package:commute_planner/core/api/gtfs_feed.dart';
import 'package:commute_planner/core/api/gtfs_router.dart';
import 'package:commute_planner/core/geo/walk_links.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/route/data/route_service.dart';
import 'package:commute_planner/features/settings/data/prefs.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic stops, with the intermediate platforms X and Y over 250 m apart
// so crossing between them requires an explicit interchange.
const _a = (lat: 22.55, lng: 88.30);
const _x = (lat: 22.55, lng: 88.33);
const _b = (lat: 22.55, lng: 88.37);
const _stops = [
  GtfsStop('a', 'A', 22.55, 88.30),
  GtfsStop('x', 'X', 22.55, 88.33),
  GtfsStop('y', 'Y', 22.55, 88.336),
  GtfsStop('b', 'B', 22.55, 88.37),
];
const _daily = GtfsCalendar(20270101, 20270131, 127);
const _sunday = GtfsCalendar(20270101, 20270131, 1 << 6);
int _s(int hour, [int minute = 0]) => hour * 3600 + minute * 60;

// 4 January 2027 is a Monday in Kolkata. Compare instants in UTC so the
// same assertions run on IST phones and CI hosts in other time zones.
DateTime _ist(int hour, int minute, {int day = 4}) =>
    DateTime.utc(2027, 1, day, hour, minute).subtract(const Duration(hours: 5, minutes: 30));

GtfsTrip _trip(
  String id,
  List<int> stops,
  List<int> times, {
  List<int>? departures,
  List<GtfsFrequency> frequencies = const [],
  GtfsCalendar calendar = _daily,
  int? fare,
}) => GtfsTrip(
  id: id,
  mode: 'TRAIN',
  line: id,
  headsign: _stops[stops.last].name,
  fare: fare,
  stops: stops,
  arrivals: times,
  departures: departures ?? times,
  frequencies: frequencies,
  calendar: calendar,
);

GtfsRouter _router(List<GtfsTrip> trips, {List<GtfsTransfer> transfers = const [], int start = 20270101}) => GtfsRouter(
  GtfsFeed(stops: _stops, trips: trips, transfers: transfers, version: 'January', startDate: start, endDate: 20270131),
  WalkLinks(),
);

void main() {
  final direct = _trip('Direct', [0, 3], [_s(9), _s(9, 20)], fare: 15);

  test('earlier departures at the same stop can be faster or cheaper', () {
    final router = _router([
      direct,
      _trip('Fast', [0, 3], [_s(8, 55), _s(9, 5)], fare: 12),
      _trip('Cheap', [0, 3], [_s(8, 50), _s(9, 3)], fare: 10),
      _trip('Unknown', [0, 3], [_s(8, 57), _s(9, 11)]),
    ]);
    final routes = router.plan(origin: _a, destination: _b, arriveBy: _ist(9, 20));
    expect(pickBest(routes, Prefs()).legs.single.line, 'Fast');
    expect(pickBest(routes, Prefs(priority: 'cheapest')).legs.single.line, 'Cheap');
    expect(routes.singleWhere((r) => r.legs.first.line == 'Unknown').fareLabel, 'Fare unknown');
  });

  group('Kolkata service dates', () {
    test('an early Monday trip uses Monday service while UTC is still Sunday', () {
      final router = _router([
        _trip('Mon', [0, 3], [_s(0, 2), _s(0, 15)], calendar: const GtfsCalendar(20270101, 20270131, 1)),
      ]);
      final end = DateTime.utc(2027, 1, 3, 18, 45);
      for (final instant in [end, end.toLocal()]) {
        final route = router.plan(origin: _a, destination: _b, arriveBy: instant).single;
        expect(route.leaveAt.toUtc(), DateTime.utc(2027, 1, 3, 18, 30));
        expect(route.legs.single.departAt!.toUtc(), DateTime.utc(2027, 1, 3, 18, 32));
        expect(route.arriveAt.toUtc(), end);
      }
      expect(router.plan(origin: _a, destination: _b, arriveBy: _ist(0, 15, day: 5)), isEmpty);
    });

    test('removed and added services override weekday rules', () {
      const calendar = GtfsCalendar(20270101, 20270131, 1, exceptions: {20270104: false, 20270105: true});
      final router = _router([
        _trip('Special', [0, 3], [_s(9), _s(9, 20)], calendar: calendar),
      ]);
      expect(router.plan(origin: _a, destination: _b, arriveBy: _ist(9, 20)), isEmpty);
      expect(router.plan(origin: _a, destination: _b, arriveBy: _ist(9, 20, day: 5)), hasLength(1));
    });

    test('Sunday 24:15 is Monday 00:15, with a Sunday departure', () {
      final router = _router([
        _trip('Night', [0, 3], [_s(23, 55), _s(24, 15)], calendar: _sunday),
      ]);
      final route = router.plan(origin: _a, destination: _b, arriveBy: _ist(0, 15)).single;
      expect(route.legs.single.departAt!.toUtc(), _ist(23, 55, day: 3));
      expect(route.arriveAt.toUtc(), _ist(0, 15));
      expect(route.totalMinutes, 22);
      expect(router.plan(origin: _a, destination: _b, arriveBy: _ist(0, 14)), isEmpty);
    });

    test('late overnight arrivals still work with a 06:00 deadline', () {
      final router = _router([
        _trip('Overnight', [0, 3], [_s(29, 30), _s(29, 55)], calendar: _sunday),
      ]);
      final route = router.plan(origin: _a, destination: _b, arriveBy: _ist(6, 0)).single;
      expect(route.arriveAt.toUtc(), _ist(5, 55));
    });

    test('a frequency window can extend a daytime template into the following day', () {
      final router = _router([
        _trip(
          'Overnight',
          [0, 3],
          [_s(8), _s(8, 20)],
          calendar: _sunday,
          frequencies: [GtfsFrequency(_s(23), _s(25), 600, true)],
        ),
      ]);
      final route = router.plan(origin: _a, destination: _b, arriveBy: _ist(0, 42)).single;
      expect(route.legs.single.departAt!.toUtc(), _ist(0, 20));
      expect(route.arriveAt.toUtc(), _ist(0, 40));
    });

    test('the first feed day cannot borrow an overnight service outside the feed', () {
      final router = _router([
        _trip('Before feed', [0, 3], [_s(23, 55), _s(24, 15)], calendar: _sunday),
      ], start: 20270104);
      expect(router.plan(origin: _a, destination: _b, arriveBy: _ist(0, 15)), isEmpty);
    });

    test('accepts both inclusive feed boundaries and rejects dates outside them', () {
      final router = _router([direct]);
      for (final day in [1, 31]) {
        expect(
          router.plan(
            origin: _a,
            destination: _b,
            arriveBy: _ist(9, 20, day: day),
          ),
          hasLength(1),
        );
      }
      for (final time in [_ist(23, 59, day: 0), _ist(0, 0, day: 32)]) {
        expect(
          () => router.plan(origin: _a, destination: _b, arriveBy: time),
          throwsA(isA<DirectionsException>().having((e) => e.status, 'status', 'OUT_OF_SERVICE_DATES')),
        );
      }
    });
  });

  group('boarding and connection times', () {
    test('only takes a forward service which arrives on time and chooses the latest start', () {
      final router = _router([
        direct,
        _trip('Earlier', [0, 3], [_s(8, 45), _s(9, 10)]),
        _trip('Late', [0, 3], [_s(9, 10), _s(9, 20) + 1]),
      ]);
      final end = _ist(9, 20);
      final routes = router.plan(origin: _a, destination: _b, arriveBy: end);
      expect(routes.every((r) => !r.arriveAt.isAfter(end)), isTrue);
      final route = routes.singleWhere((r) => r.legs.single.line == 'Direct');
      expect(route.legs.single.line, 'Direct');
      expect(route.legs.single.headsign, 'B');
      expect(route.legs.single.stops, 1);
      expect(route.leaveAt.toUtc(), _ist(8, 58));
      expect(route.arriveAt.toUtc(), end);
      expect(route.knownFare, 15);
      expect(route.feedVersion, 'January');
      expect(router.plan(origin: _b, destination: _a, arriveBy: end), isEmpty);
      expect(router.plan(origin: _a, destination: _b, arriveBy: _ist(11, 0)), isEmpty);
    });

    test('exact services use the headway grid and exclude the end of their window', () {
      final router = _router([
        _trip('Exact', [0, 3], [_s(6), _s(6, 30)], frequencies: [GtfsFrequency(_s(8), _s(9), 600, true)]),
      ]);
      final route = router.plan(origin: _a, destination: _b, arriveBy: _ist(9, 30)).single;
      expect(route.leaveAt.toUtc(), _ist(8, 48));
      expect(route.legs.single.departAt!.toUtc(), _ist(8, 50));
      expect(route.arriveAt.toUtc(), _ist(9, 20));
      expect(router.plan(origin: _a, destination: _b, arriveBy: _ist(8, 29)), isEmpty);
    });

    test('non-exact boarding reserves a full headway and uses departure after dwell at X', () {
      final router = _router([
        _trip(
          'Frequent',
          [0, 1, 3],
          [_s(8), _s(8, 10), _s(8, 30)],
          departures: [_s(8), _s(8, 12), _s(8, 30)],
          frequencies: [GtfsFrequency(_s(8), _s(10), 600, false)],
        ),
      ]);
      final route = router.plan(origin: _x, destination: _b, arriveBy: _ist(9, 35)).single;
      final leg = route.legs.single;
      expect(leg.from, 'X');
      expect(leg.to, 'B');
      expect(leg.minutes, 18);
      expect(leg.departAt!.toUtc(), _ist(9, 17));
      expect(leg.arriveAt!.toUtc(), _ist(9, 35));
      expect(route.leaveAt.toUtc(), _ist(9, 7));
      expect(route.totalMinutes, 28);
      expect(route.knownFare, isNull);
    });

    test('directed interchange uses the full walk plus boarding time', () {
      final services = [
        _trip('One', [0, 1], [_s(9), _s(9, 20)], fare: 10),
        _trip('Two', [2, 3], [_s(9, 25), _s(9, 40)], fare: 15),
      ];
      List<RouteResult> plan(GtfsTransfer link) =>
          _router(services, transfers: [link]).plan(origin: _a, destination: _b, arriveBy: _ist(9, 40));
      final route = plan(const GtfsTransfer(1, 2, 180)).single;
      expect(route.legs.map((l) => l.mode), ['TRAIN', 'WALK', 'TRAIN']);
      expect(route.legs.map((l) => l.from), ['A', 'X', 'Y']);
      expect(route.legs.map((l) => l.to), ['X', 'Y', 'B']);
      expect(route.walkMinutes, 3);
      expect(route.totalMinutes, 42);
      expect(route.knownFare, 25);
      expect(plan(const GtfsTransfer(1, 2, 181)), isEmpty);
      expect(plan(const GtfsTransfer(2, 1, 180)), isEmpty);
    });

    test('a same-stop minimum interchange overrides the zero-distance default', () {
      final services = [
        _trip('One', [0, 1], [_s(9), _s(9, 20)]),
        _trip('Two', [1, 3], [_s(9, 25), _s(9, 40)]),
      ];
      final tight = _router(services, transfers: [const GtfsTransfer(1, 1, 240)]);
      expect(tight.plan(origin: _a, destination: _b, arriveBy: _ist(9, 40)), isEmpty);
      final route = _router(services).plan(origin: _a, destination: _b, arriveBy: _ist(9, 40)).single;
      expect(route.transitLegs, 2);
      expect(route.walkMinutes, 0);
    });
  });

  group('walks and coverage', () {
    test('walks cannot cross a river and only cross a canal via a nearby bridge', () {
      // Encoded line from (22.54, 88.302) to (22.56, 88.302), across the walk.
      const barrier = '"_jqhCon}yO_|B?"';
      const bridge = '[22.552,88.302]';
      final feed = _router([direct]).feed;
      List<RouteResult> plan(String json) => GtfsRouter(
        feed,
        WalkLinks.fromJson(json),
      ).plan(origin: _a, destination: (lat: 22.55, lng: 88.304), arriveBy: _ist(9, 20));
      expect(plan('{"rv":[$barrier],"wc":[],"wb":[$bridge]}'), isEmpty);
      expect(plan('{"rv":[],"wc":[$barrier],"wb":[]}'), isEmpty);
      final detour = plan('{"rv":[],"wc":[$barrier],"wb":[$bridge]}').single;
      expect(detour.walkOnly, isTrue);
      expect(detour.walkMinutes, 11);
    });

    test('access and egress walks are part of the total and the deadline', () {
      const from = (lat: 22.55, lng: 88.299);
      const to = (lat: 22.55, lng: 88.371);
      final router = _router([direct]);
      final route = router
          .plan(origin: from, destination: to, arriveBy: _ist(9, 22), fromName: 'Home', toName: 'Job')
          .single;
      expect(route.legs.map((l) => l.from), ['Home', 'A', 'B']);
      expect(route.legs.map((l) => l.to), ['A', 'B', 'Job']);
      expect(route.leaveAt.toUtc(), _ist(8, 56));
      expect(route.arriveAt.toUtc(), _ist(9, 22));
      expect(route.walkMinutes, 4);
      expect(router.plan(origin: from, destination: to, arriveBy: _ist(9, 21)), isEmpty);
    });

    test('a short walk needs no transit, duplicate pins and distant places yield no route', () {
      final router = _router([direct]);
      final end = _ist(9, 20);
      final walk = router.plan(origin: _a, destination: (lat: 22.55, lng: 88.304), arriveBy: end).single;
      expect(walk.walkOnly, isTrue);
      expect(walk.knownFare, 0);
      expect(walk.walkMinutes, 8);
      expect(walk.leaveAt.toUtc(), _ist(9, 12));
      expect(walk.arriveAt.toUtc(), end);
      expect(router.plan(origin: _a, destination: _a, arriveBy: end), isEmpty);
      const far = (lat: 22.9, lng: 88.8);
      expect(router.plan(origin: far, destination: _b, arriveBy: end), isEmpty);
      expect(router.plan(origin: _a, destination: far, arriveBy: end), isEmpty);
    });
  });
}
