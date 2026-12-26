part of 'train_status.dart';

class StationBoardButton extends StatelessWidget {
  const StationBoardButton({super.key, required this.query, required this.client, this.train, this.onObserved});
  final ValueChanged<StationCall>? onObserved;
  final TrainQuery query;
  final LokoClient client;
  final TrainReport? train;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      icon: const Icon(Icons.departure_board_outlined, size: 19),
      label: Text('Check ${query.board} departures with Loko'),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _StationBoard(query: query, client: client, train: train, onObserved: onObserved),
      ),
    ),
  );
}

class _StationBoard extends StatefulWidget {
  const _StationBoard({required this.query, required this.client, required this.train, required this.onObserved});
  final ValueChanged<StationCall>? onObserved;
  final TrainQuery query;
  final LokoClient client;
  final TrainReport? train;

  @override
  State<_StationBoard> createState() => _StationBoardState();
}

class _StationBoardState extends State<_StationBoard> {
  late final AppLifecycleListener _listener;
  Timer? _expiry;
  StationCall? _call;
  BoardMismatch? _mismatch;
  TrainProblem? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: _update);
    _check();
  }

  void _update() {
    _expiry?.cancel();
    if (!mounted) return;
    final now = DateTime.now();
    final call = _call;
    if (call != null && call.freshAt(now)) {
      final times = [
        call.expiresAt,
        ?call.expectedDeparture,
        widget.query.departAt,
        ?widget.train?.expiresAt,
      ].where((t) => t.isAfter(now)).toList()..sort();
      _expiry = Timer(times.first.difference(now), _update);
    }
    setState(() {});
  }

  Future<void> _check() async {
    if (_busy) return;
    _expiry?.cancel();
    setState(() {
      _call = null;
      _mismatch = null;
      _error = null;
      _busy = true;
    });
    try {
      final call = await widget.client.checkStation(widget.query);
      if (!mounted) return;
      _call = call;
      widget.onObserved?.call(call);
    } on BoardMismatch catch (reason) {
      _mismatch = reason;
    } on TrainProblem catch (error) {
      _error = error;
    } finally {
      _busy = false;
      _update();
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _listener.dispose();
    super.dispose();
  }

  List<Widget> _details(DateTime now, int day) {
    final call = _call;
    if (_busy) return [const LinearProgressIndicator(), const SizedBox(height: 10), const Text('Checking departures…')];
    if (_mismatch case final reason?) {
      final detail = switch (reason) {
        BoardMismatch.station => 'The board is for a different station.',
        BoardMismatch.duplicate => 'Two current listings disagree about this departure.',
        BoardMismatch.call => 'The board could not confirm the boarding stop.',
        BoardMismatch.endpoints => 'The train’s start or end station differs from the timetable.',
        BoardMismatch.train => 'The listing and its live update have different train numbers.',
        BoardMismatch.date => 'The board could not confirm the date this train left its origin.',
        BoardMismatch.departure => 'The board lists a different scheduled departure time.',
        BoardMismatch.noObservation => 'The train number is listed without a live station update.',
      };
      return [Text('$detail Check this run in NTES before boarding.', style: AppText.body(color: AppColors.amber))];
    }
    final problem = _error ?? (call == null || !call.freshAt(now) ? TrainProblem.stale : null);
    if (problem != null || call == null) {
      return [
        Text(switch (problem) {
          TrainProblem.unavailable => 'No matching departure in the next three hours. The train may still run.',
          TrainProblem.mismatch => 'The station listing does not match this scheduled run.',
          _ => _problem(problem ?? TrainProblem.unavailable),
        }),
      ];
    }
    final expected = call.expectedDeparture;
    final missed = !(expected ?? widget.query.departAt).isAfter(now);
    final conflict = call.conflictsWith(widget.train, now);
    final status = switch (call.state) {
      StationState.cancelled => 'Cancellation reported',
      StationState.partial => 'Partial cancellation reported',
      StationState.diverted => 'Diversion reported',
      StationState.departed => 'Reported departed',
      _ when missed => 'Departure time passed · Check before boarding',
      StationState.arrived => 'Reported at the station',
      StationState.due => 'Listed for departure',
    };
    final boarding = !missed && (call.state == StationState.arrived || call.state == StationState.due);
    return [
      if (conflict)
        Text(
          'The station and train reports disagree. Verify the departure and platform with NTES or station staff.',
          style: AppText.body(color: AppColors.amber, w: FontWeight.w700),
        )
      else ...[
        Text(status, style: AppText.heading(18)),
        if (boarding) ...[
          const SizedBox(height: 6),
          Text(
            expected == null
                ? 'No verified departure estimate'
                : 'Expected ${_time(expected, day)} · ${_delay(expected.difference(widget.query.departAt).inMinutes)}',
          ),
          Text(
            call.platform == null ? 'Platform unavailable' : 'Reported platform ${call.platform} · Confirm at station',
          ),
        ],
      ],
      const SizedBox(height: 10),
      Text(_stamps('Loko', day, call.observedAt, call.fetchedAt), style: AppText.body(size: 13)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.query;
    final day = railDate(railClock(q.departAt));
    final now = DateTime.now();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: Text('${q.board} departures', style: AppText.heading(20))),
                const CloseButton(),
              ],
            ),
            Text(
              'Train ${q.number} to ${q.terminus} · ${DateFormat("d MMM, HH:mm").format(railClock(q.departAt))} IST scheduled',
            ),
            const Divider(height: 26),
            Semantics(
              liveRegion: true,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: _details(now, day)),
            ),
            const SizedBox(height: 12),
            Text(
              'This station check uses only the station code. It does not change your itinerary.',
              style: AppText.body(size: 13),
            ),
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (!_busy && canCheckStation(q, now))
                  OutlinedButton(onPressed: _check, child: const Text('Refresh board')),
                const RiderLink('Train data by Loko', 'https://loko.devh.in'),
              ],
            ),
            const Align(alignment: Alignment.centerLeft, child: RiderLink('Indian Railways · NTES', ntesUrl)),
          ],
        ),
      ),
    );
  }
}
