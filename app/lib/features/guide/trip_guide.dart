import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../app/widgets.dart';
import '../../core/notifications/nightly_job.dart';
import '../../core/utils/time_utils.dart';
import '../places/ui/add_place_sheet.dart';
import '../plan/ui/add_trip_sheet.dart';
import '../plan/ui/nearby_stops.dart';
import '../plan/ui/route_options.dart';
import '../route/data/route_result.dart';
import '../route/ui/local_trains.dart';

const guideSeenKey = 'trip_guide_seen_v1';
final guideInitiallySeen = Provider<bool>((ref) => false);
final guideSeen = NotifierProvider<GuideSeen, bool>(GuideSeen.new);

class GuideSeen extends Notifier<bool> {
  @override
  bool build() => ref.watch(guideInitiallySeen);

  Future<void> dismiss() async {
    if (state) return;
    state = true;
    try {
      await (await SharedPreferences.getInstance()).setBool(guideSeenKey, true);
    } catch (_) {
      // A storage restriction should never block the planner.
    }
  }
}

enum GuideAction { plan, nearby, trains }

Future<void> showTripGuide(BuildContext context, WidgetRef ref) async {
  final action = await showModalBottomSheet<GuideAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    useRootNavigator: true,
    showDragHandle: false,
    builder: (_) => const TripGuide(),
  );
  if (!context.mounted) return;
  await ref.read(guideSeen.notifier).dismiss();
  if (!context.mounted || action == null) return;
  switch (action) {
    case GuideAction.nearby:
      await showNearbyStops(context);
    case GuideAction.trains:
      await showLocalTrains(context);
    case GuideAction.plan:
      // The shell navigator survives the tab change. Open the real next step
      // from there even when replay started on Settings.
      final overlay = Navigator.of(context).overlay!.context;
      if (!overlay.mounted) return;
      final places = ref.read(placesProvider);
      context.go('/tomorrow');
      if (places.length < 2) {
        await showPlaceSheet(overlay);
      } else {
        await showAddTripSheet(overlay);
      }
  }
}

/// Timetable 20261006, Saturday example. Neither route enters the database,
/// the live-status pipeline, a map, or the background notification worker.
RouteResult _sample(String number, int minute, int arrival) {
  final board = DateTime(2000, 1, 1, 8, minute);
  final end = DateTime(2000, 1, 1, 9, arrival);
  return RouteResult(
    [
      RouteLeg(
        'TRAIN',
        number,
        'Howrah Junction',
        'Bandel Junction',
        end.difference(board).inMinutes,
        null,
        departAt: board,
        arriveAt: end,
      ),
    ],
    board.subtract(const Duration(minutes: 2)),
    end,
  );
}

class TripGuide extends StatefulWidget {
  const TripGuide({super.key});
  @override
  State<TripGuide> createState() => _TripGuideState();
}

class _TripGuideState extends State<TripGuide> {
  static const _titles = ['Set an arrival time', 'Compare your routes', 'Know when to leave', 'Your turn'];
  static const _next = ['See routes', 'View journey', 'Next', 'Plan my trip'];
  static const _buffer = 5;
  final _routes = [_sample('37651', 35, 24), _sample('37221', 20, 20)];
  int _step = 0, _selected = 0;
  bool _early = false;

  void _move(int step) => setState(() => _step = step);

