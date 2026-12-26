import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'train_report.dart';

/// A same-origin client for tools/railcore_pilot.py. No vendor secrets,
/// polling, durable observations or configurable relay addresses.
class RailcoreClient implements TrainClient {
  RailcoreClient() : _http = http.Client(), _allowed = enabled, _now = DateTime.now;

  @visibleForTesting
  RailcoreClient.forTest(this._http, this._now) : _allowed = true;

  static const _origin = 'http://127.0.0.1:8776';
  static bool get enabled => kIsWeb && const bool.fromEnvironment('RAILCORE_PILOT') && Uri.base.origin == _origin;

  final http.Client _http;
  final bool _allowed;
  final DateTime Function() _now;

  void close() => _http.close();

  @override
  Future<TrainReport> check(TrainQuery query) async {
    if (!_allowed) throw TrainProblem.unconfigured;
    final service = {
      'number': query.number,
      'date': query.serviceDate,
      'origin': query.origin,
      'terminus': query.terminus,
      'board': query.board,
      'alight': query.alight,
      'departure': query.departAt.millisecondsSinceEpoch,
      'arrival': query.arriveAt.millisecondsSinceEpoch,
    };
    try {
      final request = http.Request('POST', Uri.parse('$_origin/pilot/train'))
        ..followRedirects = false
        ..headers.addAll({'content-type': 'application/json', 'x-kal-pilot': 'train'})
        ..body = jsonEncode(service);
      final data = await _fetch(request).timeout(const Duration(seconds: 15));
      final match = data['service'];
      if (match is! Map || !mapEquals(match, service)) throw TrainProblem.mismatch;
      return _report(data, _now());
    } on TrainProblem {
      rethrow;
    } on http.ClientException {
      throw TrainProblem.offline;
    } on TimeoutException {
      throw TrainProblem.offline;
    } catch (_) {
      throw TrainProblem.invalid;
    }
  }

  Future<Map<String, dynamic>> _fetch(http.Request request) async {
    final response = await _http.send(request);
    if (response.statusCode != 200) {
      throw switch (response.statusCode) {
        401 || 403 => TrainProblem.denied,
        402 || 429 => TrainProblem.limited,
        422 => TrainProblem.mismatch,
        410 => TrainProblem.stale,
        400 => TrainProblem.invalid,
        _ => TrainProblem.unavailable,
      };
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > 2048) throw TrainProblem.invalid;
      bytes.add(chunk);
    }
    return jsonDecode(utf8.decode(bytes.takeBytes())) as Map<String, dynamic>;
  }

  TrainReport _report(Map<String, dynamic> data, DateTime now) {
    DateTime time(String field) => DateTime.fromMillisecondsSinceEpoch(data[field] as int, isUtc: true);
    final state = TrainState.values.byName(data['state'] as String);
    final observed = time('observedAt');
    final fetched = time('fetchedAt');
    if (fetched.isAfter(now.add(const Duration(seconds: 5))) ||
        now.difference(fetched) >= const Duration(seconds: 90) ||
        observed.isAfter(fetched.add(const Duration(seconds: 5)))) {
      throw TrainProblem.stale;
    }
    final disrupted = {TrainState.cancelled, TrainState.partial, TrainState.diverted}.contains(state);
    String? text(String key, String pattern) {
      if (disrupted || data[key] == null) return null;
      final value = data[key] as String;
      if (!RegExp(pattern).hasMatch(value)) throw TrainProblem.invalid;
      return value;
    }

    final dep = disrupted || data['expectedDeparture'] == null ? null : time('expectedDeparture');
    final arr = disrupted || data['expectedArrival'] == null ? null : time('expectedArrival');
    final left = !disrupted && (data['boardPassed'] as bool);
    final reached = !disrupted && (data['alightPassed'] as bool);
    final delay = disrupted ? null : data['delayMinutes'] as int?;
    if ((dep != null && arr != null && arr.isBefore(dep)) ||
        (left && dep == null) ||
        (reached && (!left || arr == null)) ||
        (delay != null && (delay.abs() > 1440 || (dep == null && arr == null && data['currentStation'] == null)))) {
      throw TrainProblem.invalid;
    }
    final report = TrainReport(
      state: state,
      observedAt: observed,
      fetchedAt: fetched,
      currentStation: text('currentStation', r'^[A-Z0-9]{1,8}$'),
      delayMinutes: delay,
      boardPlatform: text('boardPlatform', r'^[1-9][0-9]?[A-Z]?$'),
      alightPlatform: text('alightPlatform', r'^[1-9][0-9]?[A-Z]?$'),
      expectedDeparture: dep,
      expectedArrival: arr,
      boardPassed: left,
      alightPassed: reached,
    );
    if (!report.freshAt(now)) throw TrainProblem.stale;
    return report;
  }
}
