import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../app/widgets.dart';
import '../../../core/utils/time_utils.dart';
import '../../route/data/route_result.dart';
import '../../route/data/local_rail.dart';

/// Use the displayed clock minutes. The leave time already includes any
/// preparation buffer. Waiting and planned stops are inside this interval.
String journeyDurationLabel(DateTime leave, DateTime arrive) {
  int minute(DateTime time) => time.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute;
  final minutes = minute(arrive) - minute(leave);
  if (!arrive.isAfter(leave)) return 'Duration unavailable';
  return minutes == 0 ? 'Under 1 min' : '$minutes min';
}

/// The caller ranks the routes and owns the selection and detailed preview.
class RouteOptions extends StatefulWidget {
  const RouteOptions({
    super.key,
    required this.routes,
    required this.selectedIndex,
    required this.onSelected,
    required this.bufferMinutes,
  });

  final List<RouteResult> routes;
  final int selectedIndex, bufferMinutes;
  final ValueChanged<int> onSelected;

  @override
  State<RouteOptions> createState() => _RouteOptionsState();
}

class _RouteOptionsState extends State<RouteOptions> {
  final _scroll = ScrollController();
  static const _gap = 10.0;

  // Leave a glimpse of the next option on phones. Fit a pair on wider sheets.
  double _width(double available) =>
      available >= 480 ? math.min(268, (available - _gap) / 2) : math.min(260, available * .89);

  @override
  void initState() {
    super.initState();
    _revealSelection();
  }

  @override
  void didUpdateWidget(RouteOptions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex ||
        oldWidget.routes.length != widget.routes.length ||
        oldWidget.routes.firstOrNull != widget.routes.firstOrNull) {
      _revealSelection();
    }
  }

  // Scroll only the horizontal strip. The surrounding sheet must stay put.
  void _revealSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final viewport = _scroll.position.viewportDimension;
      final width = _width(viewport);
      final offset = widget.selectedIndex * (width + _gap) - (viewport - width) / 2;
      final target = offset.clamp(0.0, _scroll.position.maxScrollExtent);
      if (_scroll.offset == target) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(target);
        return;
      }
      _scroll.animateTo(target, duration: const Duration(milliseconds: 200), curve: Curves.easeOutCubic);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.routes.length;
    if (count < 2) return const SizedBox.shrink();
    final selected = widget.selectedIndex;
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: Text('ROUTES · ${selected + 1}/$count', style: AppText.eyebrow())),
            IconButton(
              tooltip: 'Previous route',
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: selected > 0 ? () => widget.onSelected(selected - 1) : null,
            ),
            IconButton(
              tooltip: 'Next route',
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: selected < count - 1 ? () => widget.onSelected(selected + 1) : null,
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < count; i++) ...[
                    if (i > 0) const SizedBox(width: _gap),
                    SizedBox(width: _width(constraints.maxWidth), child: _card(i)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _lineName(RouteLeg leg) {
    if (trainNumber(leg) case final number?) return 'Train $number';
    final mode = modeLabel(leg.mode);
    final line = leg.line?.trim() ?? '';
    if (mode.isEmpty) return line.isEmpty ? 'Transit' : line;
    final title = '${mode[0].toUpperCase()}${mode.substring(1)}';
    if (line.isEmpty) return title;
    return line.toLowerCase().startsWith(mode) ? line : '$title $line';
  }

  Widget _card(int index) {
    final route = widget.routes[index];
    final selected = widget.selectedIndex == index;
    final color = selected ? AppColors.amber : AppColors.text;
    final leave = route.leaveAt.subtract(Duration(minutes: widget.bufferMinutes));
    final when = DateUtils.isSameDay(leave, DateTime.now()) ? 'Today ' : '';
    final start = '$when${fmtTime(leave)}';
    final end = fmtTime(route.arriveAt);
    final rides = route.legs.where((l) => l.isTransit).toList();
    final stop = route.legs.where((l) => l.isBreak).firstOrNull;
    final pause = stop == null ? null : '${stop.minutes} min break at ${stop.from}';
    final changes = switch (rides.length) {
      0 => 'Walk only',
      1 => stop == null ? 'Direct' : '1 ride',
      2 => '1 change',
      _ => '${rides.length - 1} changes',
    };
    final details = [
      route.fareLabel,
      changes,
      if (rides.isNotEmpty) route.walkMinutes == 0 ? 'No walk' : '${route.walkMinutes} min walk',
    ].join(' · ');
    final duration = journeyDurationLabel(leave, route.arriveAt);
    final arrivalDay = DateUtils.isSameDay(leave, route.arriveAt) ? null : 'Arrive ${fmtShortDay(route.arriveAt)}';
    final lines = rides.map(_lineName).join(' → ');
    final buffer = widget.bufferMinutes > 0 ? ' including ${widget.bufferMinutes} min buffer' : '';
    void choose() => widget.onSelected(index);

    return Semantics(
      key: ValueKey('route-option-$index'),
      container: true,
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      excludeSemantics: true,
      label:
          'Route ${index + 1} of ${widget.routes.length}. Leave $start. '
          '${arrivalDay ?? "Arrive"} $end. $duration$buffer. ${lines.isEmpty ? '' : '$lines. '}${pause == null ? '' : '$pause. '}$details',
      onTap: choose,
      child: Material(
        color: selected ? AppColors.amber.withValues(alpha: .09) : AppColors.card2,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: selected ? AppColors.amber : AppColors.line, width: 1.5),
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: choose,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked, color: color, size: 17),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        children: [
                          Text(
                            '$start → $end',
                            style: AppText.body(size: 16, w: FontWeight.w700, color: color),
                          ),
                          Text(duration, style: AppText.body(size: 12, w: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ],
                ),
                if (arrivalDay != null) Text(arrivalDay, style: AppText.body(size: 12, color: AppColors.muted)),
                if (rides.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Text.rich(
                    TextSpan(
                      children: [
                        for (final (i, ride) in rides.indexed) ...[
                          if (i > 0) const TextSpan(text: ' → '),
                          TextSpan(
                            text: '● ',
                            style: TextStyle(color: AppColors.forMode(ride.mode)),
                          ),
                          TextSpan(text: _lineName(ride)),
                        ],
                      ],
                    ),
                    style: AppText.body(size: 12.5),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (pause != null) ...[
                  const SizedBox(height: 5),
                  Text(
                    pause,
                    style: AppText.body(size: 13, w: FontWeight.w600, color: AppColors.amber),
                  ),
                ],
                const SizedBox(height: 5),
                Text(details, style: AppText.body(size: 12, color: AppColors.muted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