  @override
  Widget build(BuildContext context) {
    final route = _routes[_selected];
    final leg = route.legs.single;
    final leave = fmtTime(route.leaveAt.subtract(const Duration(minutes: _buffer)));
    final by = _early ? '09:30' : '10:00';
    final last = _step == _titles.length - 1;
    return PopScope<GuideAction>(
      canPop: _step == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _step > 0) _move(_step - 1);
      },
      child: FractionallySizedBox(
        heightFactor: .93,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('SAMPLE TRIP  ·  ${_step + 1}/4', style: AppText.eyebrow(AppColors.amber))),
                    TextButton(onPressed: () => Navigator.pop(context), child: const Text('Skip')),
                  ],
                ),
                Row(
                  children: [
                    for (int i = 0; i < _titles.length; i++)
                      Expanded(
                        child: Container(
                          height: 4,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: i <= _step ? AppColors.amber : AppColors.line,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                  ],
                ),
                Expanded(
                  child: ListView(
                    key: ValueKey(_step),
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    children: [
                      Semantics(
                        header: true,
                        liveRegion: true,
                        child: Text(_titles[_step], style: AppText.heading(24)),
                      ),
                      const SizedBox(height: 12),
                      if (_step == 0) ...[
                        Text(
                          'Pick when you need to arrive. Kal Route works backwards to find when to leave.',
                          style: AppText.body(),
                        ),
                        const SizedBox(height: 18),
                        AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _row(Icons.trip_origin, 'Howrah Junction'),
                              const Divider(height: 30),
                              _row(Icons.place_outlined, 'Bandel Junction'),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text('ARRIVE BY', style: AppText.eyebrow()),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final early in [false, true])
                              ChoiceChip(
                                label: Text(early ? '09:30' : '10:00'),
                                selected: _early == early,
                                onSelected: (_) => setState(() => _early = early),
                              ),
                          ],
                        ),
                        _hint('Sample timetable only. Nothing will be saved.'),
                      ],
                      if (_step == 1) ...[
                        Text('Howrah → Bandel by $by', style: AppText.body(w: FontWeight.w700)),
                        _hint('Swipe or tap the arrows. Compare travel time, walking, changes and fares.'),
                        RouteOptions(
                          routes: _routes,
                          selectedIndex: _selected,
                          bufferMinutes: _buffer,
                          onSelected: (i) => setState(() => _selected = i),
                        ),
                        const SizedBox(height: 18),
                        _hint(
                          'Planning a break? Save a third place and choose “Add a stop” to allow 5–120 minutes there.',
                        ),
                      ],
                      if (_step == 2) ...[
                        Text('Howrah → Bandel by $by', style: AppText.body()),
                        _hint(
                          'You have ${DateTime(2000, 1, 1, _early ? 9 : 10, _early ? 30 : 0).difference(route.arriveAt).inMinutes} min to spare.',
                        ),
                        const SizedBox(height: 16),
                        AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('LEAVE AT', style: AppText.eyebrow()),
                              Text(leave, style: AppText.leave(38)),
                              _hint('Includes a 5 min buffer and 2 min to board.'),
                              const Divider(height: 30),
                              _row(Icons.train_outlined, '${fmtTime(leg.departAt!)}   Train ${leg.line}'),
                              const SizedBox(height: 16),
                              _row(Icons.flag_outlined, '${fmtTime(route.arriveAt)}   Bandel Junction'),
                            ],
                          ),
                        ),
                        _hint('These are scheduled times. Check your train before travelling.'),
                      ],
                      if (last) ...[
                        Text(
                          'Save two places, choose Today or Tomorrow, then tap “Plan it” to keep your route.',
                          style: AppText.body(),
                        ),
                        _hint(
                          backgroundJobsSupported
                              ? 'You can enable a nightly reminder in Settings after planning.'
                              : 'Refresh saved trips in the app. Nightly reminders are available in the Android app.',
                        ),
                        const SizedBox(height: 20),
                        Text('OR OPEN A TOOL', style: AppText.eyebrow()),
                        const SizedBox(height: 10),
                        _tool(
                          Icons.near_me_outlined,
                          'Nearby stops',
                          'Use a map pin or one-time location.',
                          GuideAction.nearby,
                        ),
                        const SizedBox(height: 10),
                        _tool(
                          Icons.train_outlined,
                          'Local trains',
                          'Search by station or train number.',
                          GuideAction.trains,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (_step > 0) ...[
                      IconButton(
                        tooltip: 'Back',
                        onPressed: () => _move(_step - 1),
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: FilledButton(
                        onPressed: () => last ? Navigator.pop(context, GuideAction.plan) : _move(_step + 1),
                        child: Text(_next[_step], textAlign: TextAlign.center),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _hint(String text) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Text(text, style: AppText.body(size: 14, color: AppColors.muted)),
  );

  Widget _row(IconData icon, String label) => Row(
    children: [
      Icon(icon, color: AppColors.amber, size: 22),
      const SizedBox(width: 12),
      Expanded(
        child: Text(label, style: AppText.body(size: 16, w: FontWeight.w600)),
      ),
    ],
  );

  Widget _tool(IconData icon, String title, String detail, GuideAction action) => AppCard(
    onTap: () => Navigator.pop(context, action),
    padding: const EdgeInsets.all(14),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_row(icon, title), _hint(detail)]),
  );
}
