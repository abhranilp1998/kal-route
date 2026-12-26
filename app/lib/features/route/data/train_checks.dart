import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/api/loko_client.dart';
import '../../../core/api/ntes_client.dart';
import '../../../core/api/railcore_client.dart';
import '../../../core/api/train_report.dart';
import 'local_rail.dart';
import 'route_result.dart';

final ntesProvider = Provider<TrainClient?>((ref) {
  if (!NtesClient.enabled) return null;
  final client = NtesClient();
  ref.onDispose(client.close);
  return client;
});

final lokoProvider = Provider<TrainClient>((ref) {
  final client = LokoClient();
  ref.onDispose(client.close);
  return client;
});
final railcoreProvider = Provider<TrainClient?>((ref) {
  if (!RailcoreClient.enabled) return null;
  final client = RailcoreClient();
  ref.onDispose(client.close);
  return client;
});
final stationCodesProvider = FutureProvider((ref) => RailStations.load());

enum RailSource { ntes, loko, railcore }

typedef CheckKey = ({
  String? version,
  String trip,
  int date,
  int start,
  int board,
  int alight,
  String from,
  String to,
  int? departure,
  int? arrival,
  RailSource source,
});

CheckKey checkKey(String? version, RouteLeg leg, RailSource source) {
  final ride = leg.ride!;
  return (
    version: version,
    trip: ride.tripId,
    date: ride.serviceDate,
    start: ride.startTime,
    board: ride.board,
    alight: ride.alight,
    from: leg.from,
    to: leg.to,
    departure: leg.departAt?.millisecondsSinceEpoch,
    arrival: leg.arriveAt?.millisecondsSinceEpoch,
    source: source,
  );
}

class CheckResult {
  const CheckResult({this.busy = false, this.report, this.error, this.history, this.fallbackReason, this.station});
  final bool busy;
  final TrainReport? report;
  final LastLokoObservation? history;
  final TrainProblem? error;

  /// The official check failed and this row came from a separate Loko check.
  final TrainProblem? fallbackReason;
  final StationCall? station;
  bool get stationOnly => !busy && report == null && error == null && history == null;
  bool conflicting(DateTime now) => station?.conflictsWith(report, now) == true;
  CheckResult withStation(StationCall? value) => CheckResult(
    busy: busy,
    report: report,
    error: error,
    history: history,
    fallbackReason: fallbackReason,
    station: value,
  );
  TrainReport? fresh(DateTime at) => report?.freshAt(at) == true ? report : null;
}

typedef Checks = Map<CheckKey, CheckResult>;
final trainChecksProvider = NotifierProvider<TrainChecks, Checks>(TrainChecks.new);

bool _sameRun(CheckKey a, CheckKey b) =>
    a.source == b.source && a.version == b.version && a.trip == b.trip && a.date == b.date && a.start == b.start;

/// A train-wide cancellation applies at every stop. Never carry a forecast,
/// platform hint or passed-stop flag from another segment.
CheckResult? resultFor(Checks checks, CheckKey key, DateTime now) {
  final exact = checks[key];
  final own = exact?.fresh(now);
  TrainReport? latest = own;
  TrainProblem? fallback = exact?.fallbackReason;
  for (final entry in checks.entries) {
    if (!_sameRun(entry.key, key)) continue;
    final report = entry.value.fresh(now);
    if (report == null) continue;
    // An apparent later Loko position must not supersede an official
    // cancellation, diversion or completed run while it is fresh.
    if (latest != null && fallback == null && entry.value.fallbackReason != null) continue;
    if (latest == null ||
        (fallback != null && entry.value.fallbackReason == null) ||
        report.observedAt.isAfter(latest.observedAt) ||
        (report.observedAt.isAtSameMomentAs(latest.observedAt) &&
            (report.state == TrainState.cancelled ||
                (report.state == TrainState.ended && latest.state != TrainState.cancelled)))) {
      latest = report;
      fallback = entry.value.fallbackReason;
    }
  }
  if (latest == null || latest == own) return exact;
  final official = key.source == RailSource.ntes && fallback == null;
  // An official running report for another section also supersedes a
  // contradictory fallback cancellation. Carry only train-wide information.
  if (latest.state == TrainState.cancelled ||
      latest.state == TrainState.ended ||
      (official &&
          (latest.state == TrainState.partial ||
              latest.state == TrainState.diverted ||
              (own != null && exact?.fallbackReason != null)))) {
    return CheckResult(
      busy: exact?.busy ?? false,
      station: exact?.station,
      error: exact?.error,
      fallbackReason: fallback,
      report: TrainReport(
        state: latest.state,
        observedAt: latest.observedAt,
        fetchedAt: latest.fetchedAt,
        oldestPredictionAt: latest.oldestPredictionAt,
        currentStation: latest.currentStation,
        delayMinutes: latest.delayMinutes,
      ),
    );
  }
  return exact;
}

