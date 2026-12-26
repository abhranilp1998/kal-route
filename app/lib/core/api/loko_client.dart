import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../geo/coordinates.dart';
import 'train_report.dart';

part 'loko_station.dart';

typedef _Json = Map<String, dynamic>;
typedef _Run = (String, String);
typedef _Leg = (_Run, String, String, String, String, DateTime, DateTime, DateTime?, DateTime?, DateTime?);
typedef _Answer = ({_Json data, DateTime fetched});

/// A matched train can go several minutes between reports. This is a
/// failed live check with limited historical context, never a TrainReport.
class LastLokoObservation implements Exception {
  const LastLokoObservation._(this.at, this.fetchedAt, this.station, this.delayMinutes);
  final DateTime at, fetchedAt;
  final String station;
  final int? delayMinutes;

  static LastLokoObservation? from(TrainReport report) {
    final station = report.currentStation;
    if (report.state != TrainState.running || station == null) return null;
    return LastLokoObservation._(report.observedAt, report.fetchedAt, station, report.delayMinutes);
  }

  DateTime get discardAt => at.add(const Duration(minutes: 15));
  bool visibleAt(DateTime now) => !now.isBefore(at) && now.isBefore(discardAt);
}

/// Direct, rider-initiated checks only. No retries, jobs, keys or location.
/// https://loko.devh.in/docs/live-train-status
class LokoClient implements TrainClient {
  LokoClient({http.Client? httpClient, DateTime Function()? clock, this.timeout = const Duration(seconds: 10)})
    : _http = httpClient ?? http.Client(),
      _clock = clock ?? DateTime.now;

  final http.Client _http;
  final DateTime Function() _clock;
  final Duration timeout;
  final _pending = <_Run, Future<_Answer>>{};
  final _recent = <_Leg, TrainReport>{};
  final _requests = <DateTime>[];
  DateTime? _retryAt;
  bool _closed = false;

  void close() {
    _closed = true;
    _recent.clear();
    _http.close();
  }

  @override
  Future<TrainReport> check(TrainQuery query) async {
    if (_closed) throw TrainProblem.unavailable;
    final now = _clock().toUtc();
    final midnight = _validateRun(query, now);
    final run = (query.number, query.serviceDate);
    final leg = (
      run,
      query.origin,
      query.terminus,
      query.board,
      query.alight,
      query.departAt,
      query.arriveAt,
      query.continuesAt,
      query.coveredEndArrival,
      query.originDeparture,
    );
    _recent.removeWhere(
      (_, report) => !report.freshAt(now) || now.difference(report.fetchedAt) >= const Duration(minutes: 1),
    );
    final cached = _recent[leg];
    if (cached != null) return cached;

    // A request is per train, but stops and times must match each leg
    // independently. Only keep the small checked report in memory.
    final answer = await (_pending[run] ??= _fetch(run, now).whenComplete(() {
      _pending.remove(run);
    }));
    if (_closed) throw TrainProblem.unavailable;
    final report = _match(query, midnight, answer);
    final checkedAt = _clock().toUtc();
    if (!report.freshAt(checkedAt)) {
      final history = LastLokoObservation.from(report);
      if (history != null && history.visibleAt(checkedAt)) throw history;
      throw TrainProblem.stale;
    }
    return _recent[leg] = report;
  }

  Future<_Answer> _fetch(_Run run, DateTime now) =>
      _post('/api/v1/train/live/status', {'train_number': run.$1, 'date': run.$2}, now);

  /// A separate rider action. Never transmit GPS, saved places or a plan.
  Future<StationCall> checkStation(TrainQuery query) async {
    if (_closed) throw TrainProblem.unavailable;
    final now = _clock().toUtc();
    _validateRun(query, now);
    if (!canCheckStation(query, now)) throw TrainProblem.unavailable;
    final answer = await _post('/api/v1/station/live', {'station': query.board, 'hrs': 3}, now);
    if (_closed) throw TrainProblem.unavailable;
    return _stationCall(query, answer);
  }

