part of 'live_transit.dart';

Widget _sources(Network n) => Wrap(
  spacing: 8,
  children: [
    if (n.source != null) RiderLink(n.credit, n.source!) else Text(n.credit),
    if (n.license != null) RiderLink(n.license!.contains('zero') ? 'CC0' : 'CC BY 4.0', n.license!),
  ],
);

class _International extends StatefulWidget {
  const _International();
  @override
  State<_International> createState() => _InternationalState();
}

class _InternationalState extends State<_International> {
  final _networks = Network.list();
  String _q = '';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('International')),
    body: SafeArea(
      child: FutureBuilder<List<Network>>(
        future: _networks,
        builder: (context, s) {
          if (s.hasError) return const Center(child: Text('Reconnect to load networks.'));
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final items = s.data!.where((n) => n.matches(_q)).toList();
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Check vehicles on other networks. Saved trips use their own timetable.'),
              const SizedBox(height: 12),
              TextField(
                decoration: const InputDecoration(labelText: 'Network or region', prefixIcon: Icon(Icons.search)),
                onChanged: (v) => setState(() => _q = v),
              ),
              const RiderLink('More sources · Mobility Database', 'https://mobilitydatabase.org/feeds'),
              for (final dir in [false, true])
                if (items.any((n) => n.directory == dir)) ...[
                  Text(dir ? 'OPEN DIRECTORY' : 'FEATURED', style: AppText.eyebrow(AppColors.amber)),
                  if (dir) const Text('Unverified listings from MobilityData. Availability and browser access vary.'),
                  for (final n in items.where((n) => n.directory == dir))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(n.name),
                      subtitle: Text(n.detail + (kIsWeb && n.nativeOnly ? ' · Android app only' : '')),
                      enabled: !(kIsWeb && n.nativeOnly),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push<void>(context, MaterialPageRoute(builder: (_) => _NetworkList(n))),
                    ),
                ],
              if (items.isEmpty) const Text('No matching network in this directory.'),
            ],
          );
        },
      ),
    ),
  );
}

class _NetworkList extends StatefulWidget {
  const _NetworkList(this.network);
  final Network network;
  @override
  State<_NetworkList> createState() => _NetworkListState();
}

