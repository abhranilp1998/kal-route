import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../app/theme.dart';

import '../../../core/api/gtfs_client.dart';
import '../../../core/api/ntes_client.dart';
import '../../../core/notifications/nightly_job.dart';
import '../../../core/notifications/notification_service.dart';
import '../../guide/trip_guide.dart';
import '../../guide/install_help.dart';
import '../../plan/data/trip_planner.dart';
import '../../plan/ui/nearby_prefetch.dart';
import '../data/prefs.dart';
import 'feed_settings_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool running = false;
  bool? _notificationEnabled;
  bool _checking = false;
  AppLifecycleListener? _listener;

  @override
  void initState() {
    super.initState();
    if (backgroundJobsSupported) {
      _listener = AppLifecycleListener(onResume: _checkPermission);
      _checkPermission();
    }
  }

  @override
  void dispose() {
    _listener?.dispose();
    super.dispose();
  }

  Future<void> _checkPermission({bool prompt = false}) async {
    if (_checking) return;
    _checking = true;
    try {
      final ok = await NotificationService.enabled(prompt: prompt);
      if (!mounted) return;
      setState(() => _notificationEnabled = ok);
      if (prompt && !ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('To allow the nightly card, open Android Settings → Apps → Kal Route → Notifications.'),
          ),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _notificationEnabled = false);
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(prefsProvider);
    final notifier = ref.read(prefsProvider.notifier);
    final client = ref.watch(directionsProvider);
    final source = sourceId(client);

    Future<void> save(Prefs prefs) async {
      try {
        await notifier.update(prefs);
        if (prefs.notifyHour != p.notifyHour || prefs.notifyMinute != p.notifyMinute) {
          await scheduleNextRun(prefs.notifyHour, prefs.notifyMinute);
        }
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Could not apply all changes. Try again.')));
        }
      }
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Text('PREFERENCES', style: AppText.eyebrow()),
            const SizedBox(height: 4),
            Text('Settings', style: AppText.heading(28)),
            _sec('GETTING STARTED'),
            _group([
              _row(
                'Replay walkthrough',
                'Try a sample trip without saving anything.',
                trailing: const Icon(Icons.route_outlined, color: AppColors.amber),
                onTap: () => showTripGuide(context, ref),
              ),
              _row(
                'Installation options',
                'Android app, installed web app or browser',
                border: true,
                trailing: const Icon(Icons.install_mobile_outlined, color: AppColors.amber),
                onTap: () => showInstallHelp(context),
              ),
            ]),
            _sec('NIGHTLY PLAN'),
            _group([
              if (backgroundJobsSupported && _notificationEnabled == false)
                _row(
                  'Enable nightly notifications',
                  'Optional · Your plans are still available in the app.',
                  trailing: const Icon(Icons.notifications_off_outlined, color: AppColors.amber),
                  onTap: () => _checkPermission(prompt: true),
                ),
              _row(
                'Notify me at',
                backgroundJobsSupported
                    ? (_notificationEnabled == true ? "Tomorrow's plan arrives as one card" : 'Nightly route refresh')
                    : 'Android only · web has no background jobs',
                trailing: Text(
                  '${p.notifyHour.toString().padLeft(2, '0')}:${p.notifyMinute.toString().padLeft(2, '0')}',
                  style: AppText.body(size: 15, w: FontWeight.w700, color: AppColors.amber),
                ),
                onTap: !backgroundJobsSupported
                    ? null
                    : () async {
                        final t = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay(hour: p.notifyHour, minute: p.notifyMinute),
                        );
                        if (t != null) await save(p.copyWith(notifyHour: t.hour, notifyMinute: t.minute));
                      },
              ),
              _row(
                'Buffer',
                'Extra time before you leave',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _stepBtn(
                      '−',
                      p.bufferMinutes > 0 ? () => save(p.copyWith(bufferMinutes: p.bufferMinutes - 1)) : null,
                    ),
                    SizedBox(
                      width: 56,
                      child: Text(
                        '${p.bufferMinutes} min',
                        textAlign: TextAlign.center,
                        style: AppText.body(size: 15, w: FontWeight.w700, color: AppColors.amber),
                      ),
                    ),
                    _stepBtn(
                      '+',
                      p.bufferMinutes < 30 ? () => save(p.copyWith(bufferMinutes: p.bufferMinutes + 1)) : null,
                    ),
                  ],
                ),
              ),
            ]),
            _sec('ROUTES'),
            _group([
              _row('Priority', 'Rank available options. Missing fares use travel time.'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Row(
                  children: [
                    for (final (key, label) in const [
                      ('fastest', 'Fastest'),
                      ('cheapest', 'Cheapest'),
                      ('least_changes', 'Few changes'),
                    ]) ...[
                      if (key != 'fastest') const SizedBox(width: 6),
                      Expanded(child: _radio(label, p.priority == key, () => save(p.copyWith(priority: key)))),
                    ],
                  ],
                ),
              ),
              _row(
                'Avoid long walks',
                'Prefer routes with up to 15 min walking',
                trailing: Switch(
                  value: p.avoidLongWalks,
                  activeThumbColor: AppColors.onAmber,
                  activeTrackColor: AppColors.amber,
                  onChanged: (v) => save(p.copyWith(avoidLongWalks: v)),
                ),
                border: true,
              ),
            ]),
            _sec('TOOLS'),
            _group([
              _row(
                'Run nightly job now',
                backgroundJobsSupported && _notificationEnabled == true
                    ? 'Fetch routes and send the card'
                    : 'Refresh routes and see the summary here',
                trailing: running
                    ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.play_arrow_rounded, color: AppColors.amber),
                onTap: running ? null : _runNow,
              ),
              if (backgroundJobsSupported)
                _row(
                  'Battery optimisation',
                  "Turn off so the nightly job isn't killed",
                  trailing: const Icon(Icons.chevron_right, color: AppColors.muted),
                  onTap: () => _batteryInfo(context),
                ),
            ]),
            _sec('DATA SOURCES'),
            _group([
              if (client is GtfsClient)
                _row(
                  'Transit feeds',
                  client.realtimeUrl.isEmpty
                      ? 'Train checks on request · Optional vehicle feed'
                      : 'Kolkata timetable · Check live coverage and freshness',
                  trailing: const Icon(Icons.chevron_right, color: AppColors.amber),
                  onTap: () async {
                    await Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => FeedSettingsScreen(client: client)));
                    if (mounted) setState(() {});
                  },
                )
              else
                _row('Route provider', sourceLabel(source)),
              _row(
                'Data credits',
                'Calcutta Transport and © OpenStreetMap contributors · ODbL 1.0',
                trailing: const Icon(Icons.open_in_new, color: AppColors.muted),
                border: true,
                onTap: () => _open('https://github.com/arkodeepg/calcutta-transport/blob/main/CREDITS.md'),
              ),
              _row(
                'Privacy',
                'Trips and pins stay on this device. Location is optional. Map tiles load online. '
                    'Copy & open NTES puts the train number on your clipboard. '
                    'Train checks send the number and start date to ${NtesClient.enabled ? "the NTES gateway and, if needed, Loko" : "Loko"}. '
                    'Checking a departure board sends the station code to Loko. '
                    'Opening Google Maps shares both pins with Google.',
                border: true,
              ),
            ]),
            if (client is GtfsClient) ...[
              _sec('LOCATION'),
              _group([const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: NearbySwitch())]),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _open(String url) async {
    try {
      if (await launchUrl(Uri.parse(url))) return;
    } catch (_) {
      /* report below */
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open the link.')));
  }

  Future<void> _runNow() async {
    if (running) return;
    setState(() => running = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final s = await runNightlyPlan(ref.read(databaseProvider), ref.read(directionsProvider), ref.read(prefsProvider));
      var status = '';
      if (backgroundJobsSupported && s.tripCount > 0) {
        try {
          final sent = await NotificationService.show(title: s.title, body: s.body, payload: 'tomorrow');
          status = sent ? 'Notification submitted' : 'Notifications are disabled';
        } catch (_) {
          status = 'Could not send notification';
        }
      }
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 7),
            content: Text([s.title, s.body, if (status.isNotEmpty) status].join('\n')),
          ),
        );
      }
    } catch (_) {
      if (mounted) messenger.showSnackBar(const SnackBar(content: Text('Could not refresh trips. Try again.')));
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  void _batteryInfo(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => AlertDialog(
      backgroundColor: AppColors.card,
      title: const Text('Keep nightly plans running'),
      content: const Text(
        'Xiaomi, Oppo, Vivo and Realme phones often kill background apps. Open Settings → Apps → '
        'Kal Route → Battery and choose "No restrictions" so the nightly plan arrives on time.',
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Got it'))],
    ),
  );

  Widget _sec(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
    child: Text(s, style: AppText.eyebrow()),
  );

  Widget _group(List<Widget> children) => Material(
    color: AppColors.card,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: Column(children: children),
  );

  Widget _row(String title, String sub, {Widget? trailing, VoidCallback? onTap, bool border = false}) => InkWell(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.all(16),
      decoration: border
          ? const BoxDecoration(
              border: Border(top: BorderSide(color: AppColors.line)),
            )
          : null,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.body(size: 15, w: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(sub, style: AppText.body(size: 12, color: AppColors.muted)),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );

  Widget _stepBtn(String s, VoidCallback? onTap) => Material(
    color: AppColors.card2,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: SizedBox(
        width: 32,
        height: 32,
        child: Center(child: Text(s, style: AppText.body(size: 18))),
      ),
    ),
  );

  Widget _radio(String label, bool on, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
      decoration: BoxDecoration(
        color: on ? AppColors.amber.withValues(alpha: 0.14) : AppColors.card2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: on ? AppColors.amber : Colors.transparent, width: 1.5),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppText.body(size: 12, w: FontWeight.w600, color: on ? AppColors.amber : AppColors.muted),
      ),
    ),
  );
}
