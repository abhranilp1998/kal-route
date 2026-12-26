import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart' show PermissionDeniedException, PositionUpdateException;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../app/widgets.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/geo/location_service.dart';
import '../../../core/geo/walk_links.dart' show metres;
import '../../../core/utils/time_utils.dart';
import '../../places/data/place.dart';
import '../../live/ui/live_transit.dart';
import '../../places/ui/map_picker_screen.dart';
import '../../route/data/live_route.dart';
import '../../route/data/route_result.dart';
import '../../route/ui/service_updates.dart';
import '../data/journey_location.dart';
import '../data/journey_path.dart';
import 'journey_map.dart';
import 'journey_options.dart';

class JourneyScreen extends ConsumerStatefulWidget {
  const JourneyScreen({
    super.key,
    required this.route,
    required this.deadline,
    required this.from,
    required this.to,
    this.via,
  });
  final RouteResult route;
  final DateTime deadline;
  final Place from, to;
  final Place? via;
  @override
  ConsumerState<JourneyScreen> createState() => _JourneyScreenState();
}

class _JourneyScreenState extends ConsumerState<JourneyScreen> {
  late RouteResult route = widget.route;
  late DateTime deadline = widget.deadline;
  late final AppLifecycleListener _lifecycle;
  late final Timer _clock;
  final _details = ScrollController();
  JourneyProgress? progress;
  StreamSubscription<LocationFix>? _gps;
  int _generation = 0;
  bool _failed = false;
  String? _notice;
  DateTime? _started;
  bool get tracking => _started != null;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () {
        if (mounted && tracking) _pause('Tracking paused when you left the app. Tap Use live location to resume.');
      },
    );
    _clock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted) return;
      final p = progress;
      final fix = p?.fix;
      final now = DateTime.now();
      if (fix != null && !JourneyProgress.fresh(fix, now)) {
        p!.clearFix();
        _notice = 'GPS signal lost. Use the stop list until a fresh reading arrives.';
      } else if (tracking && fix == null && now.difference(_started!).inSeconds > 20) {
        _notice = 'Still waiting for GPS. You can follow the stops manually.';
      }
      setState(() {});
    });
    _load();
  }

  Future<void> _load() async {
    var path = journeyPath(route, widget.from, widget.to, via: widget.via);
    if (path == null) {
      final client = ref.read(directionsProvider);
      if (client is GtfsClient) {
        try {
          final feed = await client.schedule();
          path = journeyPath(route, widget.from, widget.to, via: widget.via, feed: feed);
        } catch (_) {
          /* An older saved itinerary still works in route detail. */
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _failed = path == null;
      if (path != null) progress = JourneyProgress(path);
    });
  }

  void _pause([String? reason]) {
    _generation++;
    _gps?.cancel();
    _gps = null;
    setState(() {
      _started = null;
      progress?.clearFix();
      _notice = reason;
    });
  }

  void _start() {
    if (tracking || progress!.finished) return;
    final generation = ++_generation;
    setState(() {
      _started = DateTime.now();
      _notice = null;
    });
    bool active() => mounted && generation == _generation;
    void failed(Object e) {
      if (!active()) return;
      // A browser watch can report POSITION_UNAVAILABLE between two valid
      // fixes. Keep listening, but let the last fix expire as usual.
      if (e is PositionUpdateException || e is TimeoutException) {
        setState(() => _notice = 'GPS temporarily unavailable. Waiting for a fresh reading.');
        return;
      }
      _pause(switch (e) {
        LocationUnavailable() => e.message,
        PermissionDeniedException() => 'Location denied. Follow the stops manually or allow location in Settings.',
        _ => 'Location unavailable. Try again or use the stop list.',
      });
    }

    try {
      _gps = ref
          .read(journeyLocationProvider)()
          .listen(
            (fix) {
              if (!active()) return;
              setState(() {
                progress!.observe(fix, DateTime.now());
                if (progress!.fix != null) _notice = null;
              });
              _stopAtDestination();
            },
            onError: failed,
            onDone: () {
              if (active()) _pause('Location stopped. Tap Use live location to retry.');
            },
          );
    } catch (e) {
      failed(e);
    }
  }

  void _stopAtDestination() {
    if (tracking && progress!.finished) {
      _pause(
        progress!.status == AlignmentStatus.arrived ? 'Near your destination. Location stopped.' : 'Location stopped.',
      );
    }
  }

  void _advance(VoidCallback change) {
    setState(() {
      change();
      _notice = null;
    });
    _stopAtDestination();
    _top();
  }

  @override
  void dispose() {
    _generation++;
    _gps?.cancel();
    _clock.cancel();
    _lifecycle.dispose();
    _details.dispose();
    super.dispose();
  }

  Future<void> _steps(int focus) async {
    final p = progress!;
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .8,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Text('Where are you now?', style: AppText.heading(20)),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Choose the last stop you reached. Times are from the timetable.'),
              ),
              Expanded(
                child: _StopList(stops: p.stops, current: p.current, focus: focus),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) {
      _advance(() => p.select(selected));
    }
  }

  void _top() {
    if (_details.hasClients) _details.jumpTo(0);
  }

  Future<void> _options() async {
    final p = progress!;
    final fix = p.fix;
    Place? origin;
    if (fix != null && fix.accuracy <= 100 && JourneyProgress.fresh(fix, DateTime.now())) {
      origin = Place(id: -1, name: 'Current location', lat: fix.lat, lng: fix.lng);
    } else {
      final at = p.stops[p.current].point;
      final pin = await openMapPicker(context, lat: at.lat, lng: at.lng);
      if (pin == null || !mounted) return;
      origin = Place(id: -1, name: 'Map pin', lat: pin.lat, lng: pin.lng);
    }
    if (!mounted) return;
    final via = p.remainingBreak ? widget.via : null;
    if (p.waitingForBreak) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Finish your break to plan the next part.')));
      return;
    }
    final next = await showModalBottomSheet<({RouteResult route, DateTime deadline})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: .9,
        child: SheetWithFeedback(
          child: JourneyOptions(
            origin: origin!,
            to: widget.to,
            via: via,
            deadline: deadline,
            minutes: route.legs.where((l) => l.isBreak).firstOrNull?.minutes ?? 0,
          ),
        ),
      ),
    );
    if (next == null || !mounted) return;
    final path = journeyPath(next.route, origin, widget.to, via: via);
    if (path == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Stop locations unavailable. Keeping your current route.')));
      return;
    }
    setState(() {
      route = next.route;
      deadline = next.deadline;
      progress = JourneyProgress(path);
    });
    _top();
  }

  Future<void> _walk(JourneyStop next) async {
    final target = next.point;
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '${target.lat},${target.lng}',
      'travelmode': 'walking',
      'dir_action': 'navigate',
    });
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      /* Allow manual navigation from the same screen. */
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open Google Maps.')));
    }
  }

  GtfsRealtimeStatus? _report(JourneyStop stop, DateTime now) {
    final source = ref.watch(directionsProvider);
    if (source is! GtfsClient || source.realtimeUrl.isEmpty || stop.leg == null) return null;
    return observedStop(route, stop.leg!, source.latest, now, index: stop.index, arrival: stop.kind != StopKind.board);
  }

  @override
  Widget build(BuildContext context) {
    final p = progress;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        leading: const BackButton(),
        title: Text(
          'Journey to ${widget.to.name}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.heading(17),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('End'))],
      ),
      body: SafeArea(
        top: false,
        child: p == null
            ? Center(
                child: _failed
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Padding(
                            padding: EdgeInsets.all(20),
                            child: Text('Stop locations unavailable. Reconnect or refresh this trip from its details.'),
                          ),
                          OutlinedButton(
                            onPressed: () {
                              setState(() => _failed = false);
                              _load();
                            },
                            child: const Text('Try again'),
                          ),
                        ],
                      )
                    : const CircularProgressIndicator(),
              )
            : _content(p),
      ),
    );
  }

  Widget _content(JourneyProgress p) {
    final now = DateTime.now();
    final here = p.stops[p.current], next = p.stops[p.target];
    final report = _report(next, now);
    final predicted = report?.predictedTime;
    final fix = p.fix;
    final upcoming = next.at;
    final vehicle = report?.lat == null ? null : report;
    final status = switch (p.status) {
      AlignmentStatus.manual => tracking ? 'Waiting for a GPS fix…' : 'Manual progress',
      AlignmentStatus.weak => 'GPS is too approximate. Check stops manually.',
      AlignmentStatus.nearby => 'Near ${here.name}',
      AlignmentStatus.between => 'Near the planned path',
      AlignmentStatus.uncertain => 'Checking your position against the route…',
      AlignmentStatus.away => 'Possibly off route · Check your stop or find another route.',
      AlignmentStatus.arrived => 'Near your destination',
    };
    final distance = fix != null && fix.accuracy <= 100 ? metres((lat: fix.lat, lng: fix.lng), next.point) : null;
    final alert = p.status == AlignmentStatus.away || report?.canceled == true || report?.skipped == true;
    final instruction = p.finished
        ? 'Destination · ${here.name}'
        : p.waitingForBreak
        ? 'Break at ${here.name}'
        : switch (next.kind) {
            StopKind.board => 'Board ${next.leg!.line ?? next.leg!.mode} at ${next.name}',
            StopKind.exit => 'Get off at ${next.name}',
            StopKind.pass => 'Next stop · ${next.name}',
            StopKind.pause => 'Break at ${next.name}',
            _ => 'Head to ${next.name}',
          };
    final line = next.leg;
    final before = now.isBefore(route.leaveAt);
    final past = now.isAfter(route.arriveAt);
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxHeight < 410;
        final map = JourneyMap(key: ObjectKey(p), progress: p, vehicle: vehicle, onSelect: _steps);
        final details = SingleChildScrollView(
          controller: _details,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'STOP ${p.current + 1} / ${p.stops.length}   ·   ${here.name}',
                style: AppText.eyebrow(AppColors.amber),
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: p.current / (p.stops.length - 1),
                color: AppColors.amber,
                backgroundColor: AppColors.line,
              ),
              const SizedBox(height: 10),
              Text(instruction, style: AppText.heading(21)),
              if (!p.finished && !p.waitingForBreak) ...[
                if (line != null && line.isTransit)
                  Text(
                    '${line.line ?? line.mode}${line.headsign == null ? "" : " towards ${line.headsign}"}',
                    style: AppText.body(),
                  ),
                Text(
                  [
                    if (!DateUtils.isSameDay(now, upcoming)) fmtShortDay(upcoming),
                    if (report?.canceled == true)
                      'Cancelled'
                    else if (report?.skipped == true)
                      'Stop skipped'
                    else if (predicted != null)
                      'Live estimate ${fmtTime(predicted)}'
                    else
                      '${line?.ride?.estimated == true ? "Estimate" : "Scheduled"} ${fmtTime(upcoming)}',
                    if (distance != null)
                      '${distance < 1000 ? "${distance.round()} m" : "${(distance / 1000).toStringAsFixed(1)} km"} straight line',
                  ].join(' · '),
                  style: AppText.body(size: 14, color: alert ? AppColors.amber : AppColors.text),
                ),
              ],
              if (p.waitingForBreak) Text('Allow ${here.leg!.minutes} min. Continue when you’re ready.'),
              const SizedBox(height: 9),
              Semantics(
                liveRegion: true,
                child: Text(
                  _notice ?? status,
                  style: AppText.body(
                    size: 14,
                    w: FontWeight.w700,
                    color: alert || _notice != null ? AppColors.amber : AppColors.text,
                  ),
                ),
              ),
              if (fix != null)
                Text(
                  'Phone GPS · ±${fix.accuracy.round()} m · ${fmtTime(fix.at.toLocal())}',
                  style: AppText.body(size: 12),
                ),
              if (vehicle != null)
                Text(
                  'Green marker · Vehicle reported at ${fmtTime(vehicle.observedAt.toLocal())}',
                  style: AppText.body(size: 13, color: AppColors.bus),
                ),
              if (!p.finished && (before || past))
                Text(
                  before
                      ? 'Planned start ${fmtShortDay(route.leaveAt)} at ${fmtTime(route.leaveAt)}.'
                      : 'This timetable has ended. Check routes from here.',
                  style: AppText.body(size: 13, color: AppColors.amber),
                ),
              const SizedBox(height: 10),
              if (p.finished)
                FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Finish journey'))
              else ...[
                FilledButton.icon(
                  onPressed: tracking ? () => _pause('Tracking paused.') : _start,
                  icon: Icon(tracking ? Icons.pause : Icons.my_location, size: 20),
                  label: Text(tracking ? 'Pause location' : 'Use live location', textAlign: TextAlign.center),
                ),
                const SizedBox(height: 6),
                Text(
                  'Location stays in memory while this screen is open. Map tiles load for the area in view.',
                  style: AppText.body(size: 12),
                ),
              ],
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(onPressed: () => _steps(p.current), child: const Text('Choose stop')),
                  if (!p.finished)
                    OutlinedButton(
                      onPressed: () => _advance(p.waitingForBreak ? p.continueAfterBreak : () => p.select(p.target)),
                      child: Text(p.waitingForBreak ? 'Finish break' : 'Next stop'),
                    ),
                  if (!p.finished && !p.waitingForBreak)
                    TextButton.icon(
                      onPressed: _options,
                      icon: const Icon(Icons.alt_route),
                      label: const Text('Routes from here'),
                    ),
                  if (!p.finished && line?.mode == 'BUS' && !p.waitingForBreak)
                    TextButton.icon(
                      onPressed: () {
                        if (tracking) _pause('Location paused. Resume when you return.');
                        openLiveTransit(context, stop: next.name);
                      },
                      icon: const Icon(Icons.sensors),
                      label: const Text('Check stop'),
                    ),
                  if (!p.finished && next.mode == 'WALK' && !p.waitingForBreak)
                    TextButton.icon(
                      onPressed: () => _walk(next),
                      icon: const Icon(Icons.directions_walk),
                      label: const Text('Walk in Google Maps'),
                    ),
                ],
              ),
              Text(
                'Lines connect timetable stops. Streets may bend away from the line. Choose a stop to join midway or correct progress.',
                style: AppText.body(size: 13),
              ),
              const Divider(height: 22),
              Text('Arrival ${fmtTime(route.arriveAt)} · Timetable', style: AppText.body(w: FontWeight.w700)),
              ServiceUpdates(key: ObjectKey(route), route: route, arriveBy: deadline),
            ],
          ),
        );
        if (compact) {
          return Row(
            children: [
              Expanded(child: map),
              Expanded(child: details),
            ],
          );
        }
        return Column(
          children: [
            SizedBox(height: box.maxHeight * .37, child: map),
            Expanded(child: details),
          ],
        );
      },
    );
  }
}

class _StopList extends StatefulWidget {
  const _StopList({required this.stops, required this.current, required this.focus});
  final List<JourneyStop> stops;
  final int current, focus;
  @override
  State<_StopList> createState() => _StopListState();
}

class _StopListState extends State<_StopList> {
  late final controller = ScrollController(
    initialScrollOffset: (widget.focus - 1).clamp(0, widget.stops.length - 1) * 78.0,
  );
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
    controller: controller,
    itemCount: widget.stops.length,
    itemBuilder: (context, i) {
      final s = widget.stops[i];
      return ListTile(
        selected: i == widget.current,
        selectedColor: AppColors.amber,
        leading: Text(fmtTime(s.at)),
        title: Text(s.name),
        subtitle: Text(s.label),
        trailing: i == widget.focus ? const Icon(Icons.location_on) : null,
        onTap: () => Navigator.pop(context, i),
      );
    },
  );
}
