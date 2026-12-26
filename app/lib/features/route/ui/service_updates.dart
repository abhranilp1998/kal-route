import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/utils/time_utils.dart';
import '../data/live_route.dart';
import '../data/local_rail.dart';
import '../data/route_result.dart';
import 'rider_links.dart';
import 'train_status.dart';

/// Scheduled time left to board after the requested stop and any access
/// walk. Spare time at the stop is part of this window, not an extra wait.
String? _shortConnection(RouteResult route) {
  DateTime? earliest;
  var walked = false;
  for (final leg in route.legs) {
    if (leg.isBreak) {
      earliest = leg.departAt?.add(Duration(minutes: leg.minutes));
      walked = false;
    } else if (earliest != null && leg.isWalk) {
      earliest = earliest.add(Duration(minutes: leg.minutes));
      walked = walked || leg.minutes > 0;
    } else if (earliest != null) {
      if (leg.mode != 'TRAIN' || leg.departAt == null || leg.ride?.estimated == true) return null;
      final gap = leg.departAt!.difference(earliest);
      if (gap >= const Duration(minutes: 5)) return null;
      final time = gap.inMinutes > 0 ? '${gap.inMinutes} min' : 'less than a minute';
      return 'Tight connection · The timetable leaves $time to board at ${leg.from} '
          'after your break${walked ? " and walk" : ""}. Check the platform before boarding.';
    }
  }
  return null;
}

/// Only visible transit journeys poll. Never write observations to the route
/// JSON or infer that a missing update means the service runs on time.
class ServiceUpdates extends ConsumerStatefulWidget {
  const ServiceUpdates({super.key, required this.route, required this.arriveBy});
  final RouteResult route;
  final DateTime arriveBy;
  @override
  ConsumerState<ServiceUpdates> createState() => _ServiceUpdatesState();
}

