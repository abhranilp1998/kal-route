import 'dart:math' as math;

import '../../../core/api/gtfs_feed.dart';
import '../../../core/geo/coordinates.dart';
import '../../../core/geo/location_service.dart';
import '../../../core/geo/walk_links.dart';
import '../../places/data/place.dart';
import '../../route/data/route_result.dart';

enum StopKind { start, board, pass, exit, pause, destination }

class JourneyStop {
  const JourneyStop(this.name, this.point, this.kind, this.at, {this.leg, this.index});
  final String name;
  final Point point;
  final StopKind kind;
  final DateTime at;
  final RouteLeg? leg;
  final int? index;
  String get mode => switch (kind) {
    StopKind.exit || StopKind.pass => leg!.mode,
    _ => 'WALK',
  };
  String get label => switch (kind) {
    StopKind.start => 'Start',
    StopKind.board => 'Board ${leg!.line ?? leg!.mode}',
    StopKind.pass => 'Stay on ${leg!.line ?? leg!.mode}',
    StopKind.exit => 'Get off ${leg!.line ?? leg!.mode}',
    StopKind.pause => '${leg!.minutes} min break',
    StopKind.destination => 'Destination',
  };
}

Point coordinates(Place place) => (lat: place.lat, lng: place.lng);

/// Resolve older trips only when the schedule version, run, stop indices
/// and labels match. Never guess stop coordinates from a station name.
List<Point>? _resolve(RouteResult route, RouteLeg leg, GtfsFeed? feed) {
  final ride = leg.ride;
  if (ride == null || ride.board < 0 || ride.alight - ride.board != ride.calls.length + 1) return null;
  if (ride.stopPoints.length == ride.calls.length + 2) return ride.stopPoints;
  if (feed == null || feed.version != route.feedVersion) return null;
  final trip = feed.trips.where((t) => t.id == ride.tripId).firstOrNull;
  if (trip == null || trip.mode != leg.mode || ride.alight >= trip.stops.length) return null;
  final names = [leg.from, for (final c in ride.calls) c.name, leg.to];
  final points = <Point>[];
  for (final (offset, name) in names.indexed) {
    final stop = feed.stops[trip.stops[ride.board + offset]];
    if (stop.name != name) return null;
    points.add((lat: stop.lat, lng: stop.lng));
  }
  return points;
}

List<JourneyStop>? journeyPath(RouteResult route, Place from, Place to, {Place? via, GtfsFeed? feed}) {
  if (route.legs.isEmpty) return null;
  final stops = [JourneyStop(from.name, coordinates(from), StopKind.start, route.leaveAt)];
  for (final leg in route.legs) {
    if (leg.isWalk) continue;
    if (leg.isBreak) {
      if (via == null || via.id != leg.viaPlaceId || leg.departAt == null) return null;
      stops.add(JourneyStop(via.name, coordinates(via), StopKind.pause, leg.departAt!, leg: leg));
      continue;
    }
    final points = _resolve(route, leg, feed);
    if (points == null || leg.departAt == null || leg.arriveAt == null) return null;
    final ride = leg.ride!;
    stops.add(JourneyStop(leg.from, points.first, StopKind.board, leg.departAt!, leg: leg, index: ride.board));
    for (final (i, call) in ride.calls.indexed) {
      stops.add(JourneyStop(call.name, points[i + 1], StopKind.pass, call.at, leg: leg, index: ride.board + i + 1));
    }
    stops.add(JourneyStop(leg.to, points.last, StopKind.exit, leg.arriveAt!, leg: leg, index: ride.alight));
  }
  stops.add(JourneyStop(to.name, coordinates(to), StopKind.destination, route.arriveAt));
  return stops;
}

enum AlignmentStatus { manual, weak, nearby, between, uncertain, away, arrived }