/// Lookups are explicit. The only timers remove old results. Keeping the
/// exact leg key allows comparing alternatives without applying a delay to
/// the next train, or dropping a cancellation when switching tabs.
class TrainChecks extends Notifier<Checks> {
  final _timers = <CheckKey, Timer>{};
  final _stationTimers = <CheckKey, Timer>{};
  @override
  Checks build() {
    ref.onDispose(() {
      for (final timer in [..._timers.values, ..._stationTimers.values]) {
        timer.cancel();
      }
    });
    return {};
  }

  // Only compare the exact leg. The station check has its own expiry and
  // must never turn into a train forecast, including after changing tabs.
  void recordStation(CheckKey key, StationCall call) {
    final now = DateTime.now();
    if (!call.freshAt(now)) return;
    final current = state[key] ?? const CheckResult();
    if (current.station?.observedAt.isAfter(call.observedAt) == true) return;
    _stationTimers.remove(key)?.cancel();
    state = {...state, key: current.withStation(call)};
    _stationTimers[key] = Timer(call.expiresAt.difference(now), () {
      _stationTimers.remove(key);
      final result = state[key];
      if (result == null) return;
      if (result.stationOnly) {
        _remove(key);
      } else {
        state = {...state, key: result.withStation(null)};
      }
    });
  }

  void _replace(CheckKey key, CheckResult result) {
    state = {...state, key: result.withStation(state[key]?.station)};
  }

  Future<void> check(String? version, RouteLeg leg, RailSource source, {required bool Function() stillVisible}) async {
    if (trainNumber(leg) == null) return;
    final key = checkKey(version, leg, source);
    if (state[key]?.busy == true || dayRestriction(key.date, DateTime.now()) != null) return;
    final previous = state[key];
    final prior = previous?.fresh(DateTime.now());
    _timers.remove(key)?.cancel();
    // Do not keep an old report painted while a slow refresh is in flight.
    _replace(key, const CheckResult(busy: true));
    TrainReport? report;
    LastLokoObservation? history;
    TrainProblem? error;
    TrainProblem? fallback;
    try {
      final client = ref.read(directionsProvider);
      final provider = switch (source) {
        RailSource.ntes => ref.read(ntesProvider),
        RailSource.loko => ref.read(lokoProvider),
        RailSource.railcore => ref.read(railcoreProvider),
      };
      if (client is! GtfsClient || provider == null) throw TrainProblem.unconfigured;
      final stations = await ref.read(stationCodesProvider.future);
      final feed = await client.schedule();
      if (!ref.mounted) return;
      if (!stillVisible()) throw TrainProblem.unavailable;
      final query = stations.resolve(feed, version, leg);
      if (query.startsBeforeFeed) throw TrainProblem.mismatch;
      TrainReport result;
      try {
        result = await provider.check(query);
        if (source == RailSource.ntes && !result.freshAt(DateTime.now())) throw TrainProblem.stale;
      } on TrainProblem catch (problem) {
        if (source != RailSource.ntes || !ref.mounted || !stillVisible()) rethrow;
        final now = DateTime.now();
        final shared = resultFor(state, key, now);
        // Keep a current official report during transient outages. An
        // inconsistent official run needs review before another lookup.
        if (problem == TrainProblem.mismatch ||
            problem == TrainProblem.invalid ||
            (shared?.fresh(now) != null && shared?.fallbackReason == null) ||
            (prior?.freshAt(now) == true && previous?.fallbackReason == null)) {
          rethrow;
        }
        fallback = problem;
        result = await ref.read(lokoProvider).check(query);
      }
      if (!result.freshAt(DateTime.now())) {
        if (source == RailSource.loko || fallback != null) history = LastLokoObservation.from(result);
        throw TrainProblem.stale;
      }
      report = result;
    } catch (e) {
      if (e is LastLokoObservation && (source == RailSource.loko || fallback != null)) {
        history = e;
        error = TrainProblem.stale;
      } else {
        error = e is TrainProblem ? e : TrainProblem.offline;
      }
      if (error != TrainProblem.mismatch && error != TrainProblem.invalid && prior?.freshAt(DateTime.now()) == true) {
        report = prior;
        fallback = previous?.fallbackReason;
      }
    }
    if (!ref.mounted) return;
    if (report == null) {
      _unavailable(key, error!, history, fallback);
      return;
    }
    _replace(key, CheckResult(report: report, error: error, fallbackReason: fallback));
    final last = source == RailSource.loko || fallback != null ? LastLokoObservation.from(report) : null;
    _timers[key] = Timer(report.expiresAt.difference(DateTime.now()), () {
      _unavailable(key, TrainProblem.stale, last, fallback);
    });
  }

