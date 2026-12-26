import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../core/api/gtfs_client.dart';
import '../../../core/utils/time_utils.dart';
import '../../places/data/place.dart';
import '../../plan/data/trip.dart';
import '../../plan/data/trip_planner.dart';
import '../../plan/ui/route_options.dart';
import '../../route/data/route_result.dart';
import '../../route/ui/service_updates.dart';

/// This draft never enters the saved trip database. Use no extra departure
/// buffer for a rider who is already travelling. Keep an outstanding break.
class JourneyOptions extends ConsumerStatefulWidget {
  const JourneyOptions({
    super.key,
    required this.origin,
    required this.to,
    required this.deadline,
    this.via,
    this.minutes = 0,
  });
  final Place origin, to;
  final DateTime deadline;
  final Place? via;
  final int minutes;
  @override
  ConsumerState<JourneyOptions> createState() => _JourneyOptionsState();
}

class _JourneyOptionsState extends ConsumerState<JourneyOptions> {
  late DateTime by;
  int index = 0;
  String? error;
  List<RouteResult> routes = [];
  bool busy = false;
  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    by = widget.deadline.isAfter(now) ? widget.deadline : now.add(const Duration(minutes: 90));
    _search();
  }

  Future<void> _search() async {
    setState(() {
      busy = true;
      error = null;
      routes = [];
      index = 0;
    });
    try {
      final client = ref.read(directionsProvider);
      if (client is! GtfsClient) throw StateError('Timetable unavailable');
      final draft = Trip(
        date: DateUtils.dateOnly(by),
        fromPlaceId: widget.origin.id,
        toPlaceId: widget.to.id,
        viaPlaceId: widget.via?.id,
        breakMinutes: widget.via == null ? 0 : widget.minutes,
        arriveBy: by,
      );
      var choices = <RouteResult>[];
      await planTrip(
        draft,
        from: widget.origin,
        to: widget.to,
        via: widget.via,
        client: client,
        prefs: ref.read(prefsProvider).copyWith(bufferMinutes: 0),
        onOptions: (r) => choices = r,
      );
      if (!mounted) return;
      setState(() {
        routes = choices;
        if (choices.isEmpty) error = 'No option reaches your destination by this time. Try a later arrival.';
      });
    } catch (e) {
      if (mounted) setState(() => error = routeError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Routes from here', style: AppText.heading(22)),
          const SizedBox(height: 6),
          Text(
            [
              widget.origin.name,
              if (widget.via != null) '${widget.via!.name} (${widget.minutes} min)',
              widget.to.name,
            ].join(' → '),
          ),
          Text(
            'Only this journey changes. Your saved plan stays the same.',
            style: AppText.body(size: 13, color: AppColors.muted),
          ),
          const SizedBox(height: 12),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text('Arrive by ${fmtShortDay(by)} · ${fmtTime(by)}', style: AppText.body(w: FontWeight.w700)),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () {
                        by = by.add(const Duration(minutes: 30));
                        _search();
                      },
                child: const Text('+30 min'),
              ),
            ],
          ),
          if (busy) const LinearProgressIndicator(),
          if (error != null) ...[
            Text(error!, style: AppText.body(color: AppColors.amber)),
            TextButton(onPressed: _search, child: const Text('Try again')),
          ],
          if (routes.isNotEmpty) ...[
            RouteOptions(
              routes: routes,
              selectedIndex: index,
              bufferMinutes: 0,
              onSelected: (i) => setState(() => index = i),
            ),
            Text('Leave ${fmtTime(routes[index].leaveAt)} · Timetable estimate', style: AppText.body()),
            ServiceUpdates(key: ValueKey(index), route: routes[index], arriveBy: by),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                if (!routes[index].leaveAt.isAfter(DateTime.now())) {
                  _search();
                  return;
                }
                Navigator.pop(context, (route: routes[index], deadline: by));
              },
              child: const Text('Follow this route'),
            ),
          ],
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep current route')),
        ],
      ),
    ),
  );
}
