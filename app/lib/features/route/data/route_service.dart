import '../../settings/data/prefs.dart';
import 'route_result.dart';

/// Picks the best route for the user's preferences.
RouteResult pickBest(List<RouteResult> routes, Prefs p) => rankRoutes(routes, p).first;

List<RouteResult> rankRoutes(List<RouteResult> routes, Prefs p) {
  if (routes.isEmpty) throw ArgumentError('no routes');
  var pool = p.avoidLongWalks ? routes.where((r) => r.walkMinutes <= 15).toList() : [...routes];
  if (pool.isEmpty) pool = [...routes];

  pool.sort((a, b) {
    final primary = switch (p.priority) {
      'cheapest' => (a.knownFare ?? 0x7fffffff).compareTo(b.knownFare ?? 0x7fffffff),
      'least_changes' => a.transitLegs.compareTo(b.transitLegs),
      _ => a.totalMinutes.compareTo(b.totalMinutes),
    };
    if (primary != 0) return primary;
    final duration = a.totalMinutes.compareTo(b.totalMinutes);
    return duration != 0 ? duration : b.leaveAt.compareTo(a.leaveAt);
  });
  return pool;
}

/// When to actually walk out of the door: route departure minus buffer.
DateTime leaveTime(RouteResult r, Prefs p) => r.leaveAt.subtract(Duration(minutes: p.bufferMinutes));
