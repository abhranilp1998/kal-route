import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/api/loko_client.dart';
import '../../../core/api/train_report.dart';
import '../data/local_rail.dart';
import '../data/route_result.dart';
import '../data/train_checks.dart';
import 'rider_links.dart';

part 'station_board.dart';

String _time(DateTime time, int day, {bool seconds = false}) {
  final local = railClock(time);
  final clock = seconds ? 'HH:mm:ss' : 'HH:mm';
  return DateFormat(railDate(local) == day ? clock : 'd MMM $clock').format(local);
}

String _stamps(String provider, int day, DateTime observed, DateTime fetched) {
  final at = _time(observed, day, seconds: true);
  final checked = _time(fetched, day, seconds: true);
  return '$provider · Reported $at · Fetched $checked IST';
}

String _status(TrainState state) => switch (state) {
  TrainState.running => 'Running',
  TrainState.notStarted => 'Yet to start',
  TrainState.ended => 'Run ended',
  TrainState.cancelled => 'Cancelled',
  TrainState.partial => 'Partially cancelled',
  TrainState.diverted => 'Diverted',
  TrainState.atStation => 'At station',
};

String _problem(TrainProblem error) => switch (error) {
  TrainProblem.offline => 'Couldn’t connect. Check your network and try again.',
  TrainProblem.denied => 'Access was declined. Check the station board instead.',
  TrainProblem.limited => 'Request limit reached. Try again later.',
  TrainProblem.unavailable => 'No report for this train. Check the station board.',
  TrainProblem.mismatch => 'Couldn’t match this run to the timetable. Check the date and stops.',
  TrainProblem.invalid => 'The report was incomplete or inconsistent.',
  TrainProblem.stale => 'No current report. Check again for an update.',
  TrainProblem.unconfigured => 'This provider is unavailable in this build.',
};

String _delay(int delay) => delay == 0 ? 'No delay reported' : '${delay.abs()} min ${delay > 0 ? "late" : "early"}';

/// Keep the last explicit check visible when returning to the timetable.
/// resultFor shares whole-run alerts but never another leg's predictions.
Widget checkedTrainSummary(LocalRun run, Checks checks, RailSource source, DateTime now) {
  final key = checkKey(run.feed.version, run.leg(run.board, run.alight), source);
  final result = resultFor(checks, key, now);
  if (result?.conflicting(now) == true) {
    return Text('Reports disagree · Check NTES or 139', style: AppText.body(size: 13, color: AppColors.amber));
  }
  final report = result?.fresh(now);
  if (report == null && result?.error == TrainProblem.mismatch) {
    return Text('Run unverified · Check NTES or 139', style: AppText.body(size: 13, color: AppColors.amber));
  }
  if (report == null) return const SizedBox.shrink();
  final loko = source == RailSource.loko || result?.fallbackReason != null;
  final text = [
    _status(report.state),
    if (report.state == TrainState.running || report.state == TrainState.atStation)
      if (report.boardPassed)
        'Left ${run.name(run.board)}'
      else if (report.expectedDeparture case final DateTime at)
        'Board ${_time(at, key.date)}',
    '${loko ? "Loko" : "NTES"} · ${_time(report.observedAt, key.date)}',
  ].join(' · ');
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        text,
        style: AppText.body(size: 13, w: FontWeight.w700, color: AppColors.amber),
      ),
      if (loko) const RiderLink('Train data by Loko', 'https://loko.devh.in'),
    ],
  );
}

class TrainStatus extends ConsumerStatefulWidget {
  const TrainStatus({super.key, required this.route, this.arriveBy});
  final RouteResult route;
  final DateTime? arriveBy;
  @override
  ConsumerState<TrainStatus> createState() => _TrainStatusState();
}

