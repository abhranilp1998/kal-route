import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';
import '../../../app/widgets.dart';
import '../../../core/utils/time_utils.dart';
import '../../route/data/local_rail.dart';
import '../../route/ui/local_trains.dart';
import '../data/nearby_prefetch.dart';

class NearbySwitch extends ConsumerWidget {
  const NearbySwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(prefsProvider.select((p) => p.prefetchNearby));
    return SwitchListTile(
      key: const Key('prefetch-nearby'),
      contentPadding: EdgeInsets.zero,
      title: Text('Prepare nearby stops', style: AppText.body(w: FontWeight.w700)),
      subtitle: Text(
        'Use your location now and when you open Plan. Results stay on this device for up to two minutes. Turn off to clear. No background tracking.',
        style: AppText.body(size: 13, color: AppColors.muted),
      ),
      value: enabled,
      activeThumbColor: AppColors.onAmber,
      activeTrackColor: AppColors.amber,
      onChanged: (value) async {
        if (!value) ref.read(nearbyPrefetchProvider.notifier).clear();
        final prefs = ref.read(prefsProvider);
        try {
          final saving = ref.read(prefsProvider.notifier).update(prefs.copyWith(prefetchNearby: value));
          if (value) unawaited(ref.read(nearbyPrefetchProvider.notifier).refresh(prompt: true));
          await saving;
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Could not save this preference. Check it when you reopen the app.')),
            );
          }
        }
      },
    );
  }
}

class NearbyOverview extends ConsumerStatefulWidget {
  const NearbyOverview({super.key, required this.open});
  final VoidCallback open;

  @override
  ConsumerState<NearbyOverview> createState() => _NearbyOverviewState();
}

class _NearbyOverviewState extends ConsumerState<NearbyOverview> {
  late final AppLifecycleListener _listener;
  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: _prepare);
    _prepare();
  }

  void _prepare() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      ref.read(nearbyPrefetchProvider.notifier).refresh(prompt: false);
    });
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(nearbyPrefetchProvider);
    final now = DateTime.now();
    final results = snapshot.fresh(now) ? snapshot.results : null;
    final first = results?.firstOrNull;
    final train = snapshot.train;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    results == null ? 'NEAR YOU' : 'NEAR YOU · ${fmtTime(snapshot.at!.toLocal())}',
                    style: AppText.eyebrow(AppColors.amber),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh location',
                  icon: const Icon(Icons.my_location, size: 18),
                  onPressed: snapshot.busy
                      ? null
                      : () => ref.read(nearbyPrefetchProvider.notifier).refresh(prompt: true),
                ),
              ],
            ),
            if (snapshot.busy) ...[
              Text('Finding nearby stops…', style: AppText.body()),
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ] else if (results == null)
              Text(snapshot.problem ?? 'Tap the location icon for a fresh reading.', style: AppText.body(size: 13))
            else if (first == null)
              Text('No timetable stops within 3 km. You can choose another area.', style: AppText.body(size: 13))
            else ...[
              Text('${first.stop.name} · ${first.distanceLabel}', style: AppText.body(size: 15, w: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                '${first.lines.keys.map(modeLabel).join(" · ")} · Straight-line distance${accuracyHint(snapshot)}',
                style: AppText.body(size: 12.5, color: AppColors.muted),
              ),
              if (train != null && train.at.isAfter(now)) ...[
                const Divider(height: 18),
                Text(
                  'Scheduled today · ${fmtTime(railClock(train.at))} IST',
                  style: AppText.body(size: 13, color: AppColors.amber, w: FontWeight.w600),
                ),
                Text(
                  '${train.number} · ${train.station} (${train.distance}) → ${train.destination}',
                  style: AppText.body(size: 13),
                ),
              ],
            ],
            Wrap(
              spacing: 10,
              children: [
                TextButton(onPressed: widget.open, child: Text(first == null ? 'Choose area' : 'View stops')),
                if (first != null && train != null && train.at.isAfter(now))
                  TextButton(
                    onPressed: () => showLocalTrains(context, station: train.station),
                    child: const Text('Departures'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String accuracyHint(NearbySnapshot snapshot) {
  final metres = snapshot.accuracy ?? 0;
  return metres >= 50 ? ' · GPS accuracy about ${metres.round()} m' : '';
}
