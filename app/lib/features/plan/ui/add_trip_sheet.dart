import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../app/widgets.dart';
import '../../../core/api/directions_client.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/utils/time_utils.dart';
import '../../places/data/place.dart';
import '../../route/data/route_result.dart';
import '../../route/data/live_route.dart';
import '../../route/data/local_rail.dart';
import '../../route/data/train_checks.dart';
import '../../route/ui/service_updates.dart';
import 'route_options.dart';
import '../data/trip.dart';
import '../data/trip_planner.dart';

Future<void> showAddTripSheet(BuildContext context, {int? initialFromId}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => FractionallySizedBox(
    heightFactor: .93,
    child: SheetWithFeedback(child: AddTripSheet(initialFromId: initialFromId)),
  ),
);

class AddTripSheet extends ConsumerStatefulWidget {
  const AddTripSheet({super.key, this.initialFromId});
  final int? initialFromId;
  @override
  ConsumerState<AddTripSheet> createState() => _AddTripSheetState();
}

class _AddTripSheetState extends ConsumerState<AddTripSheet> {
  int? fromId, toId, viaId;
  int breakMinutes = 15;
  TimeOfDay arriveBy = const TimeOfDay(hour: 10, minute: 0);
  bool today = false;
  DateTime get day => today ? todayDate() : tomorrowDate();
  RouteResult? preview;
  List<RouteResult> choices = const [];
  List<String> disruptions = const [];
  int selected = 0;
  bool loading = false, saving = false;
  ({Trip trip, Place from, Place to, Place? via})? draft;
  String? error;
  int _req = 0;

  @override
  void initState() {
    super.initState();
    final places = ref.read(placesProvider);
    if (places.length >= 2) {
      final nearby = places.where((p) => p.id == widget.initialFromId).firstOrNull;
      final start = nearby ?? places.first;
      fromId = start.id;
      toId =
          (places.where((p) => p.lat != start.lat || p.lng != start.lng).firstOrNull ??
                  places.firstWhere((p) => p.id != fromId))
              .id;
      if (nearby != null) {
        final now = DateTime.now();
        final target = now.add(const Duration(minutes: 90));
        today = DateUtils.isSameDay(target, now);
        arriveBy = TimeOfDay.fromDateTime(target);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _refreshPreview());
    }
  }

  Trip _draft() {
    final date = day;
    return Trip(
      date: date,
      fromPlaceId: fromId!,
      toPlaceId: toId!,
      viaPlaceId: viaId,
      breakMinutes: viaId == null ? 0 : breakMinutes,
      arriveBy: atTime(date, arriveBy.hour, arriveBy.minute),
    );
  }

  Future<void> _refreshPreview() async {
    if (!mounted || saving) return;
    final req = ++_req;
    setState(() {
      preview = null;
      choices = const [];
      disruptions = const [];
      selected = 0;
      error = null;
      draft = null;
      loading = false;
    });
    if (fromId == null || toId == null || fromId == toId) {
      return;
    }
    final t = _draft();
    if (!t.arriveBy.isAfter(DateTime.now())) {
      setState(() => error = 'Choose a later arrival time or switch to tomorrow.');
      return;
    }
    final places = ref.read(placesProvider);
    final from = places.where((p) => p.id == fromId).firstOrNull;
    final to = places.where((p) => p.id == toId).firstOrNull;
    final via = places.where((p) => p.id == viaId).firstOrNull;
    if (viaId != null && (via == null || viaId == fromId || viaId == toId)) {
      setState(() => error = 'Choose a different place for your stop or remove it.');
      return;
    }
    if (from == null || to == null || (from.lat == to.lat && from.lng == to.lng)) {
      setState(() => error = 'Choose two different pins.');
      return;
    }
    setState(() => loading = true);
    draft = (trip: t, from: from, to: to, via: via);
    try {
      List<RouteResult> options = const [];
      final r = await planTrip(
        t,
        from: from,
        to: to,
        via: via,
        client: ref.read(directionsProvider),
        prefs: ref.read(prefsProvider),
        onOptions: (results) => options = results,
        onDisruptions: (reasons) {
          if (mounted && req == _req) disruptions = reasons;
        },
      );
      if (!mounted || req != _req) return;
      setState(() {
        choices = options;
        preview = r;
        loading = false;
        error = r != null
            ? null
            : via == null
            ? 'No route found for this arrival time. You can still save the trip.'
            : 'No route fits this stop and break. Try a later arrival or a shorter break.';
        if (r == null && via != null) draft = null;
      });
    } catch (e) {
      if (!mounted || req != _req) return;
      setState(() {
        loading = false;
        error = routeError(e);
        if (via != null || e is DirectionsException && e.status == 'DISRUPTED') draft = null;
      });
    }
  }

