import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme.dart';
import '../../../core/utils/time_utils.dart';
import '../../journey/ui/journey_screen.dart';
import '../../places/data/place.dart';
import '../../route/data/local_rail.dart';
import '../../route/data/route_result.dart';
import '../../route/data/timeline.dart';
import '../../route/ui/route_detail_screen.dart';
import '../../route/ui/service_updates.dart';
import '../data/comparison.dart';

String _duration(int n) => n < 60 ? '$n min' : '${n ~/ 60}h ${n % 60}m';
String _lines(RouteResult r) => r.walkOnly
    ? 'Walk'
    : r.legs
          .where((l) => l.isTransit)
          .map(
            (leg) => switch (leg.mode) {
              'AUTO' => 'Auto to ${leg.to}',
              'TRAIN' => boardingLabel(leg),
              _ => leg.line ?? leg.mode,
            },
          )
          .join(' → ');
String _window(DateTime a, DateTime b) => DateUtils.isSameDay(a, b)
    ? '${fmtTime(a)} → ${fmtTime(b)}'
    : '${fmtShortDay(a)} ${fmtTime(a)} → ${fmtShortDay(b)} ${fmtTime(b)}';

class CompareResults extends StatelessWidget {
  const CompareResults({
    super.key,
    required this.comparisons,
    required this.by,
    required this.together,
    required this.origin,
    required this.fromGps,
  });
  final List<Comparison> comparisons;
  final bool together, fromGps;
  final Place origin;
  final DateTime by;

  @override
  Widget build(BuildContext context) {
    final active = comparisons.where((c) => c.problem == null).length;
    final settings = comparisons.first.settings;
    return Scaffold(
      appBar: AppBar(title: Text(together ? 'Visit orders' : 'Separate trips')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 630),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 30),
              children: [
                Text(origin.name, style: AppText.heading(22)),
                Text('${fmtDayHeader(by)} · ${together ? "Last arrival" : "Arrive"} by ${fmtTime(by)}'),
                const SizedBox(height: 10),
                Text(
                  '$active of ${comparisons.length} available · ${settings.priority.label} · ${settings.buffer} min buffer',
                  style: AppText.body(color: AppColors.amber),
                ),
                const SizedBox(height: 6),
                Text(
                  together
                      ? 'Total includes every visit, including the last. No return trip.'
                      : 'Each trip starts at the same place.',
                  style: AppText.body(),
                ),
                if (settings.speed != 4.5 || settings.roadPercent > 0)
                  const Text(
                    'Extra minutes are an allowance. The times below stay on the timetable. A missed connection may add more time.',
                  ),
                const SizedBox(height: 10),
                for (int i = 0; i < comparisons.length; i++)
                  _PlanCard(origin: origin, item: comparisons[i], first: i == 0 && together, fromGps: fromGps),
                OutlinedButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.tune),
                  label: const Text('Adjust comparison'),
                ),
                const SizedBox(height: 8),
                Text(
                  'Walking distances and service intervals are estimates. Check the stop and direction before boarding. Maps opens only on a tap and receives the selected pins.',
                  style: AppText.body(size: 12, color: AppColors.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.origin, required this.item, required this.first, required this.fromGps});
  final Place origin;
  final Comparison item;
  final bool first, fromGps;