  void _unavailable(CheckKey key, TrainProblem error, LastLokoObservation? history, TrainProblem? fallback) {
    final now = DateTime.now();
    if (history != null && !history.visibleAt(now)) history = null;
    _replace(key, CheckResult(error: error, history: history, fallbackReason: fallback));
    _timers[key] = Timer(history?.discardAt.difference(now) ?? const Duration(minutes: 2), () => _remove(key));
  }

  void _remove(CheckKey key) {
    _timers.remove(key)?.cancel();
    if (_stationTimers.containsKey(key)) {
      _replace(key, const CheckResult());
      return;
    }
    state = {...state}..remove(key);
  }
}

/// Follow known station forecasts through walks and transfers. Do not project
/// a current train delay onto future stops. Evaluate providers independently.
String? trainWarning(RouteResult route, DateTime? arriveBy, Checks checks, RailSource source, DateTime now) {
  DateTime? ready = arriveBy == null ? null : route.leaveAt;
  bool usingForecast = false;
  for (final leg in route.legs) {
    if (leg.isBreak) {
      ready = ready?.add(Duration(minutes: leg.minutes));
      if (usingForecast && ready != null && leg.arriveAt != null && ready.isAfter(leg.arriveAt!)) {
        return 'The delay leaves less than ${leg.minutes} min at ${leg.from}.';
      }
      ready = leg.arriveAt ?? ready;
      usingForecast = false;
      continue;
    }
    if (leg.isWalk) {
      ready = ready?.add(Duration(minutes: leg.minutes));
      continue;
    }
    final number = trainNumber(leg);
    final check = number == null ? null : resultFor(checks, checkKey(route.feedVersion, leg, source), now);
    final report = check?.fresh(now);
    if (arriveBy != null && report == null && check?.error == TrainProblem.mismatch) {
      return 'Train $number could not be verified. Check the run in NTES before relying on it.';
    }
    if (report != null) {
      final issue = switch (report.state) {
        TrainState.cancelled => 'is cancelled.',
        TrainState.partial => 'is partially cancelled. Verify your section.',
        TrainState.diverted => 'is diverted. Verify your stops.',
        TrainState.ended => 'has finished its run.',
        _ when report.boardPassed => 'has left ${leg.from}.',
        _ => null,
      };
      if (issue != null) return 'Train $number $issue';
    }
    if (check?.conflicting(now) == true) {
      return 'Train $number · Reports disagree at ${leg.from}. Confirm the departure and platform in NTES or at the station.';
    }
    final departure = report?.expectedDeparture ?? leg.departAt;
    if ((usingForecast || report?.expectedDeparture != null) &&
        ready != null &&
        departure != null &&
        ready.isAfter(departure)) {
      return 'You may miss ${number ?? leg.line ?? leg.mode} at ${leg.from}.';
    }
    if (report?.expectedArrival != null && departure != null && !report!.expectedArrival!.isAfter(departure)) {
      return 'Check the updated times for train $number before boarding.';
    }
    if (report?.expectedDeparture != null &&
        report?.expectedArrival == null &&
        leg.arriveAt != null &&
        !report!.expectedDeparture!.isBefore(leg.arriveAt!)) {
      return 'The departure delay puts your arrival at risk.';
    }
    usingForecast = report?.expectedArrival != null;
    ready = report?.expectedArrival ?? leg.arriveAt;
  }
  if (usingForecast && arriveBy != null && ready != null && ready.isAfter(arriveBy)) {
    final late = (ready.difference(arriveBy).inSeconds / 60).ceil();
    return 'You may arrive $late min after your target.';
  }
  return null;
}

bool awaitingTrain(RouteResult route, Checks checks) => checks.entries.any(
  (e) =>
      e.value.busy &&
      route.legs.any(
        (leg) => trainNumber(leg) != null && _sameRun(e.key, checkKey(route.feedVersion, leg, e.key.source)),
      ),
);

bool trainRisk(RouteResult route, DateTime arriveBy, Checks checks, DateTime now) =>
    RailSource.values.any((s) => trainWarning(route, arriveBy, checks, s, now) != null);
