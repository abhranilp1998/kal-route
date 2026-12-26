import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../app/widgets.dart';
import '../../../core/api/gtfs_client.dart';
import '../data/local_rail.dart';
import '../data/route_result.dart';
import '../data/train_checks.dart';
import 'rider_links.dart';
import 'train_status.dart';

Future<void> showLocalTrains(BuildContext context, {String? station}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * .80 + MediaQuery.viewInsetsOf(context).bottom + 12,
    child: SheetWithFeedback(child: LocalTrains(station: station)),
  ),
);

class LocalTrains extends ConsumerStatefulWidget {
  const LocalTrains({super.key, this.station});
  final String? station;
  @override
  ConsumerState<LocalTrains> createState() => _LocalTrainsState();
}

class _LocalTrainsState extends ConsumerState<LocalTrains> {
  late Future<GtfsFeed> _feed = _load();
  late final _search = TextEditingController(text: widget.station);
  final _destination = TextEditingController();
  final _list = ScrollController();
  late final AppLifecycleListener _listener;
  Timer? _minute;
  bool _tomorrow = false;
  bool _chooseExit = false;
  LocalRun? _run;
  int _from = 0, _to = 1;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: _tick, onHide: () => _minute?.cancel());
    _scheduleTick();
  }

  // Recompute the visible departure list at minute boundaries, including
  // midnight in Kolkata. A clock tick must never fetch a train or a feed.
  void _scheduleTick() {
    _minute?.cancel();
    if (_run != null) return;
    final now = DateTime.now();
    _minute = Timer(Duration(milliseconds: 60000 - now.second * 1000 - now.millisecond), _tick);
  }

  void _tick() {
    if (mounted && _run == null) setState(_scheduleTick);
  }

  Future<GtfsFeed> _load() async {
    final client = ref.read(directionsProvider);
    if (client is! GtfsClient) throw StateError('No timetable');
    return client.schedule();
  }

  @override
  void dispose() {
    _search.dispose();
    _destination.dispose();
    _minute?.cancel();
    _listener.dispose();
    _list.dispose();
    super.dispose();
  }

  void _change(bool tomorrow) {
    if (_list.hasClients) _list.jumpTo(0);
    setState(() => _tomorrow = tomorrow);
  }

  void _select(LocalRun? run) {
    FocusScope.of(context).unfocus();
    setState(() {
      _run = run;
      if (run != null) {
        _from = run.board;
        _to = run.alight;
      }
      _scheduleTick();
    });
  }

  @override
  Widget build(BuildContext context) {
    final stations = ref.watch(stationCodesProvider);
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, 12 + inset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .80,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (_run != null)
                  IconButton(
                    tooltip: 'Back to trains',
                    onPressed: () => _select(null),
                    icon: const Icon(Icons.arrow_back),
                  ),
                Expanded(child: Text('Local trains', style: AppText.heading(21))),
                IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
              ],
            ),
            Expanded(
              child: FutureBuilder<GtfsFeed>(
                future: _feed,
                builder: (context, snapshot) {
                  if (snapshot.hasError || stations.hasError) {
                    return Center(
                      child: SingleChildScrollView(
                        child: Column(
                          children: [
                            Text('Couldn’t load the Kolkata timetable.', style: AppText.body()),
                            TextButton(
                              onPressed: () {
                                ref.invalidate(stationCodesProvider);
                                setState(() => _feed = _load());
                              },
                              child: const Text('Try again'),
                            ),
                            const RiderLink('Indian Railways · NTES', ntesUrl),
                          ],
                        ),
                      ),
                    );
                  }
                  if (!snapshot.hasData || !stations.hasValue) return const Center(child: CircularProgressIndicator());
                  return _run == null
                      ? _results(snapshot.data!, stations.requireValue)
                      : _details(_run!, stations.requireValue);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _results(GtfsFeed feed, RailStations stations) {
    final now = DateTime.now();
    final checks = ref.watch(trainChecksProvider);
    final source = ref.watch(ntesProvider) == null ? RailSource.loko : RailSource.ntes;
    final date = railDay(now).add(Duration(days: _tomorrow ? 1 : 0));
    final runs = searchLocalTrains(
      feed,
      stations,
      now,
      _search.text,
      tomorrow: _tomorrow,
      destination: _destination.text,
    );
    final format = DateFormat('HH:mm');
    return CustomScrollView(
      key: const PageStorageKey('train-results'),
      controller: _list,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              TextField(
                key: const Key('train-search'),
                controller: _search,
                autocorrect: false,
                textInputAction: _chooseExit ? TextInputAction.next : TextInputAction.search,
                onChanged: (_) => _change(_tomorrow),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  labelText: 'Train number or boarding station',
                  hintText: '34164, Sealdah or SDAH',
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          tooltip: 'Clear search',
                          onPressed: () {
                            _search.clear();
                            _change(_tomorrow);
                          },
                        ),
                ),
              ),
              if (_chooseExit) ...[
                const SizedBox(height: 10),
                TextField(
                  key: const Key('train-destination'),
                  controller: _destination,
                  autocorrect: false,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => _change(_tomorrow),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.flag_outlined),
                    labelText: 'Get off at',
                    hintText: 'Station or code',
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.clear),
                      tooltip: 'Remove destination',
                      onPressed: () {
                        FocusScope.of(context).unfocus();
                        _destination.clear();
                        _chooseExit = false;
                        _change(_tomorrow);
                      },
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(label: const Text('Today'), selected: !_tomorrow, onSelected: (_) => _change(false)),
                  ChoiceChip(label: const Text('Tomorrow'), selected: _tomorrow, onSelected: (_) => _change(true)),
                  if (!_chooseExit)
                    ActionChip(
                      label: const Text('Add destination'),
                      tooltip: 'Filter by destination',
                      onPressed: () => setState(() => _chooseExit = true),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Scheduled · ${DateFormat("EEE d MMM").format(date)} · IST',
                style: AppText.body(w: FontWeight.w700),
              ),
              Text(
                _destination.text.trim().isNotEmpty
                    ? 'Direct trains only. Select a train to check its status.'
                    : _search.text.trim().isNotEmpty && runs.isNotEmpty
                    ? 'Select a train to check its status or change stops.'
                    : 'Search a station for departures or a train number for earlier runs.',
                style: AppText.body(size: 13),
              ),
              const SizedBox(height: 10),
              if (runs.isEmpty)
                Text(
                  _destination.text.trim().isNotEmpty
                      ? 'No matching direct departures. Change stations or try another day.'
                      : 'No matching departures. Try a train number, a different station or another day.',
                  style: AppText.body(color: AppColors.amber),
                ),
            ],
          ),
        ),
        SliverList.builder(
          itemCount: runs.length,
          itemBuilder: (_, i) {
            final run = runs[i];
            final from = run.name(run.board);
            final to = run.name(run.alight);
            final start = railClock(run.departure);
            final end = railClock(run.arrival);
            final next = railDate(end) != railDate(start);
            String? code(int i) => _code(run, stations, i);
            final fromCode = code(run.board), toCode = code(run.alight);
            final earlier = run.departure.isBefore(now);
            final notes = [
              if (fromCode != null && toCode != null) '$fromCode → $toCode',
              if (run.alight < run.trip.stops.length - 1)
                'Towards ${code(run.trip.stops.length - 1) ?? run.name(run.trip.stops.length - 1)}',
              if (run.day != date) 'Starts ${DateFormat("d MMM").format(run.day)}',
              if (earlier) 'Scheduled earlier',
              if (run.partial) 'Partial timetable',
            ];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('$from → $to', style: AppText.body(w: FontWeight.w600)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Train ${run.trip.id.substring(5)} · ${format.format(start)} → ${format.format(end)}${next ? " +1 day" : ""}',
                    style: AppText.body(size: 13, color: AppColors.amber),
                  ),
                  if (notes.isNotEmpty)
                    Text(notes.join(' · '), style: AppText.body(size: 12, color: const Color(0xFFAFB5BD))),
                  if (checks.isNotEmpty) checkedTrainSummary(run, checks, source, now),
                ],
              ),
              trailing: const Icon(Icons.chevron_right, size: 19),
              onTap: () => _select(run),
            );
          },
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Calcutta Transport · ${feed.version}\n© OpenStreetMap contributors · ODbL 1.0',
              style: AppText.body(size: 12, color: AppColors.muted),
            ),
          ),
        ),
      ],
    );
  }

  String? _code(LocalRun run, RailStations stations, int i) =>
      run.feed.version == stations.version ? stations.codes[run.feed.stops[run.trip.stops[i]].id] : null;

  String _stop(LocalRun run, RailStations stations, int i) => [run.name(i), ?_code(run, stations, i)].join(' · ');

  String _call(LocalRun run, int seconds) {
    final time = railClock(run.at(seconds));
    return DateFormat(railDate(time) == railDate(run.day) ? 'HH:mm' : 'd MMM HH:mm').format(time);
  }

  Future<void> _pick(LocalRun run, RailStations stations, bool boarding) async {
    final last = run.trip.stops.length - 1;
    final selected = boarding ? _from : _to;
    late final stationIds = railStopIndices(run.feed);
    final choices = [
      for (int i = 0; i <= last; i++)
        if (boarding ? run.usable(i, last) : run.usable(_from, i)) i,
    ];
    var query = '';
    final picked = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setPickerState) {
          final matches = query.isEmpty ? null : matchingRailStops(run.feed, stations, query, stationIds);
          final filtered = choices.where((i) => matches == null || matches.contains(run.trip.stops[i])).toList();
          final keyboard = MediaQuery.viewInsetsOf(context).bottom;
          return Padding(
            padding: EdgeInsets.fromLTRB(18, 0, 18, keyboard + 12),
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * .75,
              child: CustomScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(child: Text(boarding ? 'Board at' : 'Get off at', style: AppText.heading(20))),
                            IconButton(
                              tooltip: 'Close station list',
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                        if (choices.length > 5)
                          TextField(
                            key: const Key('search-train-stop'),
                            autocorrect: false,
                            textInputAction: TextInputAction.search,
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search),
                              labelText: 'Station or code',
                            ),
                            onChanged: (value) => setPickerState(() => query = value.trim()),
                          ),
                        const SizedBox(height: 8),
                        if (keyboard == 0)
                          Text(
                            boarding ? 'Scheduled departures · IST' : 'Scheduled arrivals · IST',
                            style: AppText.body(size: 13),
                          ),
                        if (filtered.isEmpty) Text('No matching stop on this section.', style: AppText.body()),
                      ],
                    ),
                  ),
                  SliverList.builder(
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final i = filtered[index];
                      final time = boarding ? run.trip.departures[i] : run.trip.arrivals[i];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(_stop(run, stations, i), style: AppText.body(w: FontWeight.w600)),
                        subtitle: Text(
                          keyboard == 0 ? _call(run, time) : 'Scheduled ${_call(run, time)} IST',
                          style: AppText.body(size: 13, color: AppColors.amber),
                        ),
                        trailing: selected == i ? const Icon(Icons.check, color: AppColors.amber) : null,
                        selected: selected == i,
                        onTap: () => Navigator.pop(context, i),
                      );
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted || picked == null || _run != run) return;
    setState(() {
      if (boarding) {
        _from = picked;
        if (!run.usable(_from, _to)) _to = last;
      } else {
        _to = picked;
      }
    });
  }

  Widget _details(LocalRun run, RailStations stations) {
    final leg = run.leg(_from, _to);
    final route = RouteResult([leg], leg.departAt!, leg.arriveAt!, feedVersion: run.feed.version);
    final size = run.trip.stops.length;
    Widget selector(bool boarding) => Semantics(
      button: true,
      child: InkWell(
        key: Key(boarding ? 'rail-board' : 'rail-exit'),
        onTap: () => _pick(run, stations, boarding),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: boarding ? 'Board at' : 'Get off at',
            suffixIcon: const Icon(Icons.arrow_drop_down),
          ),
          child: Text(run.name(boarding ? _from : _to), style: AppText.body()),
        ),
      ),
    );
    return ListView(
      key: ValueKey((run.trip.id, run.day, run.board, run.alight)),
      children: [
        const SizedBox(height: 12),
        selector(true),
        const SizedBox(height: 12),
        selector(false),
        if (run.partial)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'This timetable covers part of the run. Check NTES for the full journey.',
              style: AppText.body(size: 13, color: AppColors.amber),
            ),
          ),
        TrainStatus(route: route),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('Scheduled stops · IST', style: AppText.body(w: FontWeight.w600)),
          children: [
            for (int i = 0; i < size; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                subtitle: Text(
                  [
                    if (i == _from) 'Board',
                    if (i == _to) 'Get off',
                    if (i != 0 || run.partialStart) 'Arr ${_call(run, run.trip.arrivals[i])}',
                    if (i != size - 1 || run.partialEnd) 'Dep ${_call(run, run.trip.departures[i])}',
                  ].join(' · '),
                ),
                title: Text(
                  _stop(run, stations, i),
                  style: AppText.body(color: i == _from || i == _to ? AppColors.amber : AppColors.text),
                ),
              ),
          ],
        ),
        RiderLinks(route),
        const SizedBox(height: 12),
        Text(
          'Calcutta Transport · GTFS ${run.feed.version} · © OpenStreetMap contributors · ODbL 1.0',
          style: AppText.body(size: 12, color: AppColors.muted),
        ),
      ],
    );
  }
}