/// Compare actual foreground fixes with consecutive stop pairs. The feed has
/// no street geometry. Long gaps have a wider uncertainty band. Never advance
/// on the clock, a stale fix, an ambiguous crossing, or a transient outlier.
class JourneyProgress {
  JourneyProgress(this.stops);
  final List<JourneyStop> stops;
  int _current = 0;
  int get current => _current;
  int get target => math.min(_current + 1, stops.length - 1);
  bool get finished => _current == stops.length - 1;
  AlignmentStatus status = AlignmentStatus.manual;
  LocationFix? fix;
  DateTime? _suspect;
  double? distanceToPath;
  bool get waitingForBreak => stops[_current].kind == StopKind.pause && !_breakDone;
  bool _breakDone = false;
  bool get remainingBreak => waitingForBreak || stops.skip(_current + 1).any((s) => s.kind == StopKind.pause);

  void select(int index) {
    if (index < 0 || index >= stops.length) return;
    _current = index;
    _breakDone = false;
    _suspect = null;
    status = AlignmentStatus.manual;
  }

  void continueAfterBreak() {
    if (waitingForBreak) _breakDone = true;
  }

  void clearFix() {
    fix = null;
    _suspect = null;
    status = AlignmentStatus.manual;
    distanceToPath = null;
  }

  static bool fresh(LocationFix fix, DateTime now) =>
      validCoordinates(fix.lat, fix.lng) &&
      fix.accuracy.isFinite &&
      fix.accuracy >= 0 &&
      !fix.at.isAfter(now.add(const Duration(seconds: 5))) &&
      now.difference(fix.at) < const Duration(seconds: 45);

  void observe(LocationFix position, DateTime now) {
    if (!fresh(position, now) || (fix != null && !position.at.isAfter(fix!.at))) return;
    if (fix != null && !fresh(fix!, now)) clearFix();
    fix = position;
    distanceToPath = null;
    if (position.accuracy > 100) {
      _suspect = null;
      status = AlignmentStatus.weak;
      return;
    }
    final p = (lat: position.lat, lng: position.lng);
    final radius = (position.accuracy + 25).clamp(45.0, 85.0);
    final close = <int>[];
    var minDistance = double.infinity;
    var plausible = false;
    // Include the current point, so a stationary rider cannot skip a loop
    // or a same-platform transfer on successive readings.
    for (var i = _current; i < stops.length; i++) {
      final b = stops[i].point;
      if (metres(b, p) <= radius) close.add(i);
      if (i == _current) {
        minDistance = metres(p, b);
        if (waitingForBreak) break;
        continue;
      }
      final a = stops[i - 1].point;
      final scale = longitudeScale((a.lat + b.lat) / 2);
      final dx = longitudeDelta(a.lng, b.lng) * scale, dy = (b.lat - a.lat) * 111200;
      final px = longitudeDelta(a.lng, p.lng) * scale, py = (p.lat - a.lat) * 111200;
      final squared = dx * dx + dy * dy;
      final t = squared == 0 ? 0.0 : ((px * dx + py * dy) / squared).clamp(0.0, 1.0);
      final distance = math.sqrt((px - t * dx) * (px - t * dx) + (py - t * dy) * (py - t * dy));
      minDistance = math.min(minDistance, distance);
      final allowance = math.max(180.0, math.sqrt(squared) * .30) + position.accuracy;
      if (distance <= allowance) plausible = true;
      if (stops[i].kind == StopKind.pause) break;
    }
    distanceToPath = minDistance;
    if (close.isNotEmpty) {
      _suspect = null;
      final first = close.first;
      // Adjacent duplicates (e.g. boarding at the origin) are safe to
      // progress one at a time. A later return to this stop is ambiguous.
      if (close.last - first > 1) {
        status = AlignmentStatus.uncertain;
        return;
      }
      if (first > _current) {
        _current = first;
        _breakDone = false;
      } else if (close.length == 2 && metres(stops[first].point, stops[first + 1].point) < 15) {
        _current++;
        _breakDone = false;
      }
      status = finished ? AlignmentStatus.arrived : AlignmentStatus.nearby;
      return;
    }
    if (plausible || minDistance <= 180 + position.accuracy) {
      _suspect = null;
      status = minDistance < 90 + position.accuracy ? AlignmentStatus.between : AlignmentStatus.uncertain;
      return;
    }
    _suspect ??= position.at;
    status = position.at.difference(_suspect!) >= const Duration(seconds: 5)
        ? AlignmentStatus.away
        : AlignmentStatus.uncertain;
  }
}
