import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import 'gtfs_client.dart' show validFeedUrl;
import 'train_report.dart';

typedef _Json = Map<String, dynamic>;

/// Client of Kal Route's own normalized v1 service, not the NTES passenger
/// website or station equipment. See research/kolkata/ntes-access.md.
/// The operator must authorize the backend. No railway key belongs here.
class NtesClient implements TrainClient {
  NtesClient() : _http = http.Client(), _clock = DateTime.now, _url = _gateway, _timeout = const Duration(seconds: 8);

  @visibleForTesting
  NtesClient.forTest(
    this._http,
    this._clock, {
    this._url = 'https://example.invalid/ntes',
    this._timeout = const Duration(seconds: 1),
  });

  static const _gateway = String.fromEnvironment('NTES_GATEWAY');
  static bool get enabled => validFeedUrl(_gateway);
  static const _maxBytes = 256 * 1024;
  final http.Client _http;
  final DateTime Function() _clock;
  final Duration _timeout;
  final String _url;
  bool _closed = false;

  void close() {
    _closed = true;
    _http.close();
  }

  @override
  Future<TrainReport> check(TrainQuery query) async {
    if (_closed) throw TrainProblem.unavailable;
    if (!validFeedUrl(_url)) throw TrainProblem.unconfigured;
    final start = _validate(query, _clock().toUtc());
    final abort = Completer<void>();
    try {
      final request = http.AbortableRequest('POST', Uri.parse(_url), abortTrigger: abort.future)
        ..followRedirects = false
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode({'version': 1, 'number': query.number, 'date': query.serviceDate});
      final payload = await _fetch(request).timeout(_timeout);
      if (_closed) throw TrainProblem.unavailable;
      return _match(payload, query, start, _clock().toUtc());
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

  Future<_Json> _fetch(http.Request request) async {
    final response = await _http.send(request);
    if (response.statusCode != 200) {
      throw switch (response.statusCode) {
        400 => TrainProblem.invalid,
        401 || 403 => TrainProblem.denied,
        402 || 429 => TrainProblem.limited,
        409 || 422 => TrainProblem.mismatch,
        410 => TrainProblem.stale,
        _ => TrainProblem.unavailable,
      };
    }
    if ((response.contentLength ?? 0) > _maxBytes) throw TrainProblem.invalid;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > _maxBytes) throw TrainProblem.invalid;
      bytes.add(chunk);
    }
    final data = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (data is! _Json || data['version'] != 1 || data['source'] != 'NTES') throw TrainProblem.invalid;
    return data;
  }
}

final _code = RegExp(r'^[A-Z0-9]{1,8}$');
const _ist = Duration(hours: 5, minutes: 30);
const _horizon = Duration(days: 2);
const _skew = Duration(seconds: 5);
const _ttl = Duration(seconds: 90);

DateTime _validate(TrainQuery query, DateTime now) {
  if (query.startsBeforeFeed) throw TrainProblem.mismatch;
  final day = DateTime.tryParse('${query.serviceDate}T00:00:00Z');
  if (day == null ||
      day.toIso8601String().substring(0, 10) != query.serviceDate ||
      !RegExp(r'^\d{5}$').hasMatch(query.number) ||
      ![query.origin, query.terminus, query.board, query.alight].every(_code.hasMatch) ||
      query.board == query.alight) {
    throw TrainProblem.invalid;
  }
  final start = day.subtract(_ist);
  if (query.departAt.isBefore(start) ||
      !query.arriveAt.isAfter(query.departAt) ||
      !query.arriveAt.isBefore(start.add(_horizon))) {
    throw TrainProblem.invalid;
  }
  if (now.isBefore(start) || !now.isBefore(start.add(_horizon))) throw TrainProblem.unavailable;
  return start;
}

DateTime _instant(Object? raw) {
  if (raw is! int || raw <= 0 || raw > 8640000000000000) throw TrainProblem.invalid;
  return DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true);
}