  Future<_Answer> _post(String path, _Json payload, DateTime now) async {
    _requests.removeWhere((t) => now.difference(t) >= const Duration(seconds: 1));
    if (_requests.length >= 4 || (_retryAt != null && now.isBefore(_retryAt!))) {
      throw TrainProblem.limited;
    }
    _requests.add(now);
    final abort = Completer<void>();
    final request = http.AbortableRequest('POST', Uri.https('lokox.devh.in', path), abortTrigger: abort.future)
      ..followRedirects = false
      ..headers.addAll({
        'Content-Type': 'application/json',
        if (!kIsWeb) 'Origin': 'https://com.abhranil.commute_planner',
      })
      ..body = jsonEncode(payload);
    try {
      final data = await _read(request).timeout(timeout);
      return (data: data, fetched: _clock().toUtc());
    } on TrainProblem {
      rethrow;
    } on FormatException {
      throw TrainProblem.invalid;
    } on Exception {
      throw TrainProblem.offline;
    } finally {
      abort.complete();
    }
  }

  Future<_Json> _read(http.Request request) async {
    final response = await _http.send(request);
    if (response.statusCode == 429) {
      final seconds = int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
      _retryAt = _clock().toUtc().add(Duration(seconds: seconds.clamp(1, 3600)));
      throw TrainProblem.limited;
    }
    if (response.statusCode == 401 || response.statusCode == 403) throw TrainProblem.denied;
    if (response.statusCode != 200) throw TrainProblem.unavailable;
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (buffer.length + chunk.length > 8 * 1024 * 1024) throw TrainProblem.invalid;
      buffer.add(chunk);
    }
    final body = utf8.decode(buffer.takeBytes()).trimLeft();
    if (body.startsWith('Have a nice day!')) throw TrainProblem.denied;
    final json = jsonDecode(body);
    if (json is! _Json) throw TrainProblem.invalid;
    return json;
  }
}

final _code = RegExp(r'^[A-Z0-9]{1,8}$');
const _overnight = Duration(days: 2);

DateTime _day(String value) {
  final day = DateTime.tryParse('${value}T00:00:00Z');
  // DateTime.parse normalizes out-of-range calendar fields.
  if (day == null || day.toIso8601String().substring(0, 10) != value) throw TrainProblem.invalid;
  return day;
}

DateTime _validateRun(TrainQuery query, DateTime now) {
  // An incoming train may have started on the prior day outside the feed.
  if (query.startsBeforeFeed) throw TrainProblem.mismatch;
  final midnight = _day(query.serviceDate).subtract(const Duration(hours: 5, minutes: 30));
  if (!RegExp(r'^[0-9]{5}$').hasMatch(query.number) ||
      ![query.origin, query.terminus, query.board, query.alight].every(_code.hasMatch) ||
      query.board == query.alight ||
      query.departAt.isBefore(midnight) ||
      !query.arriveAt.isAfter(query.departAt) ||
      !query.arriveAt.isBefore(midnight.add(_overnight))) {
    throw TrainProblem.invalid;
  }
  if (now.isBefore(midnight) || !now.isBefore(midnight.add(_overnight))) throw TrainProblem.unavailable;
  return midnight;
}

final _zoned = RegExp(
  r'^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d{1,9})?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
);

DateTime _observation(Object? value) {
  if (value is! String || !_zoned.hasMatch(value)) throw TrainProblem.invalid;
  _day(value.substring(0, 10));
  return DateTime.parse(value);
}