class _TrainStatusState extends ConsumerState<TrainStatus> {
  late final AppLifecycleListener _listener;
  Timer? _dayChange;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: _refreshDay);
    _watchDay();
  }

  void _watchDay() {
    _dayChange?.cancel();
    final now = DateTime.now();
    final next = railDay(now).add(const Duration(days: 1));
    _dayChange = Timer(next.difference(railClock(now)), _refreshDay);
  }

  void _refreshDay() {
    if (!mounted) return;
    setState(_watchDay);
  }

  @override
  void dispose() {
    _dayChange?.cancel();
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final route = widget.route;
    final checks = ref.watch(trainChecksProvider);
    final stations = ref.watch(stationCodesProvider).value;
    final client = ref.watch(directionsProvider);
    final feed = client is GtfsClient ? client.loadedFeed : null;
    final sources = [
      ref.watch(ntesProvider) == null ? RailSource.loko : RailSource.ntes,
      if (ref.watch(railcoreProvider) != null) RailSource.railcore,
    ];
    final now = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final leg in route.legs.where((l) => l.mode == 'TRAIN'))
          if (trainNumber(leg) == null)
            _note('No exact train number for ${leg.from} → ${leg.to}. Use station enquiries.')
          else
            _panel(leg, sources, checks, now, stations, feed),
        for (final source in sources)
          if (trainWarning(route, widget.arriveBy, checks, source, now) case final String text)
            Semantics(
              liveRegion: true,
              child: Text(
                text,
                style: AppText.body(color: AppColors.amber, w: FontWeight.w700),
              ),
            ),
      ],
    );
  }

  Widget _panel(
    RouteLeg leg,
    List<RailSource> sources,
    Checks checks,
    DateTime now,
    RailStations? stations,
    GtfsFeed? feed,
  ) {
    final route = widget.route;
    final day = leg.ride!.serviceDate;
    final number = trainNumber(leg)!;
    final official = sources.first == RailSource.ntes;
    final key = checkKey(route.feedVersion, leg, sources.first);
    final check = resultFor(checks, key, now);
    final date = DateTime.utc(day ~/ 10000, day ~/ 100 % 100, day % 100);
    final restriction = dayRestriction(day, now);
    TrainQuery? query;
    bool mismatch = stations != null && stations.version != route.feedVersion;
    if (feed != null && stations != null) {
      try {
        query = stations.resolve(feed, route.feedVersion, leg);
      } on TrainProblem {
        mismatch = true;
      }
    }
    return Container(
      margin: const EdgeInsets.only(top: 10, bottom: 6),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
      decoration: BoxDecoration(
        color: AppColors.card2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.train_outlined, size: 19, color: AppColors.amber),
                  const SizedBox(width: 6),
                  Flexible(child: Text('Train $number', style: AppText.heading(17))),
                ],
              ),
              Text('${DateFormat("d MMM").format(date)} · IST', style: AppText.body(size: 13)),
            ],
          ),
          const SizedBox(height: 8),
          Text('Scheduled', style: AppText.body(size: 12, color: const Color(0xFFAFB5BD))),
          const SizedBox(height: 4),
          _schedule('Board', leg.from, query?.board, leg.departAt, day),
          _schedule('Exit', leg.to, query?.alight, leg.arriveAt, day),
          const SizedBox(height: 6),
          if (!official) _passengerLookup(number, query?.startsBeforeFeed == true ? null : date, primary: true),
          if (mismatch)
            _note('Station mapping unavailable for this timetable. Check the operator’s service information.')
          else if (query?.startsBeforeFeed == true)
            _note('This train starts outside the timetable. Confirm its original start date in NTES.', warning: true)
          else if (restriction != null)
            _note(restriction)
          else ...[
            if (check == null || check.stationOnly)
              _note(
                official
                    ? 'If NTES is unavailable, this check will try Loko. Only the train number and start date are sent.'
                    : 'Need a fallback? Check here with Loko using just the train number and start date.',
              ),
            for (final source in sources)
              _provider(leg, source, resultFor(checks, checkKey(route.feedVersion, leg, source), now), now),
            if (query != null && canCheckStation(query, now) && check?.busy != true)
              if (ref.watch(lokoProvider) case final LokoClient client)
                StationBoardButton(
                  query: query,
                  client: client,
                  train: check?.fresh(now),
                  onObserved: (call) {
                    if (mounted) ref.read(trainChecksProvider.notifier).recordStation(key, call);
                  },
                ),
          ],
          if (official) _passengerLookup(number, query?.startsBeforeFeed == true ? null : date, primary: false),
          if (query != null)
            Align(
              alignment: Alignment.centerLeft,
              child: RiderLink(
                'RailCore · ${query.board} station board',
                'https://railcore.tech/tools/live-station/${query.board.toLowerCase()}',
              ),
            ),
          if (query == null) const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _passengerLookup(String number, DateTime? date, {required bool primary}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(),
      _note('Indian Railways · NTES   /   Spot Your Train'),
      RiderLink(
        'Copy $number & open NTES',
        ntesUrl,
        primary: primary,
        // Start the copy and navigation in the same user gesture. Awaiting
        // the clipboard first can cause browsers to block the new window.
        beforeOpen: () => unawaited(_copyNumber(number)),
      ),
      if (date != null) _note('Paste $number and select the start date ${DateFormat("d MMM yyyy").format(date)}.'),
    ],
  );

  Future<void> _copyNumber(String number) async {
    var message = 'Copied train $number';
    try {
      await Clipboard.setData(ClipboardData(text: number));
    } catch (_) {
      message = 'Couldn’t copy. Enter $number in NTES.';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _schedule(String label, String name, String? code, DateTime? at, int day) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 50,
          child: Text(label, style: AppText.body(size: 13, color: AppColors.muted)),
        ),
        Expanded(child: Text([name, ?code].join(' · '), style: AppText.body(size: 13))),
        if (at != null) ...[
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 94),
            child: Text(
              _time(at, day),
              textAlign: TextAlign.end,
              style: AppText.body(size: 13, w: FontWeight.w700),
            ),
          ),
        ],
      ],
    ),
  );

  Widget _provider(RouteLeg leg, RailSource source, CheckResult? result, DateTime now) {
    final fallback = result?.fallbackReason;
    final loko = source == RailSource.loko || fallback != null;
    final pilot = source == RailSource.railcore;
    final version = widget.route.feedVersion;
    final key = checkKey(version, leg, source);
    final report = result?.fresh(now);
    final history = result?.history;
    final error = result?.error ?? (result?.report != null && report == null ? TrainProblem.stale : null);
    final busy = result?.busy == true;
    final label = busy
        ? 'Checking…'
        : pilot
        ? 'Check RailCore · pilot'
        : result != null && !result.stationOnly
        ? 'Check again'
        : source == RailSource.ntes
        ? 'Check NTES'
        : 'Check train';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (pilot) ...[
          const Divider(),
          _note('Local pilot · RailCore receives the train number, date and termini. One check uses one request.'),
        ],
        if (fallback != null)
          _note(switch (fallback) {
            TrainProblem.stale => 'NTES report expired. Fallback · Loko',
            TrainProblem.limited => 'NTES request limit reached. Fallback · Loko',
            _ => 'NTES unavailable. Fallback · Loko',
          }, warning: true),
        if (report != null)
          _report(leg, report, loko ? RailSource.loko : source, conflict: result?.conflicting(now) == true),
        if (report == null && history != null && history.visibleAt(now))
          Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Divider(),
                Text(
                  'Last known · ${_station(history.station)}',
                  style: AppText.body(w: FontWeight.w700, color: AppColors.amber),
                ),
                if (history.delayMinutes case final int delay)
                  Text('${_delay(delay)} at that time', style: AppText.body(size: 13)),
                _note(_stamps('Loko', leg.ride!.serviceDate, history.at, history.fetchedAt)),
                _note('No current report. This earlier estimate can differ from NTES. Check the station board or 139.'),
              ],
            ),
          )
        else if (error != null)
          Semantics(
            liveRegion: true,
            child: _note(
              report == null ? '${_problem(error)} Rail enquiry · 139' : 'Refresh failed. Showing the previous check.',
              warning: true,
            ),
          ),
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => ref
                        .read(trainChecksProvider.notifier)
                        .check(
                          version,
                          leg,
                          source,
                          stillVisible: () =>
                              mounted &&
                              ModalRoute.of(context)?.isCurrent != false &&
                              widget.route.legs.any(
                                (l) => trainNumber(l) != null && checkKey(widget.route.feedVersion, l, source) == key,
                              ),
                        ),
              child: Text(label),
            ),
            if (loko) const RiderLink('Train data by Loko', 'https://loko.devh.in'),
          ],
        ),
      ],
    );
  }

  String _station(String code) {
    final client = ref.read(directionsProvider);
    final feed = client is GtfsClient ? client.loadedFeed : null;
    final stations = ref.read(stationCodesProvider).value;
    if (feed == null || stations == null || feed.version != stations.version) return code;
    final stop = feed.stops.where((s) => stations.codes[s.id] == code).firstOrNull;
    return stop == null ? code : '${stop.name} ($code)';
  }

  Widget _report(RouteLeg leg, TrainReport report, RailSource source, {required bool conflict}) {
    final loko = source == RailSource.loko;
    final provider = switch (source) {
      RailSource.ntes => 'NTES',
      RailSource.loko => 'Loko',
      RailSource.railcore => 'RailCore',
    };
    final day = leg.ride!.serviceDate;
    final active = ![
      TrainState.partial,
      TrainState.cancelled,
      TrainState.diverted,
      TrainState.ended,
    ].contains(report.state);
    final delay = report.delayMinutes;
    final overdue = report.state == TrainState.notStarted && leg.departAt?.isBefore(report.fetchedAt) == true;
    final stops = [
      if (!report.boardPassed) ('Board', report.expectedDeparture, report.boardPlatform, leg.departAt),
      if (!report.alightPassed) ('Exit', report.expectedArrival, report.alightPlatform, leg.arriveAt),
    ];
    final client = ref.read(directionsProvider);
    final feed = client is GtfsClient ? client.loadedFeed : null;
    final link = feed == null ? null : ref.read(stationCodesProvider).value?.positionUrl(feed, leg, report);
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(),
          Text(
            [
              _status(report.state),
              if (report.currentStation case final String code) 'Last report at ${_station(code)}',
              if (delay != null)
                _delay(delay)
              else if (active && report.state != TrainState.notStarted)
                'Delay unknown',
            ].join(' · '),
            style: AppText.body(
              w: FontWeight.w700,
              color: (!active || overdue || (delay ?? 0) > 0) ? AppColors.amber : AppColors.bus,
            ),
          ),
          if (conflict)
            _note(
              'The station and train reports disagree. Check the station display or 139 before boarding.',
              warning: true,
            )
          else if (active) ...[
            if (overdue)
              _note(
                'Scheduled boarding time has passed. Departure is unconfirmed. Check the station board.',
                warning: true,
              ),
            for (final (label, time, platform, scheduled) in stops)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(
                  [
                    label,
                    if (time != null) 'Expected ${_time(time, day)}',
                    if (time != null && scheduled != null && time.difference(scheduled).inMinutes != 0)
                      _delay(time.difference(scheduled).inMinutes),
                    if (platform != null)
                      'Platform $platform (${loko ? 'listed' : 'expected'})'
                    else
                      'Platform unknown',
                  ].join(' · '),
                  style: AppText.body(size: 13),
                ),
              ),
            if (stops.any((s) => s.$3 != null))
              _note(
                source == RailSource.ntes ? 'Platforms can change. Confirm on the station display.' : 'Listings can differ from NTES. Platforms are provisional. Check the station display before boarding.',
                warning: true,
              ),
            if (link != null) RiderLink('Reported area · OpenStreetMap', link),
          ],
          _note(_stamps(provider, day, report.observedAt, report.fetchedAt)),
        ],
      ),
    );
  }

  Widget _note(String text, {bool warning = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(text, style: AppText.body(size: 12.5, color: warning ? AppColors.amber : const Color(0xFFAFB5BD))),
  );
}