class _NetworkListState extends State<_NetworkList> {
  final _client = GtfsClient();
  late final Timer _timer;
  String _query = '';
  NetworkBoard? _result;
  String? _error;
  DateTime? _next;
  bool _busy = false;
  bool get _locked => _next?.isAfter(DateTime.now()) == true;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy || _locked) return;
    final n = widget.network;
    setState(() {
      _busy = true;
      _error = null;
      _next = DateTime.now().add(Duration(seconds: n.interval));
    });
    try {
      final result = await _client.board(n.positions, source: n.positions);
      if (mounted) setState(() => _result = result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is FormatException ? 'Missing, invalid or expired vehicle feed.' : feedMessage(e);
          _result = null;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final n = widget.network;
    final list = _result?.vehicles.where((v) => v.fresh(now) && v.matches(_query)).toList() ?? [];
    return Scaffold(
      appBar: AppBar(title: Text(n.name)),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: list.length + 1,
          itemBuilder: (context, i) => i > 0
              ? _vehicleRow(context, list[i - 1], network: n)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(n.detail, style: AppText.heading(18)),
                    _sources(n),
                    Text('Filtered vehicle reports from ${Uri.parse(n.positions).host}. No phone location is sent.'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _busy || _locked ? null : _load,
                      child: Text(
                        _busy
                            ? 'Checking…'
                            : _locked
                            ? 'Refresh in ${_next!.difference(now).inSeconds + 1} s'
                            : 'Check vehicles',
                      ),
                    ),
                    if (_error != null) Text(_error!, style: AppText.body(color: AppColors.amber)),
                    if (_result != null) ...[
                      const SizedBox(height: 12),
                      TextField(
                        onChanged: (v) => setState(() => _query = v),
                        decoration: const InputDecoration(labelText: 'Route, vehicle or stop ID'),
                      ),
                      const SizedBox(height: 12),
                      Text(list.isEmpty ? 'No recent matching vehicles.' : '${list.length} recent vehicles'),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

class _VehiclePage extends StatefulWidget {
  const _VehiclePage(this.vehicle, {this.city, this.network});
  final NetworkVehicle vehicle;
  final IndiaSystem? city;
  final Network? network;
  @override
  State<_VehiclePage> createState() => _VehiclePageState();
}

class _VehiclePageState extends State<_VehiclePage> {
  late NetworkVehicle _v = widget.vehicle;
  final _client = GtfsClient();
  NetworkPrediction? _prediction;
  late final AppLifecycleListener _life;
  late final Timer _clock;
  DateTime? _next;
  String? _message;
  bool _busy = false, _hidden = false, _lost = false;
  int _token = 0;
  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _life = AppLifecycleListener(
      onHide: () {
        if (mounted) {
          setState(() {
            _token++;
            _busy = false;
            _hidden = true;
            _prediction = null;
            _lost = true;
          });
        }
      },
      onResume: () {
        if (mounted) setState(() => _hidden = false);
      },
    );
  }

  @override
  void dispose() {
    _life.dispose();
    _clock.cancel();
    super.dispose();
  }

  bool get _locked => _next?.isAfter(DateTime.now()) == true;
  Future<void> _check({bool stops = false}) async {
    if (_busy || _locked || _hidden) return;
    final n = widget.network;
    final generation = ++_token;
    setState(() {
      _message = null;
      _busy = true;
      _prediction = null;
      _next = DateTime.now().add(Duration(seconds: n?.interval ?? 15));
    });
    try {
      if (stops) {
        final board = await _client.board(n!.updates!, source: n.positions);
        if (!mounted || generation != _token) return;
        _prediction = board.match(_v, DateTime.now());
        if (_prediction == null || (_prediction!.calls.isEmpty && !_prediction!.canceled)) {
          _message = 'No fresh stop report matched this exact run.';
        }
      } else {
        final vehicles = n == null
            ? (await IndiaTransit().check(widget.city!, IndiaQuery.bus, _v.id)).vehicles
            : (await _client.board(n.positions, source: n.positions)).vehicles;
        if (!mounted || generation != _token) return;
        final next = vehicles
            .where((v) => v.id == _v.id && v.source == _v.source && !v.observedAt.isBefore(_v.observedAt))
            .firstOrNull;
        if (next == null) {
          _lost = true;
          _message = 'No recent position for this vehicle.';
        } else {
          if (next.trip != _v.trip) _message = 'Vehicle assignment changed. Check its destination.';
          _v = next;
          _lost = false;
        }
      }
    } catch (e) {
      if (mounted && generation == _token) {
        _message = feedMessage(e);
        if (!stops) _lost = true;
      }
    } finally {
      if (mounted && generation == _token) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final fresh = !_lost && _v.fresh(now);
    final pred = _prediction;
    final pos = LatLng(_v.lat, _v.lng);
    final n = widget.network;
    return Scaffold(
      appBar: AppBar(title: Text(_v.label)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(_v.trip.route.isEmpty ? 'Vehicle ${_v.label}' : 'Route ${_v.trip.route}', style: AppText.heading(23)),
            if (_v.status.isNotEmpty) Text([_v.status, _v.stop].join(' ')),
            if (fresh) ...[
              Text(
                'Reported position · ${n == null ? 'up to ' : ''}${now.difference(_v.observedAt).inSeconds.clamp(0, 90)} s ago',
                style: AppText.body(color: AppColors.bus),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 245,
                child: FlutterMap(
                  key: ValueKey(pos),
                  options: MapOptions(initialCenter: pos, initialZoom: 15, maxZoom: 19),
                  children: [
                    TileLayer(
                      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.abhranil.commute_planner',
                      panBuffer: 0,
                      tileBuilder: darkModeTileBuilder,
                      errorTileCallback: (_, _, _) {},
                    ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: pos,
                          width: 44,
                          height: 44,
                          child: const CircleAvatar(
                            backgroundColor: AppColors.bus,
                            child: Icon(Icons.directions_transit, color: AppColors.bg),
                          ),
                        ),
                      ],
                    ),
                    const Align(
                      alignment: Alignment.bottomLeft,
                      child: ColoredBox(
                        color: Colors.black87,
                        child: Text(' © OpenStreetMap contributors ', style: TextStyle(fontSize: 11)),
                      ),
                    ),
                  ],
                ),
              ),
            ] else
              const Text('Position unavailable or expired. Refresh to check again.'),
            if (n != null) _sources(n) else _credit(widget.city!),
            FilledButton.icon(
              icon: const Icon(Icons.refresh),
              onPressed: _busy || _locked || _hidden ? null : () => _check(),
              label: Text(
                _busy
                    ? 'Checking…'
                    : _locked
                    ? 'Refresh in ${_next!.difference(now).inSeconds + 1} s'
                    : 'Update position',
              ),
            ),
            if (widget.city != null) RiderLink('Continue on the live network map', widget.city!.map),
            if (n?.updates != null && _v.trip.day.isNotEmpty)
              OutlinedButton(
                onPressed: _busy || _locked || !fresh ? null : () => _check(stops: true),
                child: const Text('Check stop predictions'),
              ),
            if (_message != null) Text(_message!, style: AppText.body(color: AppColors.amber)),
            if (pred != null && fresh && now.difference(pred.observedAt).inSeconds < 90) ...[
              if (pred.canceled)
                const Text('Operator reports this trip cancelled.')
              else ...[
                if (pred.calls.isNotEmpty) const Text('Stop IDs · device time'),
                for (final call in pred.calls.where((c) => c.skipped || c.when!.isAfter(now)).take(12))
                  ListTile(
                    title: Text(call.stop),
                    trailing: Text(call.skipped ? 'Skipped' : DateFormat('HH:mm').format(call.when!.toLocal())),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
