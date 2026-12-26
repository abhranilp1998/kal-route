import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/geo/location_service.dart';
import '../../route/data/local_rail.dart';
import 'nearby_stops.dart';

final nearbyPrefetchProvider = NotifierProvider<NearbyPrefetch, NearbySnapshot>(NearbyPrefetch.new);

/// Only public stop information, derived distances and the time and accuracy
/// of the fix live here. This type has no device coordinates or persistence.
class NearbySnapshot {
  const NearbySnapshot({this.busy = false, this.problem, this.at, this.accuracy, this.results, this.train});
  final bool busy;
  final String? problem;
  final DateTime? at;
  final double? accuracy;
  final List<NearbyStop>? results;
  final ScheduledDeparture? train;

  static const lifetime = LocationService.lifetime;
  bool fresh(DateTime now) => at != null && recent(at!, now);

  static bool recent(DateTime at, DateTime now) => LocationService.recent(at, now);
}

typedef ScheduledDeparture = ({String station, String distance, String number, String destination, DateTime at});

/// Same-day departure board at the closest rail station. Look on the prior
/// service day too for departures beyond 24:00. Never assign times to a
/// frequency estimate, a terminal arrival or a different stop of the same name.
ScheduledDeparture? nextNearbyTrain(GtfsFeed feed, List<NearbyStop> nearby, DateTime now) {
  final station = nearby.where((s) => s.lines.containsKey('TRAIN')).firstOrNull;
  if (station == null) return null;
  final stop = feed.stops.indexWhere((s) => s.id == station.stop.id);
  if (stop < 0) return null;
  final today = railDay(now);
  final until = now.add(const Duration(hours: 1));
  ScheduledDeparture? first;
  for (final trip in feed.trips) {
    if (trip.mode != 'TRAIN' || trip.frequencies.isNotEmpty || !RegExp(r'^rail_[0-9]{5}$').hasMatch(trip.id)) continue;
    final board = trip.stops.indexOf(stop);
    if (board < 0 || board == trip.stops.length - 1) continue;
    final day = today.subtract(Duration(days: trip.departures[board] ~/ 86400));
    if (railDate(day) < feed.startDate || railDate(day) > feed.endDate || !trip.calendar.runsOn(day)) continue;
    final run = LocalRun(feed, trip, day, board);
    final at = run.departure;
    if (!at.isAfter(now) || at.isAfter(until) || (first != null && !at.isBefore(first.at))) continue;
    first = (
      station: station.stop.name,
      distance: station.distanceLabel,
      number: trip.id.substring(5),
      destination: run.name(trip.stops.length - 1),
      at: at,
    );
  }
  return first;
}

/// One foreground fix per request. Timers only expire local information.
/// Neither location reads nor train-status requests run on a timer.
class NearbyPrefetch extends Notifier<NearbySnapshot> {
  int _generation = 0;
  Timer? _expiry, _departure;

  @override
  NearbySnapshot build() {
    final enabled = ref.watch(prefsProvider.select((p) => p.prefetchNearby));
    if (enabled) {
      final lifecycle = AppLifecycleListener(onHide: clear, onDetach: clear);
      ref.onDispose(lifecycle.dispose);
    }
    ref.onDispose(_cancel);
    return const NearbySnapshot();
  }

  void _cancel() {
    _generation++;
    _expiry?.cancel();
    _departure?.cancel();
  }

  void clear() {
    _cancel();
    state = const NearbySnapshot();
  }

  Future<void> refresh({required bool prompt}) async {
    if (!ref.read(prefsProvider).prefetchNearby ||
        state.busy ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (!prompt && state.fresh(DateTime.now())) return;
    final client = ref.read(directionsProvider);
    if (client is! GtfsClient) return;
    _cancel();
    final request = _generation;
    bool active() => ref.mounted && request == _generation && ref.read(prefsProvider).prefetchNearby;
    state = const NearbySnapshot(busy: true);
    try {
      final fix = await LocationService.readFix(prompt: prompt, active: active).timeout(
        const Duration(seconds: 25),
        onTimeout: () => throw LocationUnavailable('Location timed out. Try again.'),
      );
      if (!active()) return;
      final feed = await client.schedule();
      if (!active()) return;
      final now = DateTime.now();
      if (!NearbySnapshot.recent(fix.at, now)) throw LocationUnavailable('Location expired. Try again.');
      final results = nearbyStops(feed, (lat: fix.lat, lng: fix.lng));
      final train = nextNearbyTrain(feed, results, now);
      final ready = NearbySnapshot(at: fix.at, accuracy: fix.accuracy, results: results);
      state = NearbySnapshot(at: ready.at, accuracy: ready.accuracy, results: results, train: train);
      if (train != null) {
        _departure = Timer(train.at.difference(now), () {
          if (active()) state = ready;
        });
      }
      _expiry = Timer(fix.at.add(NearbySnapshot.lifetime).difference(now), () {
        if (!active()) return;
        _cancel();
        state = const NearbySnapshot(problem: 'Location expired. Refresh to see nearby stops.');
      });
    } catch (error) {
      if (active()) {
        _cancel();
        state = NearbySnapshot(problem: error is LocationUnavailable ? error.message : feedMessage(error));
      }
    }
  }
}
