import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme.dart';
import '../../../app/widgets.dart';
import '../../../core/api/gtfs_client.dart';

class FeedSettingsScreen extends StatefulWidget {
  const FeedSettingsScreen({super.key, required this.client});

  final GtfsClient client;

  @override
  State<FeedSettingsScreen> createState() => _FeedSettingsScreenState();
}

class _FeedSettingsScreenState extends State<FeedSettingsScreen> {
  late final _url = TextEditingController(text: widget.client.realtimeUrl);
  late Future<GtfsFeed> _schedule = widget.client.schedule();
  int _revision = 0;
  bool _testing = false, _saving = false, _expired = false;
  String? _error;
  GtfsRealtime? _result;
  Timer? _expiry;

  bool get _busy => _testing || _saving;

  @override
  void initState() {
    super.initState();
    _error = widget.client.realtimeError;
    final latest = widget.client.latest;
    if (latest != null && widget.client.realtimeUrl.isNotEmpty) _showResult(latest);
  }

  @override
  void dispose() {
    _expiry?.cancel();
    _url.dispose();
    super.dispose();
  }

  void _invalidate() {
    _revision++;
    _expiry?.cancel();
    _result = null;
    _expired = false;
    _error = null;
  }

  void _refresh() {
    if (_busy) return;
    setState(() {
      _invalidate();
      _schedule = widget.client.schedule(refresh: true);
    });
  }

  static bool _matches(GtfsRealtime result) =>
      result.matchedTrips > 0 && (result.vehicleCount > 0 || result.predictionCount > 0);