  @override
  Widget build(BuildContext context) {
    final problem = item.problem;
    final many = item.sections.length > 1;
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: first && problem == null ? AppColors.bus : AppColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (first && problem == null) Text('TOP MATCH', style: AppText.eyebrow(AppColors.bus)),
            Text(item.order.map((v) => v.place.name).join(' → '), style: AppText.heading(19)),
            const SizedBox(height: 6),
            if (problem != null)
              Text(problem)
            else ...[
              Text(_window(item.leave, item.finish), style: AppText.leave(22)),
              if (item.finish != item.arrive)
                Text(
                  'Scheduled arrival ${fmtTime(item.arrive)} · ${item.extra > 0 ? "Estimated finish" : "Finish"} ${fmtTime(item.finish)}',
                  style: AppText.body(size: 13),
                ),
              Text(
                '${_duration(item.minutes)} total · ${item.walking} min walk · ${item.transfers} ${item.transfers == 1 ? "change" : "changes"}',
                style: AppText.body(),
              ),
              Text(
                '${item.road} min by road · ${item.fare == null ? "Fare unavailable" : "₹${item.fare}"}',
                style: AppText.body(size: 13, color: AppColors.muted),
              ),
              if (item.extra > 0)
                Text(
                  'Includes ${item.extra} extra min for pace and road delays.',
                  style: AppText.body(size: 13, color: AppColors.amber),
                ),
              for (final section in item.sections) ...[
                const Divider(height: 22),
                if (many)
                  Text(
                    '${section.visit.place.name} · ${fmtTime(section.best.arriveAt)} · stay ${section.visit.minutes} min',
                    style: AppText.body(w: FontWeight.bold),
                  ),
                Text(_lines(section.best)),
                if (tightTransfer(section.best) case final alert?)
                  Text(alert, style: AppText.body(color: AppColors.amber)),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.route_outlined, size: 16),
                    onPressed: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => _Details(
                          section: section,
                          settings: item.settings,
                          first: section == item.sections.first,
                          linked: many,
                        ),
                      ),
                    ),
                    label: Text(many ? 'See leg & start journey' : 'See routes (${section.options.length})'),
                  ),
                ),
              ],
            ],
            Wrap(
              spacing: 10,
              children: [
                if (item.order.length == 1)
                  TextButton(onPressed: () => _maps(context, 'transit'), child: const Text('Transit in Maps')),
                TextButton(onPressed: () => _maps(context, 'driving'), child: const Text('Road traffic')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _maps(BuildContext context, String mode) async {
    String pin(Place p) => '${p.lat},${p.lng}';
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'travelmode': mode,
      if (!fromGps) 'origin': pin(origin),
      'destination': pin(item.order.last.place),
      if (item.order.length > 1) 'waypoints': item.order.take(item.order.length - 1).map((v) => pin(v.place)).join('|'),
    });
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication, webOnlyWindowName: '_blank')) return;
    } catch (_) {}
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open Maps.')));
    }
  }
}

class _Details extends StatefulWidget {
  const _Details({required this.section, required this.settings, required this.first, required this.linked});
  final CompareSection section;
  final CompareSettings settings;
  final bool first, linked;
  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> {
  int index = 0;
  @override
  Widget build(BuildContext context) {
    final section = widget.section;
    final settings = widget.settings;
    final route = section.options[index];
    final buffer = widget.first ? settings.buffer : 0;
    final leave = route.leaveAt.subtract(Duration(minutes: buffer));
    return Scaffold(
      appBar: AppBar(title: Text(section.visit.place.name)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 630),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Text('From ${section.from.name}', style: AppText.heading(18)),
                if (!widget.linked && section.options.length > 1) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (int i = 0; i < section.options.length; i++)
                        ChoiceChip(
                          label: Text('Route ${i + 1}'),
                          selected: i == index,
                          showCheckmark: false,
                          onSelected: (_) => setState(() => index = i),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text(_window(leave, route.arriveAt), style: AppText.leave(24)),
                Text(_lines(route), style: AppText.heading(18)),
                Text(
                  '${route.totalMinutes + buffer + settings.extra(route)} min · ${settings.walk(route)} min walk · ${route.fareLabel}',
                ),
                if (settings.extra(route) > 0)
                  Text('Includes ${settings.extra(route)} extra min. Times below follow the base schedule.'),
                if (tightTransfer(route) case final warning?)
                  Text(warning, style: AppText.body(color: AppColors.amber)),
                const SizedBox(height: 14),
                FilledButton.icon(
                  icon: const Icon(Icons.navigation_outlined),
                  label: const Text('Start journey'),
                  onPressed: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => JourneyScreen(
                        route: route,
                        from: section.from,
                        to: section.visit.place,
                        deadline: section.deadline,
                      ),
                    ),
                  ),
                ),
                if (widget.linked)
                  const Text('Follow this section, then return to the comparison to start the next one.'),
                const SizedBox(height: 12),
                ServiceUpdates(key: ValueKey(route), route: route, arriveBy: section.deadline),
                const SizedBox(height: 12),
                TimelineView(
                  timeline: buildTimeline(
                    route: route,
                    leaveAt: leave,
                    bufferMinutes: buffer,
                    startName: section.from.name,
                    endName: section.visit.place.name,
                    arriveBy: section.deadline,
                  ),
                  progress: 1,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
