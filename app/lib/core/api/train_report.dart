import '../geo/walk_links.dart' show Point;

/// A single precisely identified suburban service. Times are instants.
/// serviceDate is the YYYY-MM-DD departure day at the train's origin in IST.
class TrainQuery {
  const TrainQuery({
    required this.number,
    required this.serviceDate,
    required this.origin,
    required this.terminus,
    required this.board,
    required this.alight,
    required this.departAt,
    required this.arriveAt,
    this.continuesAt,
    this.coveredEndArrival,
    this.originDeparture,
    this.startsBeforeFeed = false,
  });
  final String number, serviceDate, origin, terminus, board, alight;
  final DateTime departAt, arriveAt;

  /// At some feed boundaries the last covered station has an onward
  /// departure. This is evidence of a partial timetable, not a new terminus.
  final DateTime? continuesAt;
  final DateTime? coveredEndArrival, originDeparture;
  final bool startsBeforeFeed;
}

enum TrainState { running, notStarted, ended, cancelled, partial, diverted, atStation }

enum TrainProblem implements Exception { offline, denied, limited, unavailable, mismatch, invalid, stale, unconfigured }

/// Transient passenger information. Never persist this in a plan or its cache.
/// A train-wide delay is independent of stop-specific forecasts.
class TrainReport {
  const TrainReport({
    required this.state,
    required this.observedAt,
    required this.fetchedAt,
    this.oldestPredictionAt,
    this.currentStation,
    this.delayMinutes,
    this.boardPlatform,
    this.alightPlatform,
    this.expectedDeparture,
    this.expectedArrival,
    this.position,
    this.boardPassed = false,
    this.alightPassed = false,
  });
  final TrainState state;
  final DateTime observedAt, fetchedAt;
  final DateTime? oldestPredictionAt;
  final String? currentStation, boardPlatform, alightPlatform;
  final int? delayMinutes;
  final DateTime? expectedDeparture, expectedArrival;
  final Point? position;
  final bool boardPassed, alightPassed;

  DateTime get expiresAt {
    final prediction = oldestPredictionAt;
    final oldest = prediction != null && prediction.isBefore(observedAt) ? prediction : observedAt;
    return oldest.add(const Duration(seconds: 90));
  }

  bool freshAt(DateTime now) => now.isBefore(expiresAt) && !observedAt.isAfter(now.add(const Duration(seconds: 5)));
}

abstract interface class TrainClient {
  Future<TrainReport> check(TrainQuery query);
}
