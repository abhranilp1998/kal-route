import 'dart:math' as math;

import '../../../core/api/directions_source.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/geo/walk_links.dart';
import '../../places/data/place.dart';
import '../../route/data/live_route.dart';
import '../../route/data/route_result.dart';

enum Priority {
  time('Shortest time'),
  walking('Least walking'),
  changes('Fewest changes'),
  road('Less road travel');

  const Priority(this.label);
  final String label;
}

typedef Visit = ({Place place, int minutes});

class CompareSettings {
  const CompareSettings({
    this.priority = Priority.time,
    this.walkLimit,
    this.changeLimit = 2,
    this.buffer = 5,
    this.roadPercent = 0,
    this.speed = 4.5,
  });

  final Priority priority;
  final int? walkLimit;
  final int buffer, changeLimit, roadPercent;
  final double speed;

  int walk(RouteResult r) => (r.walkMinutes * 4.5 / speed).ceil();
  int road(RouteResult r) => r.legs.where((l) => l.mode == 'BUS' || l.mode == 'AUTO').fold(0, (n, l) => n + l.minutes);

  // Extra time is a what-if allowance. Never shift a published departure,
  // or promise a connection based on an assumed vehicle speed.
  int extra(RouteResult r) => walk(r) - r.walkMinutes + (road(r) * roadPercent / 100).ceil();
  int rank(int walk, int transfers, int road) => switch (priority) {
    Priority.time => 0,
    Priority.walking => walk,
    Priority.changes => transfers,
    Priority.road => road,
  };
}

int changes(RouteResult route) => math.max(0, route.transitLegs - 1);

class CompareSection {
  const CompareSection(this.from, this.visit, this.deadline, this.options);
  final Place from;
  final Visit visit;
  final DateTime deadline;
  final List<RouteResult> options;
  RouteResult get best => options.first;
}

class Comparison {
  const Comparison(this.order, this.sections, this.settings, {this.problem});
  final List<Visit> order;
  final List<CompareSection> sections;
  final CompareSettings settings;
  final String? problem;

  // Include the final visit as well, so reordering a longer stop to the
  // end of the day never makes an outing appear artificially faster.
  int get visits => order.fold(0, (n, v) => n + v.minutes);
  int _sum(int Function(RouteResult) fn) => sections.fold(0, (n, s) => n + fn(s.best));
  int get walking => _sum(settings.walk);
  int get road => _sum(settings.road);
  int get transfers => _sum(changes);
  int get extra => _sum(settings.extra);
  int? get fare => sections.any((s) => s.best.knownFare == null) ? null : _sum((r) => r.knownFare!);
  DateTime get leave => sections.first.best.leaveAt.subtract(Duration(minutes: settings.buffer));
  DateTime get arrive => sections.last.best.arriveAt;
  DateTime get finish => arrive.add(Duration(minutes: order.last.minutes + extra));
  int get minutes => (finish.difference(leave).inSeconds / 60).ceil();
  int get rank => settings.rank(walking, transfers, road);
}

bool samePin(Place a, Place b) => metres((lat: a.lat, lng: a.lng), (lat: b.lat, lng: b.lng)) < 5;

Iterable<List<Visit>> _orders(List<Visit> items) sync* {
  if (items.isEmpty) {
    yield [];
    return;
  }
  for (var i = 0; i < items.length; i++) {
    for (final rest in _orders([...items]..removeAt(i))) {
      yield [items[i], ...rest];
    }
  }
}