  void _showResult(GtfsRealtime result) {
    _result = result;
    if (!_matches(result)) return;
    _expired = !result.hasFreshData(DateTime.now());
    if (_expired) return;
    // Individual observations can expire earlier than the feed header.
    _expiry = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (result.hasFreshData(DateTime.now())) return;
      timer.cancel();
      if (mounted) setState(() => _expired = true);
    });
  }

  Future<void> _test() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final input = _url.text.trim();
    setState(_invalidate);
    if (!validFeedUrl(input)) {
      setState(() => _error = 'Use a public HTTPS URL without credentials, a query or a fragment.');
      return;
    }
    final revision = _revision;
    setState(() => _testing = true);
    try {
      final result = await widget.client.testRealtime(input);
      // Typing during the request invalidates it even if the original URL
      // is pasted back before the network finishes.
      if (!mounted || revision != _revision) return;
      setState(() => _showResult(result));
    } catch (error) {
      if (mounted && revision == _revision) setState(() => _error = feedMessage(error));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _apply({bool reset = false}) async {
    if (_busy) return;
    final verified = _result;
    if (!reset) {
      if (verified == null || !_matches(verified)) return;
      if (_expired || !verified.hasFreshData(DateTime.now())) {
        setState(() => _expired = true);
        return;
      }
    }
    setState(() => _saving = true);
    try {
      if (reset) {
        await widget.client.resetRealtime();
      } else {
        await widget.client.saveRealtime(_url.text.trim(), verified!);
      }
      if (!mounted) return;
      setState(() {
        if (reset) _invalidate();
        _url.text = widget.client.realtimeUrl;
        _error = null;
      });
      _message(reset ? 'Default feed settings restored.' : 'Live feed saved on this device.');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _invalidate();
        _error = feedMessage(error);
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _open(String url) async {
    try {
      if (await launchUrl(Uri.parse(url))) return;
    } catch (_) {
      // Give the same feedback if the operating system has no browser.
    }
    if (mounted) _message('Could not open the link.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Row(
                  children: [
                    IconSquare(icon: Icons.chevron_left, tooltip: 'Back', onTap: () => Navigator.maybePop(context)),
                    Expanded(
                      child: Text('Data feeds', textAlign: TextAlign.center, style: AppText.heading(20)),
                    ),
                    IconButton(
                      tooltip: 'Refresh timetable',
                      icon: const Icon(Icons.refresh),
                      onPressed: _busy ? null : _refresh,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('AUTOMATIC UPDATES', style: AppText.eyebrow()),
                      const SizedBox(height: 10),
                      _liveSettings(),
                      const SizedBox(height: 24),
                      Text('PLANNER TIMETABLE', style: AppText.eyebrow()),
                      const SizedBox(height: 10),
                      _scheduleDetails(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _liveSettings() {
    final active = widget.client.realtimeUrl;
    final result = _result;
    final sameSource = active == _url.text.trim();
    final verified = result != null && !_expired && _matches(result);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(active.isEmpty ? 'Timetable only' : 'Live provider saved', style: AppText.heading(19)),
          const SizedBox(height: 5),
          _detail(
            active.isEmpty
                ? 'Use Local trains for NTES and the Loko fallback. This setting is for automatic GTFS Realtime updates only. Never enter a provider key.'
                : 'Using ${Uri.tryParse(active)?.host ?? 'saved provider'} when updates are available. Test to check coverage.',
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('feed-url'),
            controller: _url,
            enabled: !_saving,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(_invalidate),
            decoration: InputDecoration(
              labelText: 'Live feed URL',
              hintText: 'https://…',
              suffixIcon: _url.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear input',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: _saving
                          ? null
                          : () => setState(() {
                              _url.clear();
                              _invalidate();
                            }),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          _detail(
            'Public GTFS Realtime · Protobuf or JSON. Never enter a key or password. This device contacts the provider directly.',
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('feed-test'),
            onPressed: _busy || _url.text.trim().isEmpty ? null : _test,
            child: Text(
              _testing
                  ? 'Testing…'
                  : result == null
                  ? 'Test feed'
                  : 'Test again',
            ),
          ),
          if (_testing || _saving) const LinearProgressIndicator(),
          if (_error != null) _status(_error!, good: false),
          if (result != null) ...[
            _status(
              _expired
                  ? 'Test expired. Run it again to check current data.'
                  : !_matches(result)
                  ? 'No usable updates matched this timetable. Check the provider and trip IDs.'
                  : sameSource
                  ? 'Saved feed matched the timetable.'
                  : 'Feed matches the timetable. Save to use it.',
              good: verified,
            ),
            _detail('Feed timestamp · ${_timestamp(result.timestamp)}'),
            _detail('Format · ${result.format}'),
            _detail('Matched against timetable ${result.feedVersion}'),
            _counts([
              ('Matching trips', result.matchedTrips),
              ('Vehicles', result.vehicleCount),
              ('Trip updates', result.updateCount),
              ('Trips with predictions', result.predictionCount),
              ('Bus runs with positions or predictions', result.busObservations),
            ]),
            if (verified && !sameSource)
              FilledButton(
                key: const Key('feed-save'),
                onPressed: _busy ? null : _apply,
                child: const Text('Save feed'),
              ),
          ],
          if (active != GtfsClient.defaultRealtimeUrl)
            TextButton(
              key: const Key('feed-reset'),
              onPressed: _busy ? null : () => _apply(reset: true),
              child: Text(GtfsClient.defaultRealtimeUrl.isEmpty ? 'Remove live feed' : 'Restore default feed'),
            ),
          const SizedBox(height: 8),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            title: Text('Provider setup', style: AppText.body(w: FontWeight.w600)),
            children: [
              _detail(
                'Ask your operator for a direct, public HTTPS link without a query or fragment. '
                'Use a complete GTFS Realtime 2.0 snapshot in binary Protobuf or JSON format. '
                'For web access, allow cross-origin requests (CORS).\n\n'
                'Match trip IDs and service dates to the selected timetable. Include a start time for frequency-based trips. '
                'Timestamp the feed and each vehicle position or prediction within the last 90 seconds. '
                'Test the URL, then save before the result expires.',
              ),
              _link('GTFS Realtime reference', 'https://gtfs.org/documentation/realtime/reference/'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _scheduleDetails() => AppCard(
    child: FutureBuilder<GtfsFeed>(
      future: _schedule,
      builder: (context, state) {
        final feed = state.data;
        final fetched = widget.client.fetchedAt;
        final source = widget.client.endpoint;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              source == GtfsClient.defaultFeed ? 'Calcutta Transport' : 'Transit schedules',
              style: AppText.heading(19),
            ),
            const SizedBox(height: 5),
            if (state.connectionState != ConnectionState.done) ...[
              _detail('Loading timetable…'),
              const SizedBox(height: 10),
              const LinearProgressIndicator(),
            ] else if (state.hasError) ...[
              _status(feedMessage(state.error!), good: false),
              TextButton(onPressed: _busy ? null : _refresh, child: const Text('Retry timetable')),
            ] else if (feed != null) ...[
              _detail('${_date(feed.startDate)} – ${_date(feed.endDate)}'),
              _detail('Version ${feed.version}'),
              if (fetched != null) _detail('Downloaded ${_timestamp(fetched, feed)}'),
              _coverage(feed),
            ],
            const Divider(height: 24),
            if (validFeedUrl(source)) _link('Timetable ZIP', source),
            _link('Data sources and credits', 'https://github.com/arkodeepg/calcutta-transport/blob/main/CREDITS.md'),
          ],
        );
      },
    ),
  );

  Widget _coverage(GtfsFeed feed) {
    final day = feed.agencyTime(DateTime.now());
    final tomorrow = DateTime.utc(day.year, day.month, day.day + 1);
    final region = feed.zone.split('/').last.replaceAll('_', ' ');
    final date = tomorrow.year * 10000 + tomorrow.month * 100 + tomorrow.day;
    final covered = date >= feed.startDate && date <= feed.endDate;
    final scheduled = <(String, String)>{};
    final lines = <String, Set<String>>{};
    for (final trip in feed.trips) {
      final id = trip.routeId ?? trip.line;
      (lines[trip.mode] ??= {}).add(id);
      if (covered && trip.calendar.runsOn(tomorrow)) scheduled.add((trip.mode, id));
    }
    final routes = lines.values.fold(0, (count, ids) => count + ids.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _counts([
          ('Routes', routes),
          ('Stops', feed.stops.length),
          ('Trip records', feed.trips.length),
          ('Transfers', feed.transfers.length),
        ]),
        Wrap(
          spacing: 14,
          runSpacing: 8,
          children: [
            for (final mode in lines.keys.toList()..sort())
              ModeDot(mode: mode, label: '${modeLabel(mode)} · ${lines[mode]!.length}'),
          ],
        ),
        const SizedBox(height: 12),
        _detail('Counts cover the entire timetable. Frequency-based times are estimates.'),
        _status(
          covered
              ? '${_date(date)} in $region · ${scheduled.length} of $routes routes scheduled'
              : 'The timetable does not cover ${_date(date)} in $region. Refresh to check for an update.',
          good: scheduled.isNotEmpty,
        ),
      ],
    );
  }

  Widget _counts(List<(String, int)> counts) => LayoutBuilder(
    builder: (context, constraints) {
      final width =
          constraints.maxWidth / (constraints.maxWidth >= 220 * MediaQuery.textScalerOf(context).scale(1) ? 2 : 1);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Wrap(
          runSpacing: 12,
          children: [
            for (final (label, count) in counts)
              SizedBox(
                width: width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(NumberFormat.decimalPattern('en_IN').format(count), style: AppText.leave(20)),
                    _detail(label),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _status(String message, {required bool good}) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(
        message,
        style: AppText.body(color: good ? AppColors.bus : AppColors.amber, w: FontWeight.w600),
      ),
    ),
  );

  Widget _link(String title, String url) => TextButton(
    onPressed: () => _open(url),
    child: Row(
      children: [
        Expanded(child: Text(title)),
        const SizedBox(width: 8),
        const Icon(Icons.open_in_new, size: 16),
      ],
    ),
  );

  Widget _detail(String text) => Text(text, style: AppText.body(size: 13, color: const Color(0xFFADB3BA)));

  String _date(int value) =>
      DateFormat('d MMM yyyy').format(DateTime.utc(value ~/ 10000, value ~/ 100 % 100, value % 100));

  String _timestamp(DateTime value, [GtfsFeed? feed]) {
    final time = (feed ?? widget.client.loadedFeed)?.agencyTime(value) ?? value.toUtc();
    return '${DateFormat('d MMM yyyy, HH:mm:ss').format(time)} ${time.timeZoneName}';
  }
}
