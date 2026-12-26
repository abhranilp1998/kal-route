import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/theme.dart';
import '../../../core/api/directions_client.dart';
import '../../../core/api/gtfs_client.dart';
import '../../route/ui/local_trains.dart';
import '../../route/ui/rider_links.dart';
import '../data/india_transit.dart';
import '../data/networks.dart';

part 'world_board.dart';

Future<void> openLiveTransit(BuildContext context, {String? stop}) =>
    Navigator.push<void>(context, MaterialPageRoute(builder: (_) => LiveTransit(stop: stop)));

const _saved = 'kal_route_india_network_v1';

class LiveTransit extends StatefulWidget {
  const LiveTransit({super.key, this.stop, this.client, this.systems});
  final List<IndiaSystem>? systems;
  final String? stop;
  final IndiaTransit? client;
  @override
  State<LiveTransit> createState() => _LiveTransitState();
}

class _LiveTransitState extends State<LiveTransit> {
  late final TextEditingController _text = TextEditingController(text: widget.stop);
  late final IndiaTransit _client = widget.client ?? IndiaTransit();
  List<IndiaSystem> _cities = [];
  IndiaSystem? _city;
  IndiaQuery _mode = IndiaQuery.stop;
  IndiaResult? _result;
  String? _error;
  bool _busy = false;
  late final Timer _clock;
  late final AppLifecycleListener _listener;
  DateTime? _retry;
  int _revision = 0;
  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && (_result != null || _retry != null)) {
        setState(() {
          if (!_locked) _retry = null;
        });
      }
    });
    _listener = AppLifecycleListener(
      onHide: () {
        if (mounted) setState(_clear);
      },
    );
    _load();
  }

  bool get _locked => _retry?.isAfter(DateTime.now()) == true;
  Future<void> _load() async {
    try {
      final cities = widget.systems ?? await IndiaSystem.list();
      String? id;
      if (widget.stop == null) {
        try {
          id = (await SharedPreferences.getInstance()).getString(_saved);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _cities = cities;
        _city = cities.where((c) => c.id == id).firstOrNull ?? cities.first;
        _mode = _city!.choices.first;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Reconnect to load the network list.');
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _listener.dispose();
    _clock.cancel();
    super.dispose();
  }

  void _clear() {
    _revision++;
    _busy = false;
    _error = null;
    _result = null;
  }

  Future<void> _choose() async {
    final next = await Navigator.push<IndiaSystem>(context, MaterialPageRoute(builder: (_) => _CityPicker(_cities)));
    if (!mounted || next == null || next == _city) return;
    setState(() {
      _clear();
      _city = next;
      _mode = next.choices.first;
      _text.clear();
    });
    if (widget.stop == null) {
      try {
        await (await SharedPreferences.getInstance()).setString(_saved, next.id);
      } catch (_) {}
    }
  }

  Future<void> _check() async {
    if (_busy || _locked || _text.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _clear();
      _busy = true;
      _retry = DateTime.now().add(const Duration(seconds: 15));
    });
    final token = _revision;
    try {
      final r = await _client.check(_city!, _mode, _text.text);
      if (mounted && token == _revision) setState(() => _result = r);
    } catch (e) {
      if (!mounted || token != _revision) return;
      setState(() {
        _error = switch (e) {
          DirectionsException(status: 'NO_MATCH') => 'No match. Check the network and spelling.',
          DirectionsException(status: 'BAD_SEARCH') => 'Enter a stop name or number, without coordinates.',
          _ => feedMessage(e),
        };
        if (e is DirectionsException && e.status == 'HTTP_429') _retry = DateTime.now().add(const Duration(minutes: 1));
        if (e is DirectionsException && e.status == 'BAD_SEARCH') _retry = null;
      });
    } finally {
      if (mounted && token == _revision) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final city = _city;
    final now = DateTime.now();
    final result = _result;
    final label = switch (_mode) {
      IndiaQuery.route => 'Route number',
      IndiaQuery.bus => 'Bus registration or fleet ID',
      IndiaQuery.stop => 'Stop name',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Live transit'), backgroundColor: AppColors.bg),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: city == null
                ? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!))
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('INDIA', style: AppText.eyebrow(AppColors.amber))),
                          TextButton.icon(
                            onPressed: () => Navigator.push<void>(
                              context,
                              MaterialPageRoute(builder: (_) => const _International()),
                            ),
                            icon: const Icon(Icons.public, size: 17),
                            label: const Text('International'),
                          ),
                        ],
                      ),
                      Card(
                        color: AppColors.card,
                        child: ListTile(
                          key: const Key('choose-india-network'),
                          onTap: _choose,
                          title: Text(city.name, style: AppText.heading(17)),
                          subtitle: Text(city.coverage),
                          trailing: const Icon(Icons.expand_more, color: AppColors.amber),
                        ),
                      ),
                      if (city.choices.length > 1)
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final m in city.choices)
                              ChoiceChip(
                                selected: _mode == m,
                                showCheckmark: false,
                                label: Text(switch (m) {
                                  IndiaQuery.route => 'Route',
                                  IndiaQuery.bus => 'Bus ID',
                                  IndiaQuery.stop => 'Stop',
                                }),
                                onSelected: (_) {
                                  if (m != _mode) {
                                    setState(() {
                                      _clear();
                                      _mode = m;
                                      _text.clear();
                                    });
                                  }
                                },
                              ),
                          ],
                        ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _text,
                        key: const Key('transit-query'),
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _check(),
                        onChanged: (_) => setState(_clear),
                        maxLength: 90,
                        decoration: InputDecoration(
                          counterText: '',
                          labelText: label,
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _text.text.isEmpty
                              ? null
                              : IconButton(
                                  onPressed: () => setState(() {
                                    _clear();
                                    _text.clear();
                                  }),
                                  icon: const Icon(Icons.clear),
                                  tooltip: 'Clear search',
                                ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: _busy || _locked || _text.text.trim().isEmpty ? null : _check,
                        icon: const Icon(Icons.refresh),
                        label: Text(
                          _busy
                              ? 'Checking…'
                              : _locked
                              ? 'Retry in ${_retry!.difference(now).inSeconds + 1} s'
                              : _mode == IndiaQuery.stop
                              ? 'Check departures'
                              : 'Find buses',
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Sends this search and the selected network to reclaim.city when you tap. Times in IST.',
                        style: AppText.body(size: 12),
                      ),
                      if (_error != null) Text(_error!, style: AppText.body(color: AppColors.amber)),
                      if (result != null) ..._results(result, city, now),
                      if (!city.gps && ['kolkata', 'wbtc'].contains(city.id)) ...[
                        const SizedBox(height: 10),
                        const Text('Bus GPS is unavailable here. Try Yatri Sathi for participating buses.'),
                        const RiderLink(
                          'Open Yatri Sathi',
                          'https://play.google.com/store/apps/details?id=in.juspay.jatrisaathi',
                        ),
                      ],
                      RiderLink('Open network map via reclaim.city', city.map),
                      const Divider(),
                      Text('Indian Railways', style: AppText.heading(18)),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: () => showLocalTrains(context),
                            child: const Text('Suburban trains'),
                          ),
                          const RiderLink('All India · NTES', ntesUrl),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (result == null) _credit(city),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  List<Widget> _results(IndiaResult r, IndiaSystem city, DateTime now) {
    final buses = r.vehicles.where((v) => v.fresh(now)).toList();
    final arrivals = r.arrivals(now);
    return [
      const Divider(height: 24),
      Text(
        'Checked ${DateFormat('HH:mm:ss').format(r.at.toUtc().add(const Duration(hours: 5, minutes: 30)))} IST',
        style: AppText.body(size: 13),
      ),
      _credit(city),
      if (_mode != IndiaQuery.stop) ...[
        Text(
          buses.isEmpty
              ? 'No fresh bus positions. Check the route or try again.'
              : '${buses.length} recent bus positions',
          style: AppText.heading(18),
        ),
        for (final v in buses) _vehicleRow(context, v, city: city),
      ] else ...[
        Text(r.stop, style: AppText.heading(17)),
        if (city.arrivals && arrivals.isEmpty) const Text('No current predictions for this stop.'),
        if (arrivals.isNotEmpty) ...[
          Text(
            'Predicted arrivals · IST',
            style: AppText.body(w: FontWeight.bold, color: AppColors.bus),
          ),
          for (final d in arrivals) _departure(d),
        ],
        if (r.scheduled.isNotEmpty)
          ExpansionTile(
            initiallyExpanded: arrivals.isEmpty,
            title: const Text('Weekday timetable · IST'),
            subtitle: const Text('Service can differ on Sundays and holidays.'),
            children: [for (final d in r.scheduled) _departure(d)],
          )
        else if (arrivals.isEmpty)
          const Text('No upcoming departures returned.'),
      ],
    ];
  }

  Widget _departure(IndiaDeparture d) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Text(d.at, style: AppText.body(w: FontWeight.bold)),
    title: Text([d.route, d.towards].where((s) => s.isNotEmpty).join(' → ')),
    subtitle: d.minutes == null
        ? null
        : Text(
            [
              if (d.bus.isNotEmpty) d.bus,
              if (d.delay != null && d.delay != 0) '${d.delay!.abs()} min ${d.delay! > 0 ? "late" : "early"}',
            ].join(' · '),
          ),
  );
}

