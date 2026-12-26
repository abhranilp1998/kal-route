import 'dart:convert';

import '../../../core/geo/coordinates.dart';
import '../../../core/geo/walk_links.dart' show Point;

/// Stable timetable identifiers and stop times, persisted without short-lived
/// GPS observations. Old caches have no service identity and never match live data.
class ScheduledRide {
  const ScheduledRide({
    required this.tripId,
    required this.serviceDate,
    required this.startTime,
    required this.board,
    required this.alight,
    required this.estimated,
    required this.calls,
    this.stopPoints = const [],
  });
  final String tripId;
  final int serviceDate, startTime, board, alight;
  final bool estimated;
  final List<({String name, DateTime at})> calls;
  // Public stop positions, including boarding and alighting. This is not
  // the rider's GPS history. Older snapshots can be resolved by trip ID.
  final List<Point> stopPoints;

  Map<String, dynamic> toJson() => {
    'tripId': tripId,
    'serviceDate': serviceDate,
    'startTime': startTime,
    'board': board,
    'alight': alight,
    'estimated': estimated,
    if (stopPoints.isNotEmpty)
      'points': [
        for (final p in stopPoints) [p.lat, p.lng],
      ],
    'calls': [
      for (final call in calls) [call.name, call.at.toUtc().toIso8601String()],
    ],
  };

  factory ScheduledRide.fromJson(Map<String, dynamic> j) => ScheduledRide(
    tripId: j['tripId'] as String,
    serviceDate: j['serviceDate'] as int,
    startTime: j['startTime'] as int,
    board: j['board'] as int,
    alight: j['alight'] as int,
    estimated: j['estimated'] as bool,
    stopPoints: _points(j['points']),
    calls: [for (final c in j['calls'] as List) (name: c[0] as String, at: DateTime.parse(c[1] as String).toLocal())],
  );

  static List<Point> _points(Object? raw) {
    if (raw is! List) return const [];
    final points = <Point>[];
    for (final item in raw) {
      if (item case [num lat, num lng]) {
        if (!validCoordinates(lat.toDouble(), lng.toDouble())) return const [];
        points.add((lat: lat.toDouble(), lng: lng.toDouble()));
      } else {
        return const [];
      }
    }
    return points;
  }
}

/// One leg of a route: WALK, METRO, BUS, AUTO, FERRY, TRAM, TRAIN, OTHER.
class RouteLeg {
  const RouteLeg(
    this.mode,
    this.line,
    this.from,
    this.to,
    this.minutes,
    this.fareInr, {
    this.stops,
    this.headsign,
    this.departAt,
    this.arriveAt,
    this.ride,
    this.viaPlaceId,
  });

  final String mode;
  final String? line; // "Blue Line", "S-12"
  final String from;
  final String to;
  final int minutes;
  final int? fareInr;
  final int? stops;
  final String? headsign;
  final DateTime? departAt, arriveAt;
  final ScheduledRide? ride;

  /// A saved stop's identity survives two different pins having the same name.
  final int? viaPlaceId;

  bool get isWalk => mode == 'WALK';

  /// For a planned stop, minutes is the requested minimum. The interval
  /// between departAt and arriveAt can be longer due to the timetable.
  bool get isBreak => mode == 'BREAK';
  bool get isTransit => !isWalk && !isBreak;

  Map<String, dynamic> toJson() => {
    'mode': mode,
    'line': line,
    'from': from,
    'to': to,
    'minutes': minutes,
    'fareInr': fareInr,
    'stops': stops,
    'headsign': headsign,
    'departAt': departAt?.toIso8601String(),
    'arriveAt': arriveAt?.toIso8601String(),
    if (ride != null) 'ride': ride!.toJson(),
    if (viaPlaceId != null) 'viaPlaceId': viaPlaceId,
  };

  factory RouteLeg.fromJson(Map<String, dynamic> j) => RouteLeg(
    j['mode'] as String,
    j['line'] as String?,
    j['from'] as String,
    j['to'] as String,
    j['minutes'] as int,
    j['fareInr'] as int?,
    stops: j['stops'] as int?,
    ride: j['ride'] == null ? null : ScheduledRide.fromJson(j['ride'] as Map<String, dynamic>),
    viaPlaceId: j['viaPlaceId'] as int?,
    headsign: j['headsign'] as String?,
    arriveAt: j['arriveAt'] == null ? null : DateTime.parse(j['arriveAt'] as String),
    departAt: j['departAt'] == null ? null : DateTime.parse(j['departAt'] as String),
  );
}

class RouteResult {
  RouteResult(this.legs, this.leaveAt, this.arriveAt, {this.totalFareInr, this.feedVersion, this.chosen = false});

  final List<RouteLeg> legs;
  final DateTime leaveAt, arriveAt;

  /// Google often returns a fare for the whole route but not per leg.
  final int? totalFareInr;
  final String? feedVersion;
  final bool chosen;
  String get variant => jsonEncode([
    for (final l in legs)
      if (!l.isWalk) [l.mode, l.line, l.from, l.to, if (l.mode == 'TRAIN' && l.ride != null) l.ride!.tripId],
  ]);
  RouteResult asChosen() =>
      RouteResult(legs, leaveAt, arriveAt, totalFareInr: totalFareInr, feedVersion: feedVersion, chosen: true);

  int? get knownFare => totalFareInr ?? (legs.any((l) => l.isTransit && l.fareInr == null) ? null : fare);
  String get fareLabel => knownFare == null ? 'Fare unknown' : '₹$knownFare';

  int get totalMinutes => (arriveAt.difference(leaveAt).inSeconds / 60).ceil();
  int get fare => totalFareInr ?? legs.fold(0, (s, l) => s + (l.fareInr ?? 0));
  int get walkMinutes => legs.where((l) => l.isWalk).fold(0, (s, l) => s + l.minutes);
  int get transitLegs => legs.where((l) => l.isTransit).length;

  /// True when Google found no transit at all (only walking), e.g. patchy
  /// Kolkata bus coverage. The UI then suggests an auto or cab instead.
  bool get walkOnly => legs.isNotEmpty && legs.every((l) => !l.isTransit);

  String toJson() => jsonEncode({
    'legs': legs.map((l) => l.toJson()).toList(),
    'leaveAt': leaveAt.toIso8601String(),
    'arriveAt': arriveAt.toIso8601String(),
    'totalFareInr': totalFareInr,
    'feedVersion': feedVersion,
    if (chosen) 'chosen': true,
  });

  factory RouteResult.fromJson(String s) {
    final j = jsonDecode(s) as Map<String, dynamic>;
    return RouteResult(
      (j['legs'] as List).map((l) => RouteLeg.fromJson(l as Map<String, dynamic>)).toList(),
      DateTime.parse(j['leaveAt'] as String),
      DateTime.parse(j['arriveAt'] as String),
      totalFareInr: j['totalFareInr'] as int?,
      feedVersion: j['feedVersion'] as String?,
      chosen: j['chosen'] == true,
    );
  }
}
