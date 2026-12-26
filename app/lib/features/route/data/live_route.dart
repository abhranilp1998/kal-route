import '../../../core/api/gtfs_realtime.dart';
import 'route_result.dart';

/// Observations never overwrite the saved timetable. An exact run must match
/// trip, Kolkata service day, first-stop time, feed version and stop index.
GtfsRealtimeStatus? observedStop(
  RouteResult route,
  RouteLeg leg,
  GtfsRealtime? live,
  DateTime now, {
  bool arrival = false,
  int? index,
}) {
  final ride = leg.ride;
  if (ride == null || live == null || route.feedVersion != live.feedVersion || ride.estimated) return null;
  return live.forStop(
    tripId: ride.tripId,
    serviceDate: ride.serviceDate,
    startTime: ride.startTime,
    stopIndex: index ?? (arrival ? ride.alight : ride.board),
    now: now,
    arrival: arrival,
  );
}

/// Check the itinerary against known changes. Missing information is neutral.
/// Use any existing wait before declaring a missed connection.
String? disruption(RouteResult route, GtfsRealtime? live, DateTime arriveBy, DateTime now) {
  if (live == null || route.feedVersion != live.feedVersion) return null;
  var ready = route.leaveAt;
  for (final leg in route.legs) {
    if (leg.isBreak) {
      ready = ready.add(Duration(minutes: leg.minutes));
      if (leg.arriveAt != null && ready.isAfter(leg.arriveAt!)) {
        return 'The delay leaves less than ${leg.minutes} min at ${leg.from}.';
      }
      ready = leg.arriveAt ?? ready;
      continue;
    }
    if (leg.isWalk) {
      ready = ready.add(Duration(minutes: leg.minutes));
      continue;
    }
    final board = observedStop(route, leg, live, now);
    final exit = observedStop(route, leg, live, now, arrival: true);
    final name = leg.line ?? leg.mode;
    if (board?.canceled == true || exit?.canceled == true) return '$name is canceled.';
    if (board?.skipped == true) return '$name skips ${leg.from}.';
    if (exit?.skipped == true) return '$name skips ${leg.to}.';
    final departure = board?.predictedTime ?? leg.departAt;
    if (departure != null && ready.isAfter(departure)) return 'You may miss $name at ${leg.from}.';
    ready = exit?.predictedTime ?? leg.arriveAt ?? (departure ?? ready).add(Duration(minutes: leg.minutes));
    if (exit?.predictedTime == null && board?.predictedTime != null && ready.isBefore(board!.predictedTime!)) {
      return 'The delay on $name puts the arrival at risk.';
    }
  }
  return ready.isAfter(arriveBy) ? 'The latest prediction misses your arrival time.' : null;
}