class _ServiceUpdatesState extends ConsumerState<ServiceUpdates> {
  Timer? _timer;
  Timer? _expiry;
  bool _busy = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _resume, onHide: _pause);
    _start();
  }

  @override
  void didUpdateWidget(ServiceUpdates oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route.leaveAt != widget.route.leaveAt || oldWidget.route.walkOnly != widget.route.walkOnly) {
      _pause();
      _start();
    }
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
    _expiry?.cancel();
  }

  void _resume() {
    if (!mounted) return;
    setState(() {});
    if (_timer == null) _start();
  }

  void _start() {
    final client = ref.read(directionsProvider);
    if (client is GtfsClient && client.realtimeUrl.isNotEmpty && !widget.route.walkOnly) {
      _timer = Timer.periodic(const Duration(seconds: 30), (_) => _poll());
      WidgetsBinding.instance.addPostFrameCallback((_) => _poll());
    }
  }

  Future<void> _poll() async {
    if (!mounted || _busy || ModalRoute.of(context)?.isCurrent == false) return;
    if (_timer == null) return;
    final client = ref.read(directionsProvider);
    if (client is! GtfsClient || client.realtimeUrl.isEmpty || widget.route.walkOnly) return;
    _busy = true;
    await client.updates();
    _busy = false;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pause();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(directionsProvider);
    final route = widget.route;
    if (client is! GtfsClient || route.walkOnly || route.feedVersion == null) return const SizedBox.shrink();
    final enabled = client.realtimeUrl.isNotEmpty;
    final hasTrain = route.legs.any((leg) => leg.mode == 'TRAIN');
    final live = enabled ? client.latest : null;
    final now = DateTime.now();
    final warning = disruption(route, live, widget.arriveBy, now);
    final lines = <Widget>[];
    final detail = <Widget>[_note('Timetable ${route.feedVersion} · Times shown in ${route.arriveAt.timeZoneName}')];
    DateTime? oldest = live?.timestamp;
    void observe(GtfsRealtimeStatus? status) {
      if (status != null && (oldest == null || status.observedAt.isBefore(oldest!))) oldest = status.observedAt;
    }

    var ready = route.leaveAt;
    for (final leg in route.legs) {
      if (leg.isBreak) {
        final start = leg.departAt ?? ready;
        final end = leg.arriveAt ?? start.add(Duration(minutes: leg.minutes));
        detail.add(
          _note(
            'Break at ${leg.from} · ${leg.minutes} min minimum · '
            '${fmtTime(start)}–${fmtTime(end)}${DateUtils.isSameDay(start, end) ? "" : " next day"}',
          ),
        );
        ready = end;
        continue;
      }
      if (leg.isWalk) {
        detail.add(
          _note(
            leg.from == leg.to
                ? 'Transfer at ${leg.from} · ${leg.minutes} min walk'
                : 'Walk ${leg.minutes} min · ${leg.from} → ${leg.to}',
          ),
        );
        ready = ready.add(Duration(minutes: leg.minutes));
        continue;
      }
      final ride = leg.ride;
      final line = leg.line ?? leg.mode;
      final board = observedStop(route, leg, live, now);
      final exit = observedStop(route, leg, live, now, arrival: true);
      observe(board);
      observe(exit);
      if (board != null || exit != null) {
        lines.add(_observation(line, board, exit));
      }
      if (live != null && ride != null && ride.estimated && live.feedVersion == route.feedVersion) {
        for (final run in live.nearbyRuns(
          tripId: ride.tripId,
          serviceDate: ride.serviceDate,
          stopIndex: ride.board,
          now: now,
        )) {
          observe(run.status);
          final destination = live.forStop(
            tripId: ride.tripId,
            serviceDate: ride.serviceDate,
            startTime: run.startTime,
            stopIndex: ride.alight,
            arrival: true,
            now: now,
          );
          observe(destination);
          final label = destination?.skipped == true ? ' · skips ${leg.to}' : '';
          lines.add(_observation('$line · other service on this line$label', run.status, destination));
        }
      }
      final wait = leg.departAt?.difference(ready).inMinutes ?? 0;
      if (wait > 0) detail.add(_note('$wait min for waiting and boarding at ${leg.from}'));
      final heading = leg.headsign ?? '';
      final number = trainNumber(leg);
      detail.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Text(
            number == null
                ? '$line${heading.isEmpty ? "" : " towards $heading"}'
                : '${boardingLabel(leg)}${leg.line == null || line == number ? "" : " · $line"}',
            style: AppText.body(w: FontWeight.w700),
          ),
        ),
      );
      if (ride?.estimated == true) detail.add(_note('Frequency-based estimate'));
      if (leg.departAt != null) detail.add(_stop(leg.from, leg.departAt!, board));
      if (ride != null) {
        var intermediateChanges = 0;
        for (final (i, call) in ride.calls.indexed) {
          final index = ride.board + i + 1;
          final arrival = observedStop(route, leg, live, now, index: index, arrival: true);
          final status = arrival?.predictedTime != null || arrival?.skipped == true
              ? arrival
              : observedStop(route, leg, live, now, index: index);
          if (status?.skipped == true || status?.predictedTime != null) intermediateChanges++;
          observe(status);
          detail.add(_stop(call.name, call.at, status));
        }
        if (intermediateChanges > 0 && board == null && exit == null) {
          lines.add(_note('$line · Updates at $intermediateChanges intermediate stops. See all stops below.'));
        }
      }
      if (leg.arriveAt != null) detail.add(_stop(leg.to, leg.arriveAt!, exit));
      detail.add(
        _note(
          '${leg.minutes} min · ${leg.stops ?? "—"} stops · ${leg.fareInr == null ? "Fare unknown" : "₹${leg.fareInr}"}',
        ),
      );
      ready = leg.arriveAt ?? ready.add(Duration(minutes: leg.minutes));
    }
    // Hide expired predictions even if the next download stalls.
    _expiry?.cancel();
    final expires = oldest?.add(const Duration(seconds: 90, milliseconds: 1));
    if (_timer != null && expires != null && expires.isAfter(now)) {
      _expiry = Timer(expires.difference(now), () {
        if (mounted) setState(() {});
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        if (!enabled && !hasTrain) _note('Timetable only · No vehicle or delay feed connected.'),
        if (!enabled && hasTrain && route.legs.any((leg) => leg.isTransit && leg.mode != 'TRAIN'))
          _note('Other connections use timetable estimates.'),
        if (enabled && lines.isEmpty)
          _note(
            client.realtimeError ??
                (live != null && live.feedVersion != route.feedVersion
                    ? 'Timetable changed. Refresh this route.'
                    : 'No fresh update for these services. Showing scheduled estimates.'),
          ),
        if (_shortConnection(route) case final String advice)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              advice,
              style: AppText.body(size: 13, color: AppColors.amber, w: FontWeight.w600),
            ),
          ),
        if (warning != null)
          Text(
            warning,
            style: AppText.body(color: AppColors.amber, w: FontWeight.w700),
          ),
        ...lines,
        if (hasTrain) TrainStatus(route: route, arriveBy: widget.arriveBy),
        ExpansionTile(
          key: ValueKey(route.variant),
          tilePadding: EdgeInsets.zero,
          title: Text('All stops and times', style: AppText.body(w: FontWeight.w600)),
          childrenPadding: const EdgeInsets.only(bottom: 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: detail,
        ),
        RiderLinks(route),
      ],
    );
  }

  Widget _stop(String name, DateTime at, GtfsRealtimeStatus? update) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 52, child: Text(fmtTime(at), style: AppText.body(size: 13))),
        Expanded(
          child: Text(
            [
              name,
              if (update?.skipped == true) 'Skipped',
              if (update?.predictedTime != null) 'Expected ${fmtTime(update!.predictedTime!)}',
            ].join(' · '),
            style: AppText.body(size: 13),
          ),
        ),
      ],
    ),
  );
  Widget _note(String text) => Text(text, style: AppText.body(size: 12, color: AppColors.muted));

  Widget _observation(String name, GtfsRealtimeStatus? from, GtfsRealtimeStatus? to) {
    final point = from?.lat != null ? from : to;
    final observed =
        (from == null || (to != null && to.observedAt.isBefore(from.observedAt)) ? to!.observedAt : from.observedAt)
            .toLocal();
    final label = [
      name,
      if (from?.predictedTime != null) 'Board ${fmtTime(from!.predictedTime!)}${_delay(from.delaySeconds)}',
      if (to?.predictedTime != null) 'Arrive ${fmtTime(to!.predictedTime!)}${_delay(to.delaySeconds)}',
      'Observed ${fmtTime(observed)}:${observed.second.toString().padLeft(2, "0")}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.body(size: 13, color: AppColors.bus)),
          if (point?.lat != null && point?.lng != null)
            TextButton.icon(
              onPressed: () async {
                final url = Uri.https('www.openstreetmap.org', '/', {'mlat': '${point.lat}', 'mlon': '${point.lng}'});
                try {
                  if (await launchUrl(url)) return;
                } catch (_) {
                  /* report below */
                }
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to open map.')));
                }
              },
              icon: const Icon(Icons.location_on_outlined),
              label: Text('Vehicle ${point!.lat!.toStringAsFixed(5)}, ${point.lng!.toStringAsFixed(5)}'),
            ),
        ],
      ),
    );
  }

  String _delay(int? seconds) {
    if (seconds == null) return '';
    if (seconds == 0) return ' (on time)';
    final n = seconds.abs();
    return ' (${n < 60 ? "$n s" : "${(n / 60).round()} min"} ${seconds > 0 ? "late" : "early"})';
  }
}
