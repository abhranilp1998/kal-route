import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../app/widgets.dart';
import '../../../core/utils/time_utils.dart';
import '../../places/data/place.dart';
import '../../journey/ui/journey_screen.dart';
import '../../plan/data/trip_planner.dart';
import '../../plan/ui/route_options.dart' show journeyDurationLabel;
import '../data/local_rail.dart';
import '../data/route_result.dart';
import '../data/timeline.dart';
import 'service_updates.dart';

class RouteDetailScreen extends ConsumerStatefulWidget {
  const RouteDetailScreen({super.key, required this.tripId});
  final int tripId;
  @override
  ConsumerState<RouteDetailScreen> createState() => _RouteDetailScreenState();
}

class _RouteDetailScreenState extends ConsumerState<RouteDetailScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _draw = AnimationController(vsync: this, duration: const Duration(milliseconds: 450))
    ..forward();
  bool refreshing = false;
  String? refreshError;

  @override
  void dispose() {
    _draw.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => refreshing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(planActionsProvider).replan(widget.tripId);
      if (!mounted) return;
      refreshError = null;
      _draw.forward(from: 0);
      messenger.showSnackBar(const SnackBar(content: Text('Route updated')));
    } catch (e) {
      if (!mounted) return;
      refreshError = routeError(e);
    } finally {
      if (mounted) setState(() => refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tripAsync = ref.watch(tripProvider(widget.tripId));
    final places = {for (final p in ref.watch(placesProvider)) p.id: p};
    final trip = tripAsync.value;
    if (trip == null) {
      return Scaffold(
        appBar: AppBar(backgroundColor: AppColors.bg),
        body: Center(child: tripAsync.isLoading ? const CircularProgressIndicator() : const Text('Trip not found')),
      );
    }
    final from = places[trip.fromPlaceId], to = places[trip.toPlaceId];
    final route = cachedRoute(trip);
    final via = places[trip.viaPlaceId];
    final pause = route?.legs.where((l) => l.isBreak).firstOrNull;
    final hasBreak = trip.viaPlaceId != null || pause != null;
    final breakLabel =
        '${pause?.minutes ?? trip.breakMinutes} min break at ${via?.name ?? pause?.from ?? "saved stop"}';
    final source = sourceLabel(trip.routeSource);
    final leave = trip.leaveAt ?? route?.leaveAt.subtract(Duration(minutes: trip.bufferMinutes));
    final departureDay = leave != null && leave.isBefore(trip.date);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Row(
                children: [
                  IconSquare(
                    icon: Icons.chevron_left,
                    tooltip: 'Back',
                    onTap: () => context.canPop() ? context.pop() : context.go('/tomorrow'),
                  ),
                  Expanded(
                    child: Text(
                      '${from?.name ?? '?'} → ${to?.name ?? '?'}',
                      textAlign: TextAlign.center,
                      style: AppText.heading(20),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  refreshing
                      ? const SizedBox(
                          width: 40,
                          height: 40,
                          child: Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : IconSquare(icon: Icons.refresh, tooltip: 'Fetch route again', onTap: _refresh),
                ],
              ),
            ),
            if (refreshError != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  '$refreshError${route == null ? "" : " Showing the last saved route."}',
                  style: AppText.body(color: AppColors.amber),
                  textAlign: TextAlign.center,
                ),
              ),
            Expanded(
              child: route == null
                  ? Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          '${hasBreak ? "$breakLabel\n" : ""}No route saved yet. Tap ↻ to fetch.',
                          style: AppText.body(color: AppColors.muted),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                      children: [
                        Row(
                          children: [
                            _pill(
                              departureDay ? fmtShortDay(leave).toUpperCase() : 'LEAVE',
                              leave != null ? fmtTime(leave) : '--',
                              amber: true,
                              heroTag: 'leave-${trip.id}',
                            ),
                            const SizedBox(width: 8),
                            _pill('ARRIVE', fmtTime(route.arriveAt)),
                            const SizedBox(width: 8),
                            _pill('FARE', route.knownFare == null ? 'Unknown' : route.fareLabel),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '${journeyDurationLabel(leave!, route.arriveAt)} total'
                          '${trip.bufferMinutes > 0 ? " · includes ${trip.bufferMinutes} min buffer" : ""}',
                          style: AppText.body(size: 13),
                        ),
                        if (!DateUtils.isSameDay(leave, route.arriveAt) ||
                            !DateUtils.isSameDay(trip.date, route.arriveAt))
                          Text('Arrive ${fmtShortDay(route.arriveAt)}', style: AppText.body(size: 13)),
                        if (hasBreak)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(breakLabel, style: AppText.body(w: FontWeight.w700)),
                          ),
                        Text(
                          [
                            source,
                            if (trip.routeFetchedAt != null)
                              'saved ${fmtShortDay(trip.routeFetchedAt!)} at ${fmtTime(trip.routeFetchedAt!)}',
                          ].join(' · '),
                          style: AppText.body(size: 13, color: AppColors.amber),
                        ),
                        if (trip.routeSource == 'gtfs')
                          Text(
                            route.walkOnly
                                ? 'Walking time is approximate. Check the street route before setting off.'
                                : 'Includes estimated waiting and walking time. Check service changes before leaving.',
                            style: AppText.body(size: 12, color: AppColors.muted),
                          ),
                        ServiceUpdates(route: route, arriveBy: trip.arriveBy),
                        const SizedBox(height: 22),
                        AnimatedBuilder(
                          animation: _draw,
                          builder: (context, _) => TimelineView(
                            timeline: buildTimeline(
                              route: route,
                              leaveAt: trip.leaveAt,
                              bufferMinutes: trip.bufferMinutes,
                              startName: from?.name ?? 'Start',
                              startSubtitle: from?.address,
                              endName: to?.name ?? 'Destination',
                              arriveBy: trip.arriveBy,
                            ),
                            progress: Curves.easeOutCubic.transform(_draw.value),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Center(
                          child: Text(
                            [
                              if (route.feedVersion != null) 'Calcutta Transport · GTFS ${route.feedVersion}',
                              if (route.feedVersion != null) '© OpenStreetMap contributors · ODbL 1.0',
                              if (route.feedVersion == null) source,
                            ].join('\n'),
                            textAlign: TextAlign.center,
                            style: AppText.body(size: 12, color: AppColors.muted),
                          ),
                        ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child:
                  route != null &&
                      trip.routeSource == 'gtfs' &&
                      from != null &&
                      to != null &&
                      (!hasBreak || via != null)
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FilledButton.icon(
                          icon: const Icon(Icons.navigation_rounded, size: 20),
                          label: const Text('Start journey', textAlign: TextAlign.center),
                          onPressed: refreshing
                              ? null
                              : () => Navigator.push(
                                  context,
                                  MaterialPageRoute<void>(
                                    builder: (_) => JourneyScreen(
                                      route: route,
                                      deadline: trip.arriveBy,
                                      from: from,
                                      to: to,
                                      via: via,
                                    ),
                                  ),
                                ),
                        ),
                        _mapsButton(from, via, to, route, hasBreak, compact: true),
                      ],
                    )
                  : _mapsButton(from, via, to, route, hasBreak),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mapsButton(Place? from, Place? via, Place? to, RouteResult? route, bool hasBreak, {bool compact = false}) {
    final action = from == null || to == null || (hasBreak && via == null)
        ? null
        : () {
            if (!hasBreak) {
              _openMaps(from, to, route?.walkOnly == true);
              return;
            }
            final stop = via!;
            final legs = route?.legs ?? const <RouteLeg>[];
            final boundary = legs.indexWhere((leg) => leg.isBreak);
            bool walking(int start, int end) => end > start && legs.getRange(start, end).every((leg) => leg.isWalk);
            // A direct origin-to-destination transit search could skip the
            // planned break. Let the rider choose one part at a time.
            showModalBottomSheet<void>(
              context: context,
              useSafeArea: true,
              isScrollControlled: true,
              builder: (sheet) {
                Widget part(Place a, Place b, bool walk) => ListTile(
                  leading: Icon(walk ? Icons.directions_walk : Icons.directions_transit),
                  title: Text('${a.name} → ${b.name}'),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () {
                    Navigator.pop(sheet);
                    _openMaps(a, b, walk);
                  },
                );
                return SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      ListTile(
                        title: Text('Open part of your trip', style: AppText.heading(19)),
                        subtitle: const Text('Google Maps gets only the selected pins.'),
                      ),
                      part(from, stop, boundary > 0 && walking(0, boundary)),
                      part(stop, to, boundary >= 0 && walking(boundary + 1, legs.length)),
                    ],
                  ),
                );
              },
            );
          };
    final label = hasBreak ? 'Choose leg for Google Maps' : 'Open in Google Maps';
    if (compact) {
      return TextButton.icon(
        onPressed: action,
        icon: const Icon(Icons.open_in_new_rounded, size: 18),
        label: Text(label, textAlign: TextAlign.center),
      );
    }
    return FilledButton.icon(
      onPressed: action,
      icon: const Icon(Icons.open_in_new_rounded, size: 18),
      label: Text(label, textAlign: TextAlign.center),
    );
  }

  Future<void> _openMaps(Place from, Place to, bool walking) async {
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'origin': '${from.lat},${from.lng}',
      'destination': '${to.lat},${to.lng}',
      'travelmode': walking ? 'walking' : 'transit',
    });
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      /* Show one recoverable error. */
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Could not open Google Maps. Check your browser or maps app.')));
    }
  }

  Widget _pill(String k, String v, {bool amber = false, String? heroTag}) {
    Widget value = Text(
      v,
      style: AppText.body(size: 20, w: FontWeight.w700, color: amber ? AppColors.amber : AppColors.text),
    );
    if (heroTag != null) {
      value = Hero(
        tag: heroTag,
        child: Material(type: MaterialType.transparency, child: value),
      );
    }
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(k, style: AppText.eyebrow().copyWith(fontSize: 10)),
            const SizedBox(height: 4),
            FittedBox(fit: BoxFit.scaleDown, child: value),
          ],
        ),
      ),
    );
  }
}