TrainReport _match(_Json data, TrainQuery query, DateTime start, DateTime now) {
  final onward = query.continuesAt;
  final terminus = data['terminus'];
  if (data['number'] != query.number ||
      data['date'] != query.serviceDate ||
      data['origin'] != query.origin ||
      terminus is! String ||
      (onward == null && terminus != query.terminus) ||
      (onward != null && (terminus == query.terminus || query.originDeparture == null))) {
    throw TrainProblem.mismatch;
  }
  final observed = _instant(data['observedAt']);
  if (now.difference(observed) >= _ttl || observed.isAfter(now.add(_skew))) throw TrainProblem.stale;
  final state = TrainState.values.where((s) => s.name == data['state']).firstOrNull;
  if (state == null) throw TrainProblem.invalid;
  final calls = data['calls'];
  if (calls is! List || calls.length < 2 || calls.length > 512) throw TrainProblem.invalid;

  // Verify the original ordered calls even when the operation is disrupted.
  // A cancellation without independent schedule evidence cannot be matched.
  _Json? board, exit;
  String? current;
  var waiting = false, atStation = false, boundarySeen = false;
  final end = start.add(_horizon);
  var previous = start;
  for (final (index, call) in calls.indexed) {
    if (call is! _Json) throw TrainProblem.invalid;
    final station = call['station'];
    if (station is! String || !_code.hasMatch(station)) throw TrainProblem.invalid;
    final first = index == 0, last = index == calls.length - 1;
    if ((first && station != query.origin) || (last && station != terminus)) throw TrainProblem.mismatch;
    final arrival = first ? start : _instant(call['scheduledArrival']);
    final departure = last ? arrival : _instant(call['scheduledDeparture']);
    if ((first && call['scheduledArrival'] != null) ||
        (last && call['scheduledDeparture'] != null) ||
        (first && query.originDeparture?.isAtSameMomentAs(departure) == false) ||
        (last && onward == null && query.coveredEndArrival?.isAtSameMomentAs(arrival) == false) ||
        (last && onward != null && !arrival.isAfter(onward)) ||
        arrival.isBefore(previous) ||
        departure.isBefore(arrival) ||
        (first && !departure.isBefore(start.add(const Duration(days: 1)))) ||
        !departure.isBefore(end)) {
      throw TrainProblem.mismatch;
    }
    previous = departure;
    if (station == query.board) {
      if (last || board != null || !departure.isAtSameMomentAs(query.departAt)) throw TrainProblem.mismatch;
      board = call;
    }
    if (station == query.alight) {
      if (first || board == null || exit != null || !arrival.isAtSameMomentAs(query.arriveAt)) {
        throw TrainProblem.mismatch;
      }
      exit = call;
    }
    // The feed can stop at an intermediate station (e.g. Panskura).
    // Require both boundary events after the selected journey and an
    // independently confirmed final call before using a through service.
    if (onward != null && station == query.terminus) {
      if (first ||
          last ||
          boundarySeen ||
          exit == null ||
          query.coveredEndArrival?.isAtSameMomentAs(arrival) != true ||
          !onward.isAfter(arrival) ||
          !onward.isAtSameMomentAs(departure)) {
        throw TrainProblem.mismatch;
      }
      boundarySeen = true;
    }
    switch (call['progress']) {
      case 'departed':
      case 'arrived':
        if (waiting) throw TrainProblem.invalid;
        current = station;
        atStation = call['progress'] == 'arrived';
        waiting = atStation;
      case 'pending':
        waiting = true;
      case 'skipped':
        break;
      default:
        throw TrainProblem.invalid;
    }
  }
  if (board == null || exit == null || (onward != null && !boundarySeen)) throw TrainProblem.mismatch;
  TrainReport disruption(TrainState kind) => TrainReport(state: kind, observedAt: observed, fetchedAt: now);
  if (state == TrainState.cancelled || state == TrainState.diverted || state == TrainState.partial) {
    return disruption(state);
  }
  if (board['progress'] == 'skipped' || exit['progress'] == 'skipped') return disruption(TrainState.partial);
  final finished = calls.last['progress'] == 'arrived' || calls.last['progress'] == 'departed';
  if (state == TrainState.ended) {
    if (!finished) throw TrainProblem.invalid;
    return TrainReport(state: state, observedAt: observed, fetchedAt: now, boardPassed: true, alightPassed: true);
  }
  final active = state != TrainState.notStarted;
  if (active != (current != null) ||
      (active && (observed.isBefore(start) || finished)) ||
      atStation != (state == TrainState.atStation)) {
    throw TrainProblem.invalid;
  }
  final delay = data['delayMinutes'];
  if (delay != null && (!active || delay is! int || delay.abs() > 1440)) throw TrainProblem.invalid;

  DateTime? oldest;
  final boardPassed = board['progress'] == 'departed';
  final alightPassed = exit['progress'] != 'pending';

  // A fresh train status does not vouch for a stale forecast or platform.
  ({DateTime? time, String? platform}) hints(_Json call, bool passed, bool boarding) {
    const empty = (time: null, platform: null);
    if (passed || call['updatedAt'] == null) return empty;
    final updated = _instant(call['updatedAt']);
    if (now.difference(updated) >= _ttl || updated.isAfter(now.add(_skew)) || updated.isAfter(observed.add(_skew))) {
      return empty;
    }
    final rawPlatform = call['platform'];
    final platform = rawPlatform is String && RegExp(r'^[1-9]\d?[A-Z]?$').hasMatch(rawPlatform) ? rawPlatform : null;
    final forecast = call[boarding ? 'expectedDeparture' : 'expectedArrival'];
    DateTime? time;
    if (active && forecast != null) {
      final t = _instant(forecast);
      if (t.isAfter(now) &&
          t.isAfter(observed) &&
          t.isBefore(end) &&
          !t.isAtSameMomentAs(boarding ? query.departAt : query.arriveAt)) {
        time = t;
      }
    }
    if ((time != null || platform != null) && (oldest == null || updated.isBefore(oldest!))) oldest = updated;
    return (time: time, platform: platform);
  }

  final from = hints(board, boardPassed, true), to = hints(exit, alightPassed, false);
  if (from.time != null && to.time != null && !to.time!.isAfter(from.time!)) throw TrainProblem.invalid;
  return TrainReport(
    state: state,
    observedAt: observed,
    fetchedAt: now,
    oldestPredictionAt: oldest,
    currentStation: current,
    delayMinutes: delay as int?,
    boardPassed: boardPassed,
    alightPassed: alightPassed,
    expectedDeparture: from.time,
    expectedArrival: to.time,
    boardPlatform: from.platform,
    alightPlatform: to.platform,
  );
}
