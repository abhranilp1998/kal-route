import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/geo/location_service.dart';
import '../../../core/utils/time_utils.dart';
import '../../places/data/place.dart';
import '../../places/ui/map_picker_screen.dart';
import '../../plan/data/trip_planner.dart';
import '../data/comparison.dart';
import 'compare_results.dart';

Future<void> openCompareTrips(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push<void>(MaterialPageRoute(builder: (_) => const CompareScreen()));

class CompareScreen extends ConsumerStatefulWidget {
  const CompareScreen({super.key});
  @override
  ConsumerState<CompareScreen> createState() => _CompareState();
}

class _CompareState extends ConsumerState<CompareScreen> {
  Place? start;
  final stops = <Visit>[];
  bool together = false;
  DateTime day = tomorrowDate();
  TimeOfDay time = const TimeOfDay(hour: 11, minute: 30);
  bool manualTime = false;
  Priority priority = Priority.time;
  int? limit;
  int maxChanges = 2, delay = 0;
  late int buffer;
  double speed = 4.5;
  String? error, busy;
  int request = 0;
  late final AppLifecycleListener listener;
  bool usingGps = false;
  DateTime? locatedAt;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(prefsProvider);
    if (prefs.avoidLongWalks) limit = 15;
    buffer = prefs.bufferMinutes;
    if (prefs.priority == 'least_changes') priority = Priority.changes;
    listener = AppLifecycleListener(
      onHide: () {
        if (usingGps) {
          _edit(() {
            start = null;
            usingGps = false;
          });
        }
      },
    );
  }

  @override
  void dispose() {
    listener.dispose();
    super.dispose();
  }

  void _edit(VoidCallback action) {
    request++;
    setState(() {
      busy = error = null;
      action();
    });
  }

  Future<void> _here() async {
    final token = ++request;
    setState(() {
      start = null;
      usingGps = true;
      busy = 'Getting one location fix…';
      error = null;
    });
    try {
      final point = await ref.read(locationServiceProvider).current();
      if (!mounted || token != request) return;
      setState(() {
        locatedAt = DateTime.now();
        start = Place(name: 'My location', lat: point.lat, lng: point.lng);
      });
    } catch (e) {
      if (mounted && token == request) {
        setState(() {
          usingGps = false;
          error = e is LocationUnavailable ? e.message : 'Choose a saved place or a pin.';
        });
      }
    } finally {
      if (mounted && token == request) setState(() => busy = null);
    }
  }

  Future<void> _place(int index) async {
    final places = ref.read(placesProvider);
    final selected = await showModalBottomSheet<Place>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * .78),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(14),
            children: [
              Text(index < 0 ? 'Starting point' : 'Destination', style: AppText.heading(21)),
              ListTile(
                leading: const Icon(Icons.map_outlined),
                title: const Text('Search or pick on map'),
                onTap: () async {
                  final point = await openMapPicker(sheet);
                  if (point != null && sheet.mounted) {
                    Navigator.pop(
                      sheet,
                      Place(
                        name: point.address ?? (index < 0 ? 'Starting pin' : 'Stop ${index + 1}'),
                        lat: point.lat,
                        lng: point.lng,
                      ),
                    );
                  }
                },
              ),
              for (final place in places)
                ListTile(
                  leading: Text(place.emoji),
                  title: Text(place.name),
                  subtitle: place.address == null ? null : Text(place.address!),
                  onTap: () => Navigator.pop(sheet, place),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    _edit(() {
      if (index < 0) {
        start = selected;
        usingGps = false;
      } else if (index == stops.length) {
        stops.add((place: selected, minutes: 30));
      } else {
        stops[index] = (place: selected, minutes: stops[index].minutes);
      }
    });
  }

  // Public landmarks are a shortcut, never written to the place database.
  void _example() => _edit(() {
    stops.addAll([
      (place: Place(name: 'South City Mall', lat: 22.5014, lng: 88.36175), minutes: 45),
      (place: Place(name: 'Gariahat Market', lat: 22.51951, lng: 88.36610), minutes: 30),
      (place: Place(name: 'Park Street Metro', lat: 22.555128, lng: 88.350044), minutes: 30),
    ]);
  });

  Future<void> _compare() async {
    if (start == null || stops.isEmpty || busy != null) return;
    final by = atTime(day, time.hour, time.minute);
    if (!by.isAfter(DateTime.now()) || day.isBefore(todayDate())) {
      setState(() => error = 'Choose a later arrival today or tomorrow.');
      return;
    }
    final origin = start!;
    final fromGps = usingGps;
    final pins = [origin, ...stops.map((s) => s.place)];
    for (var i = 1; i < pins.length; i++) {
      if (pins.take(i).any((p) => samePin(p, pins[i]))) {
        setState(() => error = 'Each place needs a different pin. Check ${pins[i].name}.');
        return;
      }
    }
    final token = ++request;
    final client = ref.read(directionsProvider);
    if (client is! GtfsClient) {
      setState(() => error = 'Select the timetable provider to compare trips.');
      return;
    }
    final config = CompareSettings(
      priority: priority,
      walkLimit: limit,
      changeLimit: maxChanges,
      buffer: buffer,
      speed: speed,
      roadPercent: delay,
    );
    setState(() {
      busy = 'Checking the timetable…';
      error = null;
    });
    try {
      final choices = await compareTrips(
        source: client,
        origin: origin,
        destinations: List.of(stops),
        together: together,
        by: by,
        settings: config,
        clock: DateTime.now,
        cancelled: () => !mounted || request != token,
        progress: (done, count) {
          if (mounted && token == request) setState(() => busy = 'Compared $done of $count');
        },
      );
      if (!mounted || token != request || choices.isEmpty) return;
      setState(() => busy = null);
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              CompareResults(comparisons: choices, by: by, together: together, origin: origin, fromGps: fromGps),
        ),
      );
    } catch (e) {
      if (mounted && request == token) setState(() => error = routeError(e));
    } finally {
      if (mounted && request == token && busy != null) setState(() => busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(tomorrowProvider);
    final today = todayDate(), tomorrow = tomorrowDate();
    final enabled = start != null && stops.isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Compare trips')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 630),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
                    children: [
                      Row(
                        children: [
                          Expanded(child: _mode('Separate trips', false)),
                          const SizedBox(width: 8),
                          Expanded(child: _mode('All orders', true)),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        together
                            ? 'Visit each destination once. Compare every order, including time at the last stop.'
                            : 'Compare up to three trips from the same starting point.',
                        style: AppText.body(color: AppColors.muted),
                      ),
                      const SizedBox(height: 20),
                      Text('FROM', style: AppText.eyebrow(AppColors.amber)),
                      if (start != null)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(start!.name),
                          subtitle: usingGps && locatedAt != null ? Text('Checked at ${fmtTime(locatedAt!)}') : null,
                          trailing: IconButton(
                            tooltip: 'Clear start',
                            onPressed: () => _edit(() {
                              start = null;
                              usingGps = false;
                            }),
                            icon: const Icon(Icons.close),
                          ),
                        ),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: busy == null ? _here : null,
                            icon: const Icon(Icons.my_location, size: 17),
                            label: Text(usingGps && start != null ? 'Refresh location' : 'Use my location'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _place(-1),
                            icon: const Icon(Icons.place_outlined, size: 17),
                            label: const Text('Place or pin'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(child: Text('DESTINATIONS', style: AppText.eyebrow(AppColors.amber))),
                          if (stops.isNotEmpty)
                            TextButton(onPressed: () => _edit(stops.clear), child: const Text('Clear all')),
                        ],
                      ),
                      if (stops.isEmpty) ...[
                        const SizedBox(height: 8),
                        Card(
                          color: AppColors.card,
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            onTap: _example,
                            title: const Text('Use Kolkata outing'),
                            subtitle: const Text('South City Mall → Gariahat Market → Park Street Metro'),
                            trailing: const Icon(Icons.add_circle_outline, color: AppColors.amber),
                          ),
                        ),
                      ],
                      for (int i = 0; i < stops.length; i++) _stop(i),
                      if (stops.length < 3)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => _place(stops.length),
                            icon: const Icon(Icons.add),
                            label: const Text('Choose destination'),
                          ),
                        ),
                      const SizedBox(height: 14),
                      Text(together ? 'ARRIVE AT LAST STOP BY' : 'ARRIVE BY', style: AppText.eyebrow(AppColors.amber)),
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final d in [today, tomorrow])
                            ChoiceChip(
                              label: Text(d == today ? 'Today' : 'Tomorrow'),
                              showCheckmark: false,
                              selected: day == d,
                              onSelected: (_) => _edit(() => day = d),
                            ),
                          OutlinedButton(
                            onPressed: () async {
                              final t = await showTimePicker(context: context, initialTime: time);
                              if (t != null && mounted) {
                                _edit(() {
                                  time = t;
                                  manualTime = true;
                                });
                              }
                            },
                            child: Text(time.format(context)),
                          ),
                        ],
                      ),
                      Text('${fmtDayHeader(day)} · device time', style: AppText.body(size: 12, color: AppColors.muted)),
                      const SizedBox(height: 12),
                      _pick('Prioritise', priority, {for (final p in Priority.values) p: p.label}, (v) => priority = v),
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: const Text('Walking, delays & transfers'),
                        children: [
                          _pick('Walk limit per trip section', limit ?? 0, {
                            0: 'No limit',
                            for (final n in [10, 15, 20, 25, 30, 45, 60]) n: '$n min',
                          }, (v) => limit = v == 0 ? null : v),
                          _pick('Changes per section', maxChanges, {
                            0: 'Direct only',
                            1: 'Up to 1',
                            2: 'Up to 2',
                          }, (v) => maxChanges = v),
                          _pick('Leave early', buffer, {
                            for (final n in {0, 5, 10, 15, 20, 30, 45, 60, buffer}) n: '$n min',
                          }, (v) => buffer = v),
                          _pick('Walking speed', speed, {
                            4.5: '4.5 km/h',
                            3.5: '3.5 km/h',
                            3.0: '3 km/h',
                          }, (v) => speed = v),
                          _pick('Extra bus & auto time', delay, {
                            0: 'None',
                            15: '+15%',
                            30: '+30%',
                            50: '+50%',
                          }, (v) => delay = v),
                          const Text(
                            'Extra time is a planning allowance. Traffic and missed connections can change the result.',
                          ),
                        ],
                      ),
                      Text(
                        'Timetable estimates. Your location stays in this session. Trips and places are unchanged.',
                        style: AppText.body(size: 12, color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                  child: Column(
                    children: [
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(error!, style: AppText.body(color: AppColors.amber)),
                        ),
                      if (busy != null) ...[
                        const LinearProgressIndicator(),
                        TextButton(onPressed: () => _edit(() {}), child: Text('$busy · Cancel')),
                      ] else
                        FilledButton.icon(
                          onPressed: enabled ? _compare : null,
                          icon: const Icon(Icons.compare_arrows),
                          label: Text(
                            !enabled
                                ? start == null
                                      ? 'Choose a start'
                                      : 'Add a destination'
                                : together && stops.length == 3
                                ? 'Compare 6 orders'
                                : 'Compare routes',
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _mode(String label, bool all) => OutlinedButton(
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      backgroundColor: all == together ? AppColors.amber : AppColors.card,
      foregroundColor: all == together ? AppColors.onAmber : AppColors.text,
    ),
    onPressed: () => _edit(() {
      together = all;
      if (!manualTime) time = all ? const TimeOfDay(hour: 14, minute: 0) : const TimeOfDay(hour: 11, minute: 30);
    }),
    child: Text(label, textAlign: TextAlign.center),
  );

  Widget _stop(int i) {
    final stop = stops[i];
    return Column(
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Text('${i + 1}', style: AppText.heading(18)),
          title: Text(stop.place.name),
          onTap: () => _place(i),
          trailing: IconButton(
            tooltip: 'Remove ${stop.place.name}',
            onPressed: () => _edit(() => stops.removeAt(i)),
            icon: const Icon(Icons.close),
          ),
        ),
        if (together)
          _pick('Visit length', stop.minutes, {
            for (final m in [0, 5, 10, 15, 20, 25, 30, 45, 60, 75, 90, 120, 150, 180]) m: '$m min',
          }, (v) => stops[i] = (place: stop.place, minutes: v)),
      ],
    );
  }

  Widget _pick<T>(String label, T value, Map<T, String> options, ValueChanged<T> change) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label, contentPadding: const EdgeInsets.fromLTRB(14, 6, 12, 0)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          isExpanded: true,
          value: value,
          items: [for (final e in options.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) {
            if (v != null) _edit(() => change(v));
          },
        ),
      ),
    ),
  );
}