/// Vertical timeline: nodes interleaved with segments, drawn top to bottom.
class TimelineView extends StatelessWidget {
  const TimelineView({super.key, required this.timeline, required this.progress});
  final Timeline timeline;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final n = timeline.nodes.length;
    final overnight = !DateUtils.isSameDay(timeline.nodes.first.time, timeline.nodes.last.time);
    final rows = <Widget>[];
    for (var i = 0; i < n; i++) {
      final visible = ((progress * n) - i).clamp(0.0, 1.0);
      if (overnight && (i == 0 || !DateUtils.isSameDay(timeline.nodes[i].time, timeline.nodes[i - 1].time))) {
        rows.add(
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(fmtShortDay(timeline.nodes[i].time).toUpperCase(), style: AppText.eyebrow(AppColors.amber)),
            ),
          ),
        );
      }
      rows.add(Opacity(opacity: visible, child: _nodeRow(timeline.nodes[i])));
      if (i < timeline.segments.length) {
        rows.add(_segRow(timeline.segments[i], ((progress * n) - i - 0.3).clamp(0.0, 1.0)));
      }
    }
    return Column(children: rows);
  }

  Color _nodeColor(TimelineNode node) => switch (node.kind) {
    NodeKind.leave => AppColors.amber,
    NodeKind.arrive => AppColors.text,
    _ when node.mode == 'BREAK' => AppColors.amber,
    _ => node.mode != null ? AppColors.forMode(node.mode!) : AppColors.muted,
  };

  Widget _nodeRow(TimelineNode node) {
    final c = _nodeColor(node);
    final filled = node.kind == NodeKind.arrive;
    return Row(
      children: [
        SizedBox(
          width: 52,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              fmtTime(node.time),
              style: AppText.body(
                size: 14,
                w: FontWeight.w600,
                color: switch (node.kind) {
                  NodeKind.leave => AppColors.amber,
                  NodeKind.arrive => AppColors.text,
                  _ => AppColors.muted,
                },
              ),
            ),
          ),
        ),
        SizedBox(
          width: 26,
          child: Center(
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: filled ? c : AppColors.bg,
                shape: BoxShape.circle,
                border: Border.all(color: c, width: 3),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                node.title,
                style: AppText.body(
                  size: 16,
                  w: FontWeight.w600,
                  color: node.kind == NodeKind.leave ? AppColors.amber : AppColors.text,
                ),
              ),
              if (node.subtitle != null) Text(node.subtitle!, style: AppText.body(size: 12, color: AppColors.muted)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _segRow(TimelineSegment s, double p) {
    final l = s.leg;
    final mode = l?.mode ?? 'BUFFER';
    final c = l == null || l.isBreak ? AppColors.amber : AppColors.forMode(mode);
    final badgeText = switch (mode) {
      'BUFFER' => 'Buffer',
      'BREAK' => 'Planned break',
      'WALK' => '🚶 Walk',
      'METRO' => 'Ⓜ ${l!.line ?? 'Metro'}',
      'BUS' => '🚌 Bus ${l!.line ?? ''}',
      'AUTO' => '🛺 ${l!.line ?? 'Auto'}',
      'FERRY' => '⛴ ${l!.line ?? 'Ferry'}',
      'TRAIN' => '🚆 ${boardingLabel(l!)}',
      _ => l!.line ?? mode,
    };
    final extra = s.durationMinutes - (l?.minutes ?? 0);
    String clock(DateTime at) =>
        DateUtils.isSameDay(at, timeline.nodes.first.time) ? fmtTime(at) : '${fmtShortDay(at)} ${fmtTime(at)}';
    final detail = l == null
        ? '${s.minutes} min slack · tea, lift, traffic'
        : l.isBreak
        ? '${l.minutes} min at ${l.from}${extra > 0 ? " · $extra min spare" : ""}'
        : l.isWalk
        ? '${l.minutes} min'
        : '${l.departAt == null ? "" : "${l.ride?.estimated == true ? 'Around' : 'Board'} ${clock(l.departAt!)} · "}from ${l.from} → ${l.to}${l.stops != null ? ' · ${l.stops} stops' : ''} · ${l.minutes} min'
              '${l.fareInr != null && l.fareInr! > 0 ? ' · ₹${l.fareInr}' : ''}';
    final dashed = l == null || !l.isTransit;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(width: 52),
          SizedBox(
            width: 26,
            child: CustomPaint(
              painter: _SegPainter(c, dashed: dashed, progress: p),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Opacity(
              opacity: p,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (s.waitMinutes > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: Text(
                          '${s.waitMinutes} min for waiting and boarding',
                          style: AppText.body(size: 13, color: AppColors.muted),
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: c.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        badgeText,
                        style: AppText.body(
                          size: 12,
                          w: FontWeight.w700,
                          color: l != null && l.isWalk ? const Color(0xFFB9BDC4) : Color.lerp(c, Colors.white, 0.25)!,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(detail, style: AppText.body(size: 13, color: AppColors.muted)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegPainter extends CustomPainter {
  _SegPainter(this.color, {required this.dashed, required this.progress});
  final Color color;
  final bool dashed;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final h = (size.height + 8) * progress;
    final paint = Paint()
      ..color = color
      ..strokeWidth = dashed ? 3 : 4
      ..strokeCap = StrokeCap.round;
    if (dashed) {
      for (double y = -2; y < h - 4; y += 10) {
        canvas.drawLine(Offset(x, y), Offset(x, (y + 5).clamp(0, h - 4)), paint);
      }
    } else {
      canvas.drawLine(Offset(x, -4), Offset(x, -4 + h), paint);
    }
  }

  @override
  bool shouldRepaint(_SegPainter old) => old.progress != progress || old.color != color || old.dashed != dashed;
}
