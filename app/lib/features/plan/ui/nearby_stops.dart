import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../app/widgets.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/geo/coordinates.dart';
import '../../../core/geo/location_service.dart';
import '../../../core/geo/walk_links.dart' show Point;
import '../../../core/utils/time_utils.dart';
import '../../places/data/place.dart';
import '../../places/ui/map_picker_screen.dart';
import '../../route/ui/local_trains.dart';
import '../data/nearby_stops.dart';
import '../data/nearby_prefetch.dart';
import 'add_trip_sheet.dart';
import 'nearby_prefetch.dart';

Future<void> showNearbyStops(BuildContext context) async {
  final start = await showModalBottomSheet<int>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _NearbySheet(),
  );
  if (start != null && context.mounted) await showAddTripSheet(context, initialFromId: start);
}

class _NearbySheet extends ConsumerStatefulWidget {
  const _NearbySheet();
  @override
  ConsumerState<_NearbySheet> createState() => _NearbySheetState();
}

class _NearbySheetState extends ConsumerState<_NearbySheet> {
  List<NearbyStop>? _results;
  String? _status, _problem, _origin, _mode, _saving, _saveError;
  int _limit = 8;
  bool _manual = false;
  late final AppLifecycleListener _lifecycle;
  Timer? _expiry;
  Object? _gpsRequest;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _forgetLocation);
  }

  void _cancelLocation() {
    _expiry?.cancel();
    _expiry = null;
    _gpsRequest = null;
  }

  void _forgetLocation() {
    if (_gpsRequest == null || !mounted) return;
    _cancelLocation();
    setState(() {
      _results = null;
      _origin = null;
      _status = null;
      _mode = null;
      _saveError = null;
      _problem = 'Location cleared. Use your location again or choose a pin.';
      _limit = 8;
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _cancelLocation();
    super.dispose();
  }

  Future<void> _find({Place? saved, bool map = false}) async {
    if (_status != null) return;
    final client = ref.read(directionsProvider);
    if (client is! GtfsClient) {
      setState(() => _problem = 'Use the Kolkata timetable to find nearby stops.');
      return;
    }
    _cancelLocation();
    final request = saved == null && !map ? Object() : null;
    _gpsRequest = request;
    bool active() => mounted && (request == null || identical(request, _gpsRequest));
    setState(() {
      // Manual lookup failures belong to this sheet even if a previous
      // automatic read failed or expired.
      _manual = true;
      _problem = null;
      _status = map
          ? 'Choose a pin'
          : saved == null
          ? 'Finding your location…'
          : 'Loading timetable…';
    });
    try {
      final Point point;
      if (saved != null) {
        point = (lat: saved.lat, lng: saved.lng);
      } else if (map) {
        final pin = await openMapPicker(context);
        if (pin == null) return;
        point = (lat: pin.lat, lng: pin.lng);
      } else {
        point = await ref.read(locationServiceProvider).current();
      }
      if (!mounted || !active() || ModalRoute.of(context)?.isCurrent != true) return;
      if (!validCoordinates(point.lat, point.lng)) throw LocationUnavailable('Invalid location. Try another pin.');
      if (request != null) _expiry = Timer(LocationService.lifetime, _forgetLocation);
      final source = saved?.name ?? (map ? 'Map pin' : 'Location checked at ${fmtTime(DateTime.now())}');
      setState(() => _status = 'Searching the timetable…');
      final feed = await client.schedule();
      if (!active()) return;
      final matches = nearbyStops(feed, point);
      setState(() {
        _results = matches;
        _origin = source;
        _mode = null;
        _limit = 8;
      });
    } catch (e) {
      if (active()) {
        _cancelLocation();
        setState(() {
          _status = null;
          _problem = e is LocationUnavailable ? e.message : feedMessage(e);
        });
      }
    } finally {
      if (active()) setState(() => _status = null);
    }
  }

  Future<void> _save(NearbyStop result) async {
    if (_saving != null) return;
    final stop = result.stop;
    setState(() {
      _saving = stop.id;
      _saveError = null;
    });
    try {
      // Save only the public stop. The user's search origin is never stored.
      final places = ref.read(placeRepoProvider);
      await ref.read(databaseProvider).transaction(() async {
        if ((await places.all()).any((p) => _samePin(p, stop))) return;
        final name = StringBuffer();
        for (final character in stop.name.characters) {
          if (name.length + character.length > 59 && stop.name.length > 60) {
            name.write('…');
            break;
          }
          name.write(character);
        }
        final emoji = switch (result.lines.containsKey(_mode) ? _mode : result.lines.keys.first) {
          'TRAIN' => '🚆',
          'METRO' => '🚇',
          'BUS' => '🚌',
          'TRAM' => '🚋',
          'FERRY' => '⛴️',
          'AUTO' => '🛺',
          _ => '📍',
        };
        await places.save(Place(name: name.toString(), emoji: emoji, address: stop.name, lat: stop.lat, lng: stop.lng));
      });
    } catch (_) {
      if (mounted) setState(() => _saveError = stop.id);
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  bool _samePin(Place p, GtfsStop stop) => p.lat == stop.lat && p.lng == stop.lng;

  @override
  Widget build(BuildContext context) {
    final places = ref.watch(placesStreamProvider);
    final saved = places.value ?? const <Place>[];
    final enabled = ref.watch(prefsProvider.select((p) => p.prefetchNearby));
    ref.listen(prefsProvider.select((p) => p.prefetchNearby), (_, enabled) {
      if (enabled) {
        setState(() {
          _manual = false;
          _mode = null;
          _limit = 8;
        });
      }
    });
    final snapshot = ref.watch(nearbyPrefetchProvider);
    final useSnapshot = enabled && !_manual && _results == null;
    final results = useSnapshot && snapshot.fresh(DateTime.now()) ? snapshot.results : _results;
    final searching = _status != null || useSnapshot && snapshot.busy;
    final problem = useSnapshot ? snapshot.problem : _problem;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: Text('Nearby stops', style: AppText.heading(22))),
                IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
              ],
            ),
            if (enabled && _results == null && _status == null && ref.watch(directionsProvider) is GtfsClient)
              const NearbySwitch(),
            if (results == null) ...[
              Text('Find stations and stops within 3 km. Save one to start a trip.', style: AppText.body()),
              const SizedBox(height: 16),
              if (!enabled)
                Text(
                  'Location is optional. You can also use a map pin or a saved place.',
                  style: AppText.body(size: 13, color: AppColors.muted),
                ),
              if (problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(problem, style: AppText.body(color: AppColors.amber)),
                  ),
                ),
              const SizedBox(height: 14),
              if (searching) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(_status ?? 'Finding nearby stops…', textAlign: TextAlign.center),
                ),
              ] else ...[
                FilledButton.icon(
                  key: const Key('nearby-gps'),
                  onPressed: !enabled
                      ? _find
                      : () {
                          setState(() {
                            _manual = false;
                            _mode = null;
                            _limit = 8;
                          });
                          ref.read(nearbyPrefetchProvider.notifier).refresh(prompt: true);
                        },
                  icon: const Icon(Icons.my_location),
                  label: const Text('Use my location'),
                ),
                TextButton.icon(
                  onPressed: () => _find(map: true),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Choose on map'),
                ),
                if (!enabled && ref.watch(directionsProvider) is GtfsClient) const NearbySwitch(),
                if (saved.isNotEmpty)
                  DropdownButton<Place>(
                    isExpanded: true,
                    hint: const Text('Choose a saved place'),
                    itemHeight: null,
                    items: [
                      for (final p in saved)
                        DropdownMenuItem(
                          value: p,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Row(
                              children: [
                                Text(p.emoji),
                                const SizedBox(width: 8),
                                Expanded(child: Text(p.name)),
                              ],
                            ),
                          ),
                        ),
                    ],
                    onChanged: (p) {
                      if (p != null) _find(saved: p);
                    },
                  ),
              ],
            ] else ...[
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    useSnapshot ? 'Location at ${fmtTime(snapshot.at!.toLocal())}${accuracyHint(snapshot)}' : _origin!,
                    style: AppText.body(w: FontWeight.w600),
                  ),
                  TextButton(
                    onPressed: _saving != null
                        ? null
                        : () => setState(() {
                            _cancelLocation();
                            _results = null;
                            _origin = null;
                            _manual = true;
                            _problem = null;
                            _saveError = null;
                          }),
                    child: const Text('Change area'),
                  ),
                ],
              ),
              if (results.isEmpty)
                Text(
                  'No timetable stops within 3 km. Try a different pin in the Kolkata region.',
                  style: AppText.body(),
                )
              else ...[
                Text(
                  'Approximate straight-line distances. Lines come from the timetable and may not run now.',
                  style: AppText.body(size: 13, color: AppColors.muted),
                ),
                if (places.hasError)
                  Text(
                    'Saved places unavailable. Reopen the app to try again.',
                    style: AppText.body(color: AppColors.amber),
                  ),
                const SizedBox(height: 8),
                ..._stopList(results, saved, places.hasError || places.isLoading || _saving != null),
              ],
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _stopList(List<NearbyStop> results, List<Place> places, bool busy) {
    final modes = results.expand((r) => r.lines.keys).toSet().toList()..sort();
    final matches = results.where((r) => _mode == null || r.lines.containsKey(_mode)).toList();
    return [
      if (modes.length > 1)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in <String?>[null, ...modes])
              ChoiceChip(
                label: Text(mode == null ? 'All' : modeLabel(mode)),
                showCheckmark: false,
                selectedColor: AppColors.amber,
                labelStyle: AppText.body(size: 13, color: _mode == mode ? AppColors.onAmber : AppColors.text),
                selected: _mode == mode,
                onSelected: (_) => setState(() {
                  _mode = mode;
                  _limit = 8;
                }),
              ),
          ],
        ),
      const SizedBox(height: 8),
      Text('${matches.length} ${matches.length == 1 ? "STOP" : "STOPS"} WITHIN 3 KM', style: AppText.eyebrow()),
      for (final result in matches.take(_limit)) ...[const SizedBox(height: 10), _card(result, places, busy)],
      if (matches.length > _limit)
        TextButton(onPressed: () => setState(() => _limit += 8), child: const Text('Show more stops')),
    ];
  }

  Widget _card(NearbyStop result, List<Place> places, bool busy) {
    final stop = result.stop;
    final saved = places.where((p) => _samePin(p, stop)).firstOrNull;
    final lines = result.lines.values.expand((group) => group).toSet().toList()..sort();
    return AppCard(
      key: ValueKey(stop.id),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                result.distanceLabel,
                style: AppText.body(size: 13, color: AppColors.amber, w: FontWeight.w600),
              ),
              for (final mode in result.lines.keys) ModeDot(mode: mode, label: modeLabel(mode)),
            ],
          ),
          const SizedBox(height: 4),
          Text(stop.name, style: AppText.body(size: 16, w: FontWeight.w600)),
          const SizedBox(height: 4),
          if (lines.length <= 2)
            Text(lines.join(' · '), style: AppText.body(size: 13, color: AppColors.muted))
          else
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('${lines.length} lines', style: AppText.body(size: 13)),
              expandedAlignment: Alignment.centerLeft,
              children: [Text(lines.join(' · '), style: AppText.body(size: 13, color: AppColors.muted))],
            ),
          if (_saveError == stop.id)
            Text('Couldn’t save this stop. Try again.', style: AppText.body(size: 13, color: AppColors.amber)),
          if (saved != null) ...[
            const SizedBox(height: 6),
            Text('Saved as ${saved.name}', style: AppText.body(size: 13, color: AppColors.bus)),
            if (!places.any((p) => !_samePin(p, stop)))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'Save a second place to plan a trip.',
                  style: AppText.body(size: 13, color: AppColors.muted),
                ),
              ),
          ],
          Wrap(
            spacing: 8,
            children: [
              if (saved == null)
                TextButton.icon(
                  key: ValueKey('nearby-save-${stop.id}'),
                  onPressed: busy ? null : () => _save(result),
                  icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                  label: Text(_saving == stop.id ? 'Saving…' : 'Save stop'),
                )
              else if (places.any((p) => !_samePin(p, stop)))
                TextButton.icon(
                  onPressed: busy ? null : () => Navigator.pop(context, saved.id),
                  icon: const Icon(Icons.route_outlined, size: 18),
                  label: const Text('Plan from here'),
                ),
              if (result.lines.containsKey('TRAIN'))
                TextButton.icon(
                  onPressed: () => showLocalTrains(context, station: stop.name),
                  icon: const Icon(Icons.train_outlined, size: 18),
                  label: const Text('Departures'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
