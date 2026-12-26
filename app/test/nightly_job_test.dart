import 'dart:async';

import 'package:commute_planner/core/api/mock_directions_client.dart';
import 'package:commute_planner/core/db/app_database.dart';
import 'package:commute_planner/core/notifications/nightly_job.dart';
import 'package:commute_planner/core/notifications/notification_service.dart';
import 'package:commute_planner/core/utils/time_utils.dart';
import 'package:commute_planner/features/places/data/place.dart';
import 'package:commute_planner/features/places/data/place_repository.dart';
import 'package:commute_planner/features/plan/data/plan_repository.dart';
import 'package:commute_planner/features/plan/data/trip.dart';
import 'package:commute_planner/features/route/data/route_result.dart';
import 'package:commute_planner/features/settings/data/prefs.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

class _Source extends MockDirectionsClient {
  _Source(this.fetch);

  final Future<List<RouteResult>> Function(DateTime arriveBy) fetch;

  @override
  Future<List<RouteResult>> transitRoutes({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    required DateTime arriveBy,
    String? fromName,
    String? toName,
  }) => fetch(arriveBy);
}

List<RouteResult> _routes(DateTime end) => [
  RouteResult([const RouteLeg('BUS', 'Bus', 'A', 'B', 30, 15)], end.subtract(const Duration(minutes: 30)), end),
];