  void _choose(int i) {
    final t = draft!.trip;
    final route = choices[i].asChosen();
    applyRoute(t, route, ref.read(prefsProvider), t.routeSource!, t.routeFetchedAt!);
    setState(() {
      selected = i;
      preview = route;
    });
  }

  Future<void> _save() async {
    final current = draft;
    if (saving || loading || current == null) return;
    final now = DateTime.now();
    if (current.trip.date != day ||
        !current.trip.arriveBy.isAfter(now) ||
        (current.trip.leaveAt?.isBefore(now) ?? false)) {
      await _refreshPreview();
      return;
    }
    setState(() => saving = true);
    try {
      final client = ref.read(directionsProvider);
      if (client is GtfsClient && preview != null && client.realtimeUrl.isNotEmpty) {
        final live = await client.updates();
        if (!mounted) return;
        if (disruption(preview!, live, current.trip.arriveBy, DateTime.now()) != null) {
          setState(() => saving = false);
          await _refreshPreview();
          return;
        }
      }
      final checks = ref.read(trainChecksProvider);
      if (preview != null &&
          (awaitingTrain(preview!, checks) || trainRisk(preview!, current.trip.arriveBy, checks, DateTime.now()))) {
        setState(() => saving = false);
        return;
      }
      await ref.read(planActionsProvider).addTrip(current.trip, from: current.from, to: current.to, via: current.via);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = e is DirectionsException ? routeError(e) : 'Could not save the trip. Try again.';
        if (e is DirectionsException) {
          draft = null;
          preview = null;
          choices = const [];
          selected = 0;
        }
      });
    }
  }

  void _shift(int minutes) {
    final shifted = atTime(day, arriveBy.hour, arriveBy.minute).add(Duration(minutes: minutes));
    final last = atTime(tomorrowDate(), 23, 59);
    final target = shifted.isAfter(last)
        ? last
        : shifted.isBefore(todayDate())
        ? todayDate()
        : shifted;
    setState(() {
      today = DateUtils.isSameDay(target, todayDate());
      arriveBy = TimeOfDay.fromDateTime(target);
    });
    _refreshPreview();
  }

  TimeOfDay _todayTarget() {
    final now = DateTime.now();
    final target = now.add(const Duration(minutes: 90));
    return todayDate(target) == todayDate(now) ? TimeOfDay.fromDateTime(target) : const TimeOfDay(hour: 23, minute: 59);
  }

  void _changeDay(bool value) {
    if (today == value) return;
    setState(() {
      today = value;
      if (today) arriveBy = _todayTarget();
    });
    _refreshPreview();
  }

  @override
  Widget build(BuildContext context) {
    final places = ref.watch(placesProvider);
    final stops = places.where((p) => p.id != fromId && p.id != toId).toList();
    final prefs = ref.watch(prefsProvider);
    final leave = preview?.leaveAt.subtract(Duration(minutes: prefs.bufferMinutes));
    ref.listen(tomorrowProvider, (prev, next) {
      if (prev != next) _refreshPreview();
    });
    final checks = ref.watch(trainChecksProvider);
    final checking = preview != null && awaitingTrain(preview!, checks);
    final risk = preview != null && trainRisk(preview!, draft!.trip.arriveBy, checks, DateTime.now());
    final valid = !saving && !loading && !checking && !risk && draft != null;

    return AbsorbPointer(
      absorbing: saving,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Plan a trip', style: AppText.heading(22)),
              _label('FROM'),
              _chips(places, fromId, (id) {
                setState(() => fromId = id);
                _refreshPreview();
              }),
              _label('TO'),
              _chips(places, toId, (id) {
                setState(() => toId = id);
                _refreshPreview();
              }),
              if (viaId != null) ...[
                _label('STOP AT'),
                _chips(stops, viaId, (id) {
                  setState(() => viaId = id);
                  _refreshPreview();
                }),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Minimum break', style: AppText.body(size: 13)),
                    IconButton(
                      tooltip: 'Shorten break by 5 min',
                      icon: const Icon(Icons.remove),
                      onPressed: breakMinutes <= 5
                          ? null
                          : () {
                              setState(() => breakMinutes -= 5);
                              _refreshPreview();
                            },
                    ),
                    Text('$breakMinutes min', style: AppText.body(w: FontWeight.w700)),
                    IconButton(
                      tooltip: 'Extend break by 5 min',
                      icon: const Icon(Icons.add),
                      onPressed: breakMinutes >= 120
                          ? null
                          : () {
                              setState(() => breakMinutes += 5);
                              _refreshPreview();
                            },
                    ),
                  ],
                ),
              ],
              TextButton.icon(
                key: const Key('toggle-trip-stop'),
                icon: Icon(viaId == null ? Icons.add_location_alt_outlined : Icons.close, size: 18),
                label: Text(viaId == null ? 'Add a stop' : 'Remove stop'),
                onPressed: () {
                  if (viaId == null && stops.isEmpty) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('Save a third pin in Places to add a stop.')));
                    return;
                  }
                  setState(() => viaId = viaId == null ? stops.first.id : null);
                  _refreshPreview();
                },
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(label: const Text('Today'), selected: today, onSelected: (_) => _changeDay(true)),
                  ChoiceChip(label: const Text('Tomorrow'), selected: !today, onSelected: (_) => _changeDay(false)),
                ],
              ),
              _label('ARRIVE BY · ${fmtShortDay(day).toUpperCase()}'),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                decoration: BoxDecoration(color: AppColors.card2, borderRadius: BorderRadius.circular(14)),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    InkWell(
                      onTap: () async {
                        final t = await showTimePicker(context: context, initialTime: arriveBy);
                        if (mounted && t != null) {
                          setState(() => arriveBy = t);
                          _refreshPreview();
                        }
                      },
                      child: Text(
                        '${arriveBy.hour}:${arriveBy.minute.toString().padLeft(2, '0')}',
                        style: AppText.body(size: 30, w: FontWeight.w700),
                      ),
                    ),
                    Wrap(spacing: 6, children: [_stepBtn('−15', () => _shift(-15)), _stepBtn('+15', () => _shift(15))]),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (disruptions.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  initiallyExpanded: choices.isEmpty,
                  title: Text('Routes excluded at last check', style: AppText.body(color: AppColors.amber)),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [for (final reason in disruptions) Text(reason, style: AppText.body(size: 13))],
                ),
              if (choices.length > 1) ...[
                RouteOptions(
                  routes: choices,
                  selectedIndex: selected,
                  onSelected: _choose,
                  bufferMinutes: prefs.bufferMinutes,
                ),
                const SizedBox(height: 10),
              ],
              _previewCard(leave),
              if (preview != null) ServiceUpdates(route: preview!, arriveBy: draft!.trip.arriveBy),
              if (risk) ...[
                Text(
                  'Choose another route or change the arrival time before saving.',
                  style: AppText.body(color: AppColors.amber),
                ),
                if (choices.indexWhere(
                      (r) => !trainRisk(r, draft!.trip.arriveBy, checks, DateTime.now()) && !awaitingTrain(r, checks),
                    )
                    case final i when i >= 0)
                  TextButton.icon(
                    onPressed: () => _choose(i),
                    icon: const Icon(Icons.alt_route),
                    label: Text('View route ${i + 1}'),
                  ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: valid ? _save : null,
                child: Text(
                  saving
                      ? 'Saving…'
                      : checking
                      ? 'Checking train…'
                      : draft != null && draft?.trip.cachedRouteJson == null && error != null
                      ? 'Save without route'
                      : 'Plan it',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _previewCard(DateTime? leave) {
    if (fromId != null && fromId == toId) {
      return _box(Text('Pick two different places', style: AppText.body(color: AppColors.muted)));
    }
    if (loading && preview == null) {
      return _box(
        const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    if (error != null) {
      return _box(
        Column(
          children: [
            Text(error!, style: AppText.body(color: AppColors.amber)),
            TextButton(onPressed: _refreshPreview, child: const Text('Try again')),
          ],
        ),
      );
    }
    final r = preview;
    if (r == null) return const SizedBox.shrink();
    final transit = r.legs.where((l) => l.isTransit).toList();
    return _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(fmtTime(leave!), style: AppText.leave(26)),
              Text(leave.isBefore(tomorrowDate()) ? 'LEAVE TODAY' : 'LEAVE', style: AppText.eyebrow(AppColors.amber)),
              Text('arrive ${fmtTime(r.arriveAt)}', style: AppText.body(size: 13)),
            ],
          ),
          Text(
            '${journeyDurationLabel(leave, r.arriveAt)} · ${r.fareLabel}',
            style: AppText.body(size: 13, color: AppColors.muted),
          ),
          for (final stop in r.legs.where((l) => l.isBreak))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '${stop.from} · ${fmtTime(stop.departAt!)}–${fmtTime(stop.arriveAt!)}'
                '${DateUtils.isSameDay(stop.departAt, stop.arriveAt) ? "" : " next day"}'
                ' · ${stop.minutes} min break'
                '${stop.arriveAt!.difference(stop.departAt!).inMinutes > stop.minutes ? " + ${stop.arriveAt!.difference(stop.departAt!).inMinutes - stop.minutes} min spare" : ""}',
                style: AppText.body(size: 13, w: FontWeight.w600, color: AppColors.amber),
              ),
            ),
          const SizedBox(height: 10),
          ModeBar(legs: r.legs.where((leg) => !leg.isBreak).toList()),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              for (final l in transit)
                ModeDot(
                  mode: l.mode,
                  label: '${l.mode == "TRAIN" ? boardingLabel(l) : l.line ?? modeLabel(l.mode)} → ${l.to}',
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Leave time includes your ${ref.read(prefsProvider).bufferMinutes} min buffer · ${sourceLabel(draft?.trip.routeSource)}',
            style: AppText.body(size: 12, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  Widget _box(Widget child) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: AppColors.card2, borderRadius: BorderRadius.circular(16)),
    child: child,
  );

  Widget _label(String s) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 10),
    child: Text(s, style: AppText.eyebrow()),
  );

  Widget _stepBtn(String label, VoidCallback onTap) => Material(
    color: AppColors.bg,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          label,
          style: AppText.body(size: 13, w: FontWeight.w600, color: AppColors.muted),
        ),
      ),
    ),
  );

  Widget _chips(List<Place> places, int? selected, ValueChanged<int> onPick) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [for (final p in places) _PlaceChip(place: p, selected: p.id == selected, onTap: () => onPick(p.id))],
  );
}

class _PlaceChip extends StatelessWidget {
  const _PlaceChip({required this.place, required this.selected, required this.onTap});
  final Place place;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: selected ? AppColors.amber.withValues(alpha: 0.12) : AppColors.card2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: selected ? AppColors.amber : Colors.transparent, width: 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(place.emoji, style: const TextStyle(fontSize: 15)),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              place.name,
              overflow: TextOverflow.ellipsis,
              style: AppText.body(size: 14, w: FontWeight.w600, color: selected ? AppColors.amber : AppColors.text),
            ),
          ),
        ],
      ),
    ),
  );
}