Widget _credit(IndiaSystem city) =>
    RiderLink('${city.gps ? 'Live bus data · ' : 'Schedules · '}${city.name} via reclaim.city', city.map);

class _CityPicker extends StatefulWidget {
  const _CityPicker(this.cities);
  final List<IndiaSystem> cities;
  @override
  State<_CityPicker> createState() => _CityPickerState();
}

class _CityPickerState extends State<_CityPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final cities = widget.cities.where((c) => c.matches(query)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('India · Networks')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                onChanged: (v) => setState(() => query = v),
                decoration: const InputDecoration(labelText: 'City, state or operator', prefixIcon: Icon(Icons.search)),
              ),
            ),
            if (cities.isEmpty) const Text('No matching network.'),
            Expanded(
              child: ListView.builder(
                itemCount: cities.length,
                itemBuilder: (_, i) {
                  final c = cities[i];
                  return ListTile(
                    onTap: () => Navigator.pop(context, c),
                    title: Text(c.name),
                    subtitle: Text(c.coverage),
                    leading: Icon(
                      c.gps ? Icons.sensors : Icons.schedule,
                      color: c.gps ? AppColors.bus : AppColors.muted,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _vehicleRow(BuildContext context, NetworkVehicle v, {IndiaSystem? city, Network? network}) => ListTile(
  contentPadding: EdgeInsets.zero,
  leading: const Icon(Icons.directions_transit, color: AppColors.bus),
  title: Text([if (v.trip.route.isNotEmpty) v.trip.route, v.label].join(' · ')),
  subtitle: Text(
    [
      if (v.status.isNotEmpty) v.status + (v.stop.isEmpty ? '' : ' ${v.stop}'),
      'GPS · ${city == null ? '' : 'up to '}${DateTime.now().difference(v.observedAt).inSeconds.clamp(0, 90)} s ago',
    ].join(' · '),
  ),
  trailing: const Icon(Icons.map_outlined),
  onTap: () {
    if (!v.fresh(DateTime.now())) return;
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => _VehiclePage(v, city: city, network: network),
      ),
    );
  },
);