/// Compare a bounded number of destinations without saving places, routes
/// or the rider's location. Each section uses the normal timetable router.
Future<List<Comparison>> compareTrips({
  required DirectionsSource source,
  required Place origin,
  required List<Visit> destinations,
  required bool together,
  required DateTime by,
  required CompareSettings settings,
  required DateTime Function() clock,
  bool Function()? cancelled,
  void Function(int done, int count)? progress,
}) async {
  final pins = [origin, ...destinations.map((v) => v.place)];
  if (destinations.isEmpty ||
      destinations.length > 3 ||
      destinations.any((v) => v.minutes < 0 || v.minutes > 180) ||
      settings.buffer < 0 ||
      settings.speed <= 0 ||
      settings.speed > 4.5 ||
      settings.roadPercent < 0) {
    throw ArgumentError('Invalid trip settings.');
  }
  for (var i = 1; i < pins.length; i++) {
    if (pins.take(i).any((a) => samePin(a, pins[i]))) throw ArgumentError('Duplicate stop.');
  }
  final orders = together
      ? _orders(destinations).toList()
      : [
          for (final v in destinations) [(place: v.place, minutes: 0)],
        ];
  GtfsRealtime? live;
  if (source is GtfsClient && source.realtimeUrl.isNotEmpty) live = await source.updates();
  final cache = <(Place, Place, DateTime), List<RouteResult>>{};
  Future<List<RouteResult>> options(Place from, Place to, DateTime deadline) async {
    final key = (from, to, deadline);
    if (cache[key] case final hits?) return hits;
    // Yield between searches on small phones. Retain a handful of choices,
    // not all of the hub's possible paths.
    await Future<void>.delayed(Duration.zero);
    if (cancelled?.call() == true) return [];
    final now = clock();
    final raw = await source.transitRoutes(
      fromLat: from.lat,
      fromLng: from.lng,
      toLat: to.lat,
      toLng: to.lng,
      arriveBy: deadline,
      fromName: from.name,
      toName: to.name,
    );
    final candidates = <(RouteResult, int, int)>[];
    for (final r in raw) {
      if (r.legs.isEmpty ||
          !r.arriveAt.isAfter(r.leaveAt) ||
          r.arriveAt.isAfter(deadline) ||
          !r.leaveAt.subtract(Duration(minutes: settings.buffer)).isAfter(now) ||
          changes(r) > settings.changeLimit ||
          settings.walk(r) > (settings.walkLimit ?? 999) ||
          disruption(r, live, deadline, now) != null) {
        continue;
      }
      candidates.add((
        r,
        settings.rank(settings.walk(r), changes(r), settings.road(r)),
        r.totalMinutes + settings.extra(r),
      ));
    }
    candidates.sort((a, b) {
      int c = a.$2.compareTo(b.$2);
      if (c == 0) c = a.$3.compareTo(b.$3);
      if (c == 0) c = changes(a.$1).compareTo(changes(b.$1));
      if (c == 0) c = a.$1.walkMinutes.compareTo(b.$1.walkMinutes);
      if (c == 0) c = b.$1.leaveAt.compareTo(a.$1.leaveAt);
      return c;
    });
    final distinct = <String>{};
    final routes = candidates.map((e) => e.$1);
    final keep = routes.where((r) => distinct.add(r.variant)).take(5).toList();
    if (keep.isNotEmpty) {
      // Always keep a low-walk choice, a simple route and the latest
      // feasible connection as well as the first five ranked options.
      final low = routes.reduce((a, b) => a.walkMinutes <= b.walkMinutes ? a : b);
      final simple = routes.reduce((a, b) => changes(a) <= changes(b) ? a : b);
      final latest = routes.reduce((a, b) => a.leaveAt.isBefore(b.leaveAt) ? b : a);
      for (final other in [low, simple, latest]) {
        if (!keep.contains(other) && (identical(latest, other) || distinct.add(other.variant))) keep.add(other);
      }
    }
    return cache[key] = keep;
  }

  final results = <Comparison>[];
  for (final order in orders) {
    final sections = <CompareSection>[];
    String? problem;
    // Work backwards from arrival. If the preferred onward service is
    // impossible to reach, try the latest boardable service instead.
    for (final fallback in [false, true]) {
      sections.clear();
      var deadline = by;
      problem = null;
      for (int i = order.length - 1; i >= 0; i--) {
        if (cancelled?.call() == true) return [];
        final from = i == 0 ? origin : order[i - 1].place;
        final choices = await options(from, order[i].place, deadline);
        if (choices.isEmpty) {
          problem = 'No match from ${from.name} to ${order[i].place.name}. Try a later arrival or relax the limits.';
          break;
        }
        var selected = choices;
        if (fallback && i > 0) {
          final latest = choices.reduce((a, b) => a.leaveAt.isBefore(b.leaveAt) ? b : a);
          selected = [latest, ...choices.where((r) => r != latest)];
        }
        sections.insert(0, CompareSection(from, order[i], deadline, selected));
        if (i > 0) deadline = selected.first.leaveAt.subtract(Duration(minutes: order[i - 1].minutes));
      }
      if (problem == null || sections.isEmpty) break;
    }
    if (cancelled?.call() == true) return [];
    if (problem == null && !sections.first.best.leaveAt.subtract(Duration(minutes: settings.buffer)).isAfter(clock())) {
      problem = 'Departure passed. Choose a later time.';
    }
    results.add(Comparison(order, problem == null ? sections : [], settings, problem: problem));
    progress?.call(results.length, orders.length);
  }
  if (together) {
    results.sort((a, b) {
      if (a.problem != null) return b.problem == null ? 1 : 0;
      if (b.problem != null) return -1;
      final rank = a.rank.compareTo(b.rank);
      return rank != 0 ? rank : a.minutes.compareTo(b.minutes);
    });
  }
  return results;
}

/// A walk between vehicles consumes part of the time to make a transfer.
String? tightTransfer(RouteResult route) {
  DateTime? ready;
  for (final leg in route.legs) {
    if (leg.isWalk) {
      ready = ready?.add(Duration(minutes: leg.minutes));
    } else if (leg.isTransit) {
      if (ready != null && leg.departAt != null && leg.mode == 'TRAIN') {
        final gap = leg.departAt!.difference(ready).inMinutes;
        if (gap < 5) {
          return 'Tight transfer at ${leg.from} · ${math.max(0, gap)} min to board after walking. Check the platform.';
        }
      }
      ready = leg.arriveAt;
    }
  }
  return null;
}