TrainReport _match(TrainQuery query, DateTime midnight, _Answer answer) {
  final data = answer.data;
  final date = query.serviceDate.split('-').reversed.join('-');
  final echoed = data['train_number']?.toString();
  if (data['start_date'] != date ||
      (echoed != null && echoed != query.number) ||
      (data['source_station'] != null && data['source_station'] != query.origin) ||
      (query.continuesAt == null &&
          data['destination_station'] != null &&
          data['destination_station'] != query.terminus)) {
    throw TrainProblem.mismatch;
  }
  final observed = _observation(data['lastUpdateIsoDate']);
  if (observed.isAfter(answer.fetched.add(const Duration(seconds: 5)))) throw TrainProblem.stale;
  final status = data['running_status'];
  if (data.containsKey('running status') && data['running status'] != status) throw TrainProblem.invalid;
  var state = switch (status) {
    'running' => TrainState.running,
    'not_started' => TrainState.notStarted,
    'end' => TrainState.ended,
    'cancelled' => TrainState.cancelled,
    _ => throw TrainProblem.invalid,
  };
  if (state == TrainState.running && (observed.isBefore(midnight) || !observed.isBefore(midnight.add(_overnight)))) {
    throw TrainProblem.mismatch;
  }
  if (state != TrainState.cancelled) {
    if (data['cancelled'] == true) throw TrainProblem.invalid;
    if (data['partially_cancelled'] == true || data['cancelled_from'] != null || data['cancelled_to'] != null) {
      state = TrainState.partial;
    } else if (data['diverted'] == true) {
      state = TrainState.diverted;
    }
  }
  final rows = data['days_schedule'];
  // A cancelled train may have no calls. In that case require an explicit
  // number and both endpoints instead of matching just the origin day.
  if (state == TrainState.cancelled &&
      query.continuesAt == null &&
      (rows == null || (rows is List && rows.isEmpty)) &&
      echoed == query.number &&
      data['source_station'] == query.origin &&
      data['destination_station'] == query.terminus) {
    return TrainReport(state: state, observedAt: observed, fetchedAt: answer.fetched);
  }
  final (board, alight, station) = _stops(rows, query, midnight, data);
  if (state == TrainState.cancelled || state == TrainState.partial || state == TrainState.diverted) {
    return TrainReport(state: state, observedAt: observed, fetchedAt: answer.fetched);
  }

  final running = state == TrainState.running;
  final alightPassed = state == TrainState.ended || alight['departed'] == true;
  final boardPassed = alightPassed || board['departed'] == true;
  if ((state == TrainState.notStarted && boardPassed) || (running && alightPassed && board['departed'] == false)) {
    throw TrainProblem.invalid;
  }
  final lat = data['lat'], lng = data['lng'];
  final delay = data['delay'];
  // A whole-train delay is never promoted to an ETA at another stop.
  final eta = running && data['eta'] != false;
  final departure = !eta || boardPassed
      ? null
      : _expected(board, 'actual_departure_tm', observed, midnight, answer.fetched);
  final arrival = !eta || alightPassed
      ? null
      : _expected(alight, 'actual_arrival_tm', observed, midnight, answer.fetched);
  if (departure != null && arrival != null && !arrival.at.isAfter(departure.at)) throw TrainProblem.invalid;
  // Expire the whole card as soon as its oldest prediction expires.
  var oldest = observed;
  for (final prediction in [departure, arrival]) {
    if (prediction != null && prediction.updated.isBefore(oldest)) oldest = prediction.updated;
  }
  return TrainReport(
    state: state,
    observedAt: observed,
    oldestPredictionAt: oldest == observed ? null : oldest,
    fetchedAt: answer.fetched,
    currentStation: running ? station : null,
    position: running && lat is num && lng is num && validCoordinates(lat.toDouble(), lng.toDouble())
        ? (lat: lat.toDouble(), lng: lng.toDouble())
        : null,
    delayMinutes: running && delay is int && delay > -_overnight.inMinutes && delay < _overnight.inMinutes
        ? delay
        : null,
    boardPlatform: boardPassed ? null : _platform(board['platform']),
    alightPlatform: alightPassed ? null : _platform(alight['platform']),
    boardPassed: boardPassed,
    alightPassed: alightPassed,
    expectedDeparture: departure?.at,
    expectedArrival: arrival?.at,
  );
}

