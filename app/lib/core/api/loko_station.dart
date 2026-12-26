part of 'loko_client.dart';

// The board covers the next three hours, including services now delayed.
// Outside a complete mapped run the train endpoint has stronger identity checks.
bool canCheckStation(TrainQuery query, DateTime now) =>
    query.continuesAt == null &&
    !query.startsBeforeFeed &&
    query.departAt.difference(now).abs() <= const Duration(hours: 3);

enum StationState { due, arrived, departed, cancelled, diverted, partial }

/// Never echo unchecked provider text into the app.
enum BoardMismatch implements Exception { station, duplicate, call, endpoints, train, date, departure, noObservation }

/// Only the selected call survives parsing. This is a second view from Loko,
/// never an independent confirmation or a route-planning prediction.
class StationCall {
  const StationCall._(this.state, this.observedAt, this.fetchedAt, this.platform, this.expectedDeparture);
  final StationState state;
  final DateTime observedAt, fetchedAt;
  final String? platform;
  final DateTime? expectedDeparture;

  DateTime get expiresAt => observedAt.add(const Duration(seconds: 90));
  bool freshAt(DateTime now) => now.isBefore(expiresAt) && !observedAt.isAfter(now.add(const Duration(seconds: 5)));

  bool conflictsWith(TrainReport? train, DateTime now) {
    if (train == null || !train.freshAt(now) || !freshAt(now)) return false;
    final disruption = switch (train.state) {
      TrainState.cancelled => StationState.cancelled,
      TrainState.diverted => StationState.diverted,
      TrainState.partial => StationState.partial,
      _ => null,
    };
    if (disruption != null) return state != disruption;
    if (state == StationState.cancelled || state == StationState.diverted || state == StationState.partial) return true;
    if (state == StationState.departed || train.state == TrainState.ended || train.boardPassed) {
      return (state == StationState.departed) != (train.state == TrainState.ended || train.boardPassed);
    }
    return (train.boardPlatform != null && platform != null && train.boardPlatform != platform) ||
        (train.expectedDeparture != null && expectedDeparture != null && train.expectedDeparture != expectedDeparture);
  }
}

StationCall _stationCall(TrainQuery query, _Answer answer) {
  final station = answer.data['station'];
  final trains = answer.data['trains'];
  if (station is! _Json || trains is! List) throw TrainProblem.invalid;
  if (station['code'] != query.board) throw BoardMismatch.station;
  // A board spanning midnight can repeat the same number. Resolve each
  // listing against this exact timetable call before checking for ambiguity.
  StationCall? match;
  BoardMismatch? mismatch;
  TrainProblem? problem;
  for (final row in trains.whereType<_Json>()) {
    if (row['number']?.toString() != query.number) continue;
    final StationCall candidate;
    try {
      candidate = _stationRow(query, row, answer.fetched);
    } on BoardMismatch catch (e) {
      mismatch ??= e;
      continue;
    } on TrainProblem catch (e) {
      if (problem == null || e == TrainProblem.stale) problem = e;
      continue;
    }
    if (match != null &&
        (candidate.state != match.state ||
            candidate.platform != match.platform ||
            candidate.expectedDeparture != match.expectedDeparture)) {
      throw BoardMismatch.duplicate;
    }
    if (match == null || candidate.observedAt.isAfter(match.observedAt)) match = candidate;
  }
  if (match != null) return match;
  throw problem ?? mismatch ?? TrainProblem.unavailable;
}

StationCall _stationRow(TrainQuery query, _Json row, DateTime fetched) {
  final stop = row['from_stop'];
  final live = row['live_data'];
  if (live == null || (live is _Json && live.isEmpty)) throw BoardMismatch.noObservation;
  if (live is! _Json) throw TrainProblem.invalid;
  if (stop is! _Json || stop['stn_code'] != query.board) throw BoardMismatch.call;
  if (row['from_code'] != query.origin || row['to_code'] != query.terminus) throw BoardMismatch.endpoints;
  if (live['train_no'] != null && live['train_no'].toString() != query.number) throw BoardMismatch.train;
  final originDate = _day(query.serviceDate);
  if (![
    'd MMM yyyy',
    'dd MMM yyyy',
    'dd-MM-yyyy',
    'yyyy-MM-dd',
  ].any((format) => DateFormat(format, 'en_US').format(originDate) == live['startDate'])) {
    throw BoardMismatch.date;
  }
  if (_observation(live['scheduled_departure']) != query.departAt) throw BoardMismatch.departure;
  final observed = _observation(live['last_update_isodate']);
  if (observed.isAfter(fetched.add(const Duration(seconds: 5))) ||
      fetched.difference(observed) >= const Duration(seconds: 90)) {
    throw TrainProblem.stale;
  }
  if (['cancelled', 'diverted', 'departed', 'arrived'].any((flag) => live[flag] is! bool)) {
    throw TrainProblem.invalid;
  }
  final state = switch (live) {
    {'cancelled': true} => StationState.cancelled,
    {'partially_cancelled': true} => StationState.partial,
    {'diverted': true} => StationState.diverted,
    {'departed': true} => StationState.departed,
    {'arrived': true} => StationState.arrived,
    _ => StationState.due,
  };
  final boarding = state == StationState.arrived || state == StationState.due;
  final expected = boarding ? _stationDeparture(query, live, fetched) : null;
  // The static from_stop platform is never a platform observation.
  final platform = boarding && (expected != null || query.departAt.isAfter(fetched))
      ? _platform(live['platform'])
      : null;
  return StationCall._(state, observed, fetched, platform, expected);
}

DateTime? _stationDeparture(TrainQuery query, _Json live, DateTime fetched) {
  final match = RegExp(r'^(\d{1,2}):([0-5]\d)$').firstMatch(live['delay_in_departure']?.toString() ?? '');
  if (match == null) return null;
  final minutes = 60 * int.parse(match[1]!) + int.parse(match[2]!);
  // Placeholder zero delays and repeated timetable times are common.
  if (minutes == 0 || minutes > 360) return null;
  final prediction = query.departAt.add(Duration(minutes: minutes));
  final inIndia = prediction.toUtc().add(const Duration(hours: 5, minutes: 30));
  if (!prediction.isAfter(fetched) ||
      !['HH:mm, d MMM', 'HH:mm, dd MMM'].any((p) => DateFormat(p, 'en_US').format(inIndia) == live['actDep'])) {
    return null;
  }
  return prediction;
}