void main() {
  final now = DateTime(2026, 12, 31, 21);
  final tomorrow = DateTime(2027, 1, 1);

  test('exact notification time advances a calendar day through year and leap boundaries', () {
    expect(nextRunAt(21, 0, now), DateTime(2027, 1, 1, 21));
    expect(nextRunAt(21, 0, DateTime(2028, 2, 28, 22)), DateTime(2028, 2, 29, 21));
    expect(nextRunAt(0, 1, tomorrow), DateTime(2027, 1, 1, 0, 1));
  });

  test('worker delayed overnight never sends the next plan early', () {
    final prefs = Prefs();
    expect(nightlyRunDue(now, now, prefs), isTrue);
    expect(nightlyRunDue(now, now.subtract(const Duration(minutes: 1)), prefs), isFalse);
    expect(nightlyRunDue(now, tomorrow, prefs), isFalse);
    expect(nightlyRunDue(now, atTime(tomorrow, 20, 59), prefs), isFalse);
    expect(nightlyRunDue(now, atTime(tomorrow, 21, 0), prefs), isTrue);
    expect(nightlyRunDue(null, now, prefs), isTrue);
  });

  test('timetable advice is labelled as an estimate', () {
    final summary = NightlySummary(1, firstLeave: now, firstFrom: 'A', firstTo: 'B', source: 'gtfs');
    expect(summary.body, contains('Timetable estimate'));
  });

  group('nightly refresh', () {
    late AppDatabase db;
    late PlaceRepository places;
    late PlanRepository plans;
    late Place a, b;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      plans = PlanRepository(db);
      places = PlaceRepository(db);
      a = await places.save(Place(name: 'A', lat: 22.5, lng: 88.3));
      b = await places.save(Place(name: 'B', lat: 22.6, lng: 88.4));
    });
    tearDown(() => db.close());

    Future<Trip> add(int hour, {TripStatus status = TripStatus.planned}) => plans.save(
      Trip(date: tomorrow, fromPlaceId: a.id, toPlaceId: b.id, arriveBy: atTime(tomorrow, hour, 0), status: status),
    );

    Future<NightlySummary> run(_Source client) => runNightlyPlan(db, client, Prefs(), now: now);

    test('preserves old cache on empty or failed responses without advertising stale times', () async {
      final old = await add(6);
      old
        ..routeFetchedAt = now.subtract(const Duration(hours: 1))
        ..cachedRouteJson = 'damaged'
        ..leaveAt = atTime(tomorrow, 5, 10);
      await plans.save(old);
      await add(8);
      await add(10);
      final summary = await run(
        _Source((end) async {
          if (end.hour == 6) throw TimeoutException('offline');
          if (end.hour == 8) return [];
          return _routes(end);
        }),
      );
      expect(summary.failed, 2);
      expect(summary.firstLeave, atTime(tomorrow, 9, 25));
      expect(summary.body, contains('2 of 3'));
      expect(summary.body, isNot(contains('5:10')));
      final trips = await plans.tripsOn(tomorrow);
      expect(trips.first.cachedRouteJson, 'damaged');
      expect(trips.first.routeFetchedAt, old.routeFetchedAt);
      expect(trips.map((t) => t.status), [TripStatus.planned, TripStatus.planned, TripStatus.notified]);
    });

    test('no refreshed departures when the only leave time is already past', () async {
      final trip = await add(0);
      final result = await runNightlyPlan(
        db,
        _Source((end) async => _routes(end)),
        Prefs(),
        now: DateTime(2026, 12, 31, 23, 55),
      );
      expect(result.firstLeave, isNull);
      expect(result.body, contains('unavailable'));
      expect(result.failed, 1);
      expect((await plans.byId(trip.id))!.status, TripStatus.planned);
    });

    test('early arrivals call out a departure today, done/skipped trips are never fetched', () async {
      await add(0);
      await add(8, status: TripStatus.done);
      await add(9, status: TripStatus.skipped);
      final calls = <int>[];
      final summary = await run(
        _Source((end) async {
          calls.add(end.hour);
          return _routes(end);
        }),
      );
      expect(calls, [0]);
      expect(summary.tripCount, 1);
      expect(summary.firstLeave, DateTime(2026, 12, 31, 23, 25));
      expect(summary.body, contains('23:25 today'));
      expect(summary.body, contains('Example'));
    });

    test('deletions during a request never resurrect a trip or announce one already deleted', () async {
      final first = await add(10);
      final second = await add(11);
      final summary = await run(
        _Source((end) async {
          if (end.hour == 11) {
            await plans.delete(first.id);
            await plans.delete(second.id);
          }
          return _routes(end);
        }),
      );
      expect(summary.tripCount, 0);
      expect(await plans.all(), isEmpty);
      await expectLater(plans.save(first), throwsStateError);
      expect(await plans.all(), isEmpty);
    });

    test('a place deleted during a request cascades safely', () async {
      await add(10);
      final summary = await run(
        _Source((end) async {
          await places.delete(a.id);
          return _routes(end);
        }),
      );
      expect(summary.tripCount, 0);
      expect(await plans.all(), isEmpty);
    });

    test('pin moved during planning discards the late route even for an initially empty cache', () async {
      final trip = await add(10);
      final summary = await run(
        _Source((end) async {
          await places.save(a.copyWith(lat: 22.55));
          return _routes(end);
        }),
      );
      expect(summary.failed, 1);
      expect(summary.firstLeave, isNull);
      expect((await plans.byId(trip.id))!.cachedRouteJson, isNull);
    });

    test('a newer plan wins even when SQLite stores the same fetch timestamp', () async {
      final trip = await add(10);
      trip
        ..routeFetchedAt = now
        ..cachedRouteJson = 'old';
      await plans.save(trip);
      final summary = await run(
        _Source((end) async {
          await plans.save(trip..cachedRouteJson = 'new');
          return _routes(end);
        }),
      );
      expect(summary.firstLeave, isNull);
      expect((await plans.byId(trip.id))!.cachedRouteJson, 'new');
    });

    test('rescheduled or cancelled trips cannot be overwritten by a late response', () async {
      final first = await add(9);
      final second = await add(10);
      final summary = await run(
        _Source((end) async {
          if (end.hour == 9) await plans.save(first..arriveBy = atTime(tomorrow, 14, 30));
          if (end.hour == 10) await plans.save(second..status = TripStatus.skipped);
          return _routes(end);
        }),
      );
      expect(summary.tripCount, 1);
      expect(summary.failed, 1);
      expect((await plans.byId(first.id))!.arriveBy, atTime(tomorrow, 14, 30));
      expect((await plans.byId(second.id))!.status, TripStatus.skipped);
      expect((await plans.all()).every((t) => t.leaveAt == null), isTrue);
    });
  });

  testWidgets('worker respects app and channel permissions and never prompts', (tester) async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    var enabled = false;
    var muted = true;
    final posted = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return true;
        case 'areNotificationsEnabled':
          return enabled;
        case 'getNotificationChannels':
          return [
            if (muted)
              {
                'id': 'nightly_plan',
                'name': 'Plan',
                'importance': 0,
                'showBadge': true,
                'bypassDnd': false,
                'enableLights': false,
                'enableVibration': false,
                'ledColor': 0,
                'playSound': false,
              },
          ];
        case 'show':
          posted.add(call.arguments['body'] as String);
          return null;
        default:
          fail('Unexpected notification call ${call.method}');
      }
    });
    Future<bool> show() => NotificationService.show(title: 'Title', body: 'Plan');
    expect(await show(), isFalse);
    enabled = true;
    expect(await show(), isFalse);
    muted = false;
    expect(await show(), isTrue);
    expect(posted, ['Plan']);
  });
}