(_Json, _Json, String?) _stops(Object? rows, TrainQuery query, DateTime midnight, _Json data) {
  if (rows is! List || rows.isEmpty) throw TrainProblem.unavailable;
  _Json? board, alight;
  _Json? origin, boundary, end;
  String? first, last, station;
  for (final row in rows) {
    if (row is! _Json) throw TrainProblem.invalid;
    final code = row['station_code'];
    if (code is! String || !_code.hasMatch(code) || row['stops'] is! bool) throw TrainProblem.invalid;
    if (code == data['curStn']) station = code;
    if (row['stops'] == true) {
      first ??= code;
      origin ??= row;
      end = row;
      last = code;
      if (query.continuesAt != null && code == query.terminus) {
        if (boundary != null || (alight == null && code != query.alight)) throw TrainProblem.mismatch;
        boundary = row;
      }
    }
    if (code != query.board && code != query.alight) continue;
    if (row['stops'] != true) throw TrainProblem.mismatch;
    if (code == query.board) {
      if (board != null) throw TrainProblem.mismatch;
      board = row;
    } else {
      if (board == null || alight != null) throw TrainProblem.mismatch;
      alight = row;
    }
  }
  final departure = query.departAt.millisecondsSinceEpoch ~/ 1000;
  final arrival = query.arriveAt.millisecondsSinceEpoch ~/ 1000;
  // A clipped end is acceptable only if an independently identified through
  // service stops at the feed edge and agrees on both times there. Its true
  // destination must be the final stopping row, beyond that boundary.
  if (query.continuesAt case final DateTime onward) {
    final at = query.coveredEndArrival, from = query.originDeparture;
    final next = onward.millisecondsSinceEpoch ~/ 1000;
    final finalArrival = end?['sch_arrival_tm'];
    if (at == null ||
        from == null ||
        !onward.isAfter(at) ||
        query.arriveAt.isAfter(at) ||
        from.isAfter(query.departAt) ||
        from.isBefore(midnight) ||
        boundary == null ||
        last == query.terminus ||
        last == null ||
        data['source_station'] != first ||
        data['destination_station'] != last ||
        origin?['sch_departure_tm'] is! int ||
        boundary['sch_arrival_tm'] is! int ||
        boundary['sch_departure_tm'] is! int ||
        origin?['sch_departure_tm'] != from.millisecondsSinceEpoch ~/ 1000 ||
        boundary['sch_arrival_tm'] != at.millisecondsSinceEpoch ~/ 1000 ||
        boundary['sch_departure_tm'] != next ||
        finalArrival is! int ||
        finalArrival <= next ||
        finalArrival >= midnight.add(_overnight).millisecondsSinceEpoch ~/ 1000) {
      throw TrainProblem.mismatch;
    }
  }
  if (first != query.origin ||
      (query.continuesAt == null && last != query.terminus) ||
      board == null ||
      alight == null ||
      board['sch_departure_tm'] is! int ||
      alight['sch_arrival_tm'] is! int ||
      board['sch_departure_tm'] != departure ||
      alight['sch_arrival_tm'] != arrival) {
    throw TrainProblem.mismatch;
  }
  final previous = board['sch_arrival_tm'] ?? departure;
  final next = alight['sch_departure_tm'] ?? arrival;
  if (previous is! int ||
      next is! int ||
      previous > departure ||
      next < arrival ||
      previous < midnight.millisecondsSinceEpoch ~/ 1000 ||
      next >= midnight.add(_overnight).millisecondsSinceEpoch ~/ 1000) {
    throw TrainProblem.mismatch;
  }
  return (board, alight, station);
}

String? _platform(Object? value) {
  if (value is! String && value is! int) return null;
  final candidate = value.toString().trim().toUpperCase();
  // Suppress placeholders and alternative lists rather than guess.
  return RegExp(r'^[1-9]\d?[A-Z]?$').hasMatch(candidate) ? candidate : null;
}

({DateTime at, DateTime updated})? _expected(
  _Json row,
  String key,
  DateTime observed,
  DateTime midnight,
  DateTime fetched,
) {
  final seconds = row[key];
  // Loko can repeat the untouched timetable in the future actual-time
  // fields. Keep that value in the scheduled row, outside route warnings.
  if (seconds == row[key.replaceFirst('actual_', 'sch_')]) return null;
  if (seconds is! int ||
      seconds <= fetched.millisecondsSinceEpoch ~/ 1000 ||
      seconds <= observed.millisecondsSinceEpoch ~/ 1000 ||
      seconds >= midnight.add(_overnight).millisecondsSinceEpoch ~/ 1000) {
    return null;
  }
  final updated = row['updated_at'] == null ? observed : _observation(row['updated_at']);
  if (fetched.difference(updated) >= const Duration(seconds: 90) ||
      updated.isAfter(observed.add(const Duration(seconds: 5)))) {
    return null;
  }
  return (at: DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true), updated: updated);
}
