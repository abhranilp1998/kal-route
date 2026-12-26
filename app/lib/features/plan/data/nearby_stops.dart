import '../../../core/api/gtfs_feed.dart';
import '../../../core/geo/coordinates.dart';
import '../../../core/geo/walk_links.dart';

class NearbyStop {
  NearbyStop(this.stop, this.distance);

  final GtfsStop stop;
  final double distance;
  final lines = <String, Set<String>>{};

  String get distanceLabel => switch (distance) {
    < 50 => 'Under 50 m',
    < 995 => '${(distance / 10).round() * 10} m',
    _ => '${(distance / 1000).toStringAsFixed(1)} km',
  };
}

/// Search the downloaded timetable locally. A stop may serve multiple modes
/// and multiple runs of the same line, including trips ending at this stop.
List<NearbyStop> nearbyStops(GtfsFeed feed, Point origin) {
  if (!validCoordinates(origin.lat, origin.lng)) throw ArgumentError('Invalid search point');
  final nearby = <int, NearbyStop>{};
  for (final (index, stop) in feed.stops.indexed) {
    final distance = metres(origin, (lat: stop.lat, lng: stop.lng));
    if (distance <= 3000) nearby[index] = NearbyStop(stop, distance);
  }
  if (nearby.isEmpty) return [];
  for (final trip in feed.trips) {
    for (final i in trip.stops) {
      final result = nearby[i];
      if (result != null) (result.lines[trip.mode] ??= {}).add(trip.line);
    }
  }
  return nearby.values.where((r) => r.lines.isNotEmpty).toList()..sort((a, b) {
    final byDistance = a.distance.compareTo(b.distance);
    if (byDistance != 0) return byDistance;
    final byName = a.stop.name.compareTo(b.stop.name);
    return byName != 0 ? byName : a.stop.id.compareTo(b.stop.id);
  });
}
