import 'dart:math' as math;

import '../../features/route/data/route_result.dart';
import '../geo/walk_links.dart';
import 'directions_client.dart';
import 'gtfs_feed.dart';

/// Routes backward from the requested arrival, retaining the latest feasible
/// connection at each stop per round (one additional transit vehicle).
class GtfsRouter {
  GtfsRouter(this.feed, this.walks) {
    for (final link in feed.transfers) {
      (_transfers[link.to] ??= {})[link.from] = link.seconds;
    }
  }

  final GtfsFeed feed;
  final WalkLinks walks;
  final _transfers = <int, Map<int, int>>{};
  final _nearby = <int, Map<int, int>>{};
  late final _points = [for (final s in feed.stops) (lat: s.lat, lng: s.lng)];

  Map<int, int> _connections(int to) => _nearby.putIfAbsent(to, () {
    final links = <int, int>{to: 0, ...?_transfers[to]};
    for (var i = 0; i < _points.length; i++) {
      if (links.containsKey(i)) continue;
      final minutes = walks.minutes(_points[i], _points[to], limit: 250);
      if (minutes != null) links[i] = math.max(2, minutes) * 60;
    }
    return links;
  });

  List<RouteResult> plan({
    required Point origin,
    required Point destination,
    required DateTime arriveBy,
    String fromName = 'Start',
    String toName = 'Destination',
  }) {
    if (metres(origin, destination) < 5) return [];
    final local = feed.agencyTime(arriveBy);
    final day = DateTime.utc(local.year, local.month, local.day);
    final date = day.year * 10000 + day.month * 100 + day.day;
    if (date < feed.startDate || date > feed.endDate) throw const DirectionsException('OUT_OF_SERVICE_DATES');
    final epoch = feed.serviceOrigin(day);
    final deadline = arriveBy.difference(epoch).inSeconds;
    DateTime clock(int s) => epoch.add(Duration(seconds: s)).toLocal();
    final stops = feed.stops;
    final access = <int, int>{};
    var onward = <int, _Path>{};
    for (var i = 0; i < stops.length; i++) {
      final a = walks.minutes(origin, _points[i]);
      if (a != null) access[i] = a;
      final b = walks.minutes(_points[i], destination);
      if (b != null) onward[i] = _Path(deadline - b * 60, [], b);
    }
    if (access.isEmpty || onward.isEmpty) return [];
    final results = <RouteResult>[];
    final direct = walks.minutes(origin, destination, limit: 900);
    if (direct != null && direct > 0) {
      final start = arriveBy.subtract(Duration(minutes: direct));
      results.add(
        RouteResult([RouteLeg('WALK', null, fromName, toName, direct, 0)], start, arriveBy, feedVersion: feed.version),
      );
    }

    // Keep previous service day for trains running past 24:00.
    final runs = <(GtfsTrip, int)>[];
    final previous = day.subtract(const Duration(days: 1));
    final previousOffset = feed.serviceOrigin(previous).difference(epoch).inSeconds;
    for (final trip in feed.trips) {
      if (trip.calendar.runsOn(day)) runs.add((trip, 0));
      final end =
          trip.arrivals.last + (trip.frequencies.isEmpty ? 0 : trip.frequencies.last.end - trip.departures.first);
      if (date > feed.startDate && end + previousOffset >= deadline - 5 * 3600 && trip.calendar.runsOn(previous)) {
        runs.add((trip, previousOffset));
      }
    }
    for (var round = 0; round < 3 && onward.isNotEmpty; round++) {
      final rides = <int, _Path>{};
      // Don't prune a faster or cheaper first vehicle merely because
      // a different one leaves the same stop later.
      final options = <(int, String), _Path>{};
      for (final (trip, offset) in runs) {
        final ids = trip.stops;
        for (var end = ids.length - 1; end > 0; end--) {
          final tail = onward[ids[end]];
          if (tail == null || tail.rides.any((r) => r.trip.id == trip.id)) continue;
          final run = _latest(trip, end, tail.ready - offset);
          if (run == null) continue;
          final shift = offset + run.shift;
          final arrival = trip.arrivals[end] + shift;
          // Avoid multi-hour waits and previous-evening services masquerading
          // as a next-day commute. A transfer may require waiting for a train.
          if (tail.ready - arrival > 3600) continue;
          for (var start = end - 1; start >= 0; start--) {
            final dep = trip.departures[start] + shift;
            final ready = dep - run.allowance;
            final id = ids[start];
            if (arrival <= dep || deadline - ready > 5 * 3600) continue;
            final earlier = ready <= (rides[id]?.ready ?? -86400);
            final key = (id, trip.id);
            if (earlier && (!access.containsKey(id) || ready <= (options[key]?.ready ?? -86400))) continue;
            final candidate = _Path(ready, [
              _Ride(trip, start, end, dep, arrival, tail.walk, offset),
              ...tail.rides,
            ], 0);
            if (!earlier) rides[id] = candidate;
            if (access.containsKey(id)) options[key] = candidate;
          }
        }
      }
      for (final path in options.values) {
        final first = path.rides.first;
        final stop = first.trip.stops[first.start];
        final walk = access[stop]!;
        final start = clock(path.ready - walk * 60);
        final legs = <RouteLeg>[];
        if (walk > 0) {
          legs.add(RouteLeg('WALK', null, fromName, stops[stop].name, walk, 0, departAt: start));
        }
        for (var i = 0; i < path.rides.length; i++) {
          final ride = path.rides[i];
          final trip = ride.trip;
          final target = stops[trip.stops[ride.end]].name;
          final relative = ride.departure - trip.departures[ride.start];
          final runStart = trip.departures.first + relative - ride.offset;
          final serviceDay = ride.offset == 0 ? day : previous;
          legs.add(
            RouteLeg(
              trip.mode,
              trip.line,
              stops[trip.stops[ride.start]].name,
              target,
              ((ride.arrival - ride.departure) / 60).ceil(),
              trip.fare,
              stops: ride.end - ride.start,
              headsign: trip.headsign,
              departAt: clock(ride.departure),
              arriveAt: clock(ride.arrival),
              ride: ScheduledRide(
                tripId: trip.id,
                serviceDate: serviceDay.year * 10000 + serviceDay.month * 100 + serviceDay.day,
                startTime: runStart,
                board: ride.start,
                alight: ride.end,
                estimated: trip.frequencies.any((f) => !f.exact && runStart >= f.start && runStart < f.end),
                stopPoints: [
                  for (var k = ride.start; k <= ride.end; k++)
                    (lat: stops[trip.stops[k]].lat, lng: stops[trip.stops[k]].lng),
                ],
                calls: [
                  for (var k = ride.start + 1; k < ride.end; k++)
                    (name: stops[trip.stops[k]].name, at: clock(trip.arrivals[k] + relative)),
                ],
              ),
            ),
          );
          if (ride.walk > 0) {
            final next = i + 1 < path.rides.length ? path.rides[i + 1] : null;
            final name = next == null ? toName : stops[next.trip.stops[next.start]].name;
            legs.add(RouteLeg('WALK', null, target, name, ride.walk, 0, departAt: clock(ride.arrival)));
          }
        }
        final last = path.rides.last;
        results.add(RouteResult(legs, start, clock(last.arrival + last.walk * 60), feedVersion: feed.version));
      }
      if (round == 2) break;
      onward = {};
      for (final entry in rides.entries) {
        final path = entry.value;
        for (final link in _connections(entry.key).entries) {
          final walk = (link.value / 60).ceil();
          final ready = path.ready - walk * 60;
          if (ready > (onward[link.key]?.ready ?? -86400)) {
            onward[link.key] = _Path(ready, path.rides, walk);
          }
        }
      }
    }
    return results;
  }

  // A frequency window is defined at the first stop and excludes end_time.
  // For non-exact services reserve a full headway before the estimated ride.
  ({int shift, int allowance})? _latest(GtfsTrip trip, int end, int deadline) {
    final latest = deadline - trip.arrivals[end];
    if (trip.frequencies.isEmpty) return latest < 0 ? null : (shift: 0, allowance: 120);
    final first = trip.departures.first;
    int? best;
    var wait = 0;
    for (final f in trip.frequencies) {
      final last = math.min(first + latest, f.end - 1);
      if (last < f.start) continue;
      final estimate = f.exact ? f.start + ((last - f.start) ~/ f.headway) * f.headway : last;
      final allowance = f.exact ? 120 : f.headway;
      if (best == null || estimate - allowance > best - wait) {
        best = estimate;
        wait = allowance;
      }
    }
    return best == null ? null : (shift: best - first, allowance: wait);
  }
}

class _Path {
  const _Path(this.ready, this.rides, this.walk);
  final int ready;
  final List<_Ride> rides;
  final int walk;
}

class _Ride {
  const _Ride(this.trip, this.start, this.end, this.departure, this.arrival, this.walk, this.offset);
  final GtfsTrip trip;
  final int start, end, departure, arrival, walk, offset;
}
