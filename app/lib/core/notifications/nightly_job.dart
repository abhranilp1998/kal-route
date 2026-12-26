import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:workmanager/workmanager.dart';

import '../../features/places/data/place_repository.dart';
import '../../features/plan/data/plan_repository.dart';
import '../../features/plan/data/trip.dart';
import '../../features/plan/data/trip_planner.dart';
import '../../features/route/data/route_result.dart';
import '../../features/settings/data/prefs.dart';
import '../api/directions_source.dart';
import '../api/gtfs_client.dart';
import '../api/directions_client.dart';
import '../db/app_database.dart';
import '../utils/time_utils.dart';
import 'notification_service.dart';

const nightlyTask = 'nightly_plan';

class NightlySummary {
  NightlySummary(
    this.tripCount, {
    this.firstLeave,
    this.firstFrom,
    this.firstTo,
    this.firstArrive,
    this.failed = 0,
    this.leavesToday = false,
    this.source,
  });
  final int tripCount;
  final DateTime? firstLeave, firstArrive;
  final String? firstFrom, firstTo;
  final int failed; // trips without a fresh, usable departure
  final bool leavesToday;
  final String? source;

  String get title =>
      tripCount == 0 ? 'Nothing planned for tomorrow' : '$tripCount trip${tripCount > 1 ? 's' : ''} tomorrow';

  String get body {
    if (tripCount == 0) return 'Add a trip to plan your route.';
    final unavailable = '$failed of $tripCount routes could not be refreshed';
    if (firstLeave == null) {
      return tripCount == 1 ? 'Route unavailable. Try again in the app.' : '$unavailable. Try again in the app.';
    }
    final prefix = switch (source) {
      'example' => 'Example',
      'gtfs' => 'Timetable estimate',
      _ => failed == 0 ? 'First' : 'Earliest refreshed trip',
    };
    final warning = failed == 0 ? '' : '$unavailable. ';
    final when = leavesToday ? ' today' : '';
    final arrive = firstArrive == null ? '' : ' (arrive ${fmtTime(firstArrive!)})';
    return '$warning$prefix · leave $firstFrom at ${fmtTime(firstLeave!)}$when for $firstTo$arrive';
  }
}

bool _active(Trip t) => t.status == TripStatus.planned || t.status == TripStatus.notified;

/// Refresh trips independently. Never hold a database transaction open over
/// the network or announce a cached departure when its refresh failed.
Future<NightlySummary> runNightlyPlan(AppDatabase db, DirectionsSource client, Prefs prefs, {DateTime? now}) async {
  final tomorrow = tomorrowDate(now);
  final plans = PlanRepository(db);
  final places = PlaceRepository(db);
  final trips = (await plans.tripsOn(tomorrow)).where(_active);
  if (trips.isEmpty) return NightlySummary(0);

  if (client is GtfsClient) {
    try {
      await client.refresh();
    } on DirectionsException {
      final count = (await plans.tripsOn(tomorrow)).where(_active).length;
      return NightlySummary(count, failed: count);
    }
  }

  final byId = {for (final p in await places.all()) p.id: p};
  final refreshed = <int, Trip>{};
  for (final trip in trips) {
    final from = byId[trip.fromPlaceId], to = byId[trip.toPlaceId], via = byId[trip.viaPlaceId];
    if (from == null || to == null || !PlanRepository.matchesPins(trip, from: from, to: to, via: via)) continue;
    final previousFetch = trip.routeFetchedAt, previousRoute = trip.cachedRouteJson;
    final RouteResult? route;
    try {
      route = await planTrip(trip, from: from, to: to, via: via, client: client, prefs: prefs, now: now);
    } on DirectionsException catch (e) {
      if (client is GtfsClient && e.status == 'OUT_OF_SERVICE_DATES') break;
      continue;
    } catch (_) {
      continue; // An outage on one route must not prevent later trips.
    }
    if (route == null || !trip.leaveAt!.isAfter(now ?? DateTime.now())) continue;
    final saved = await plans.saveRefresh(
      trip,
      from: from,
      to: to,
      via: via,
      previousFetch: previousFetch,
      previousRoute: previousRoute,
      markNotified: true,
    );
    if (saved) refreshed[trip.id] = trip;
  }

  // Another trip may have been deleted or changed while fetching a later one.
  final (current, names) = await db.transaction(
    () async =>
        ((await plans.tripsOn(tomorrow)).where(_active).toList(), {for (final p in await places.all()) p.id: p.name}),
  );
  final finished = now ?? DateTime.now();
  final fresh = current.where((t) {
    final saved = refreshed[t.id];
    return saved != null &&
        t.cachedRouteJson == saved.cachedRouteJson &&
        t.viaPlaceId == saved.viaPlaceId &&
        t.breakMinutes == saved.breakMinutes &&
        t.leaveAt != null &&
        t.leaveAt!.isAfter(finished);
  }).toList()..sort((a, b) => a.leaveAt!.compareTo(b.leaveAt!));
  if (fresh.isEmpty) return NightlySummary(current.length, failed: current.length);
  final first = fresh.first;
  return NightlySummary(
    current.length,
    firstLeave: first.leaveAt,
    firstArrive: cachedRoute(first)?.arriveAt,
    firstFrom: names[first.fromPlaceId],
    firstTo: names[first.toPlaceId],
    failed: current.length - fresh.length,
    leavesToday: first.leaveAt!.isBefore(tomorrow),
    source: first.routeSource,
  );
}

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, data) async {
    if (task != nightlyTask) return true;
    WidgetsFlutterBinding.ensureInitialized();
    final db = AppDatabase();
    final httpClient = http.Client();
    try {
      final prefs = await PrefsStore.load();
      final now = DateTime.now();
      final scheduled = DateTime.tryParse(data?['scheduledFor'] as String? ?? '');
      if (nightlyRunDue(scheduled, now, prefs)) {
        final source = directionsFromEnv(httpClient: httpClient);
        if (source is GtfsClient) await source.loadSettings();
        final summary = await runNightlyPlan(db, source, prefs);
        if (summary.tripCount > 0 && DateTime.now().isBefore(tomorrowDate(now))) {
          await NotificationService.show(title: summary.title, body: summary.body, payload: 'tomorrow');
        }
      }
      // Replacing the running worker here would cancel its own execution.
      await _schedule(prefs.notifyHour, prefs.notifyMinute, ExistingWorkPolicy.append);
      return true;
    } catch (_) {
      return false; // WorkManager retries with backoff.
    } finally {
      httpClient.close();
      await db.close();
    }
  });
}

/// A late worker from yesterday must not send tonight's plan this morning.
/// Older installations did not supply the scheduled date.
bool nightlyRunDue(DateTime? scheduled, DateTime now, Prefs prefs) {
  if (scheduled == null) return true;
  if (scheduled.isAfter(now)) return false;
  if (scheduled.isBefore(DateTime(now.year, now.month, now.day))) {
    return !now.isBefore(atTime(now, prefs.notifyHour, prefs.notifyMinute));
  }
  return true;
}

DateTime nextRunAt(int hour, int minute, DateTime now) {
  final today = atTime(now, hour, minute);
  return today.isAfter(now) ? today : DateTime(now.year, now.month, now.day + 1, hour, minute);
}

bool get backgroundJobsSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// App startup preserves an existing pending or in-progress job.
Future<void> ensureScheduled(int hour, int minute) => _schedule(hour, minute, ExistingWorkPolicy.keep);

/// An explicit notification time change supersedes the previous schedule.
Future<void> scheduleNextRun(int hour, [int minute = 0]) => _schedule(hour, minute, ExistingWorkPolicy.replace);

Future<void> _schedule(int hour, int minute, ExistingWorkPolicy policy) async {
  if (!backgroundJobsSupported) return;
  final now = DateTime.now();
  final next = nextRunAt(hour, minute, now);
  await Workmanager().registerOneOffTask(
    nightlyTask,
    nightlyTask,
    initialDelay: next.difference(now),
    inputData: {'scheduledFor': next.toIso8601String()},
    existingWorkPolicy: policy,
    constraints: Constraints(networkType: NetworkType.connected),
    backoffPolicy: BackoffPolicy.linear,
    backoffPolicyDelay: const Duration(minutes: 10),
  );
}
