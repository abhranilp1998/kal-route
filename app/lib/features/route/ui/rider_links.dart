import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme.dart';
import '../data/local_rail.dart';
import '../data/route_result.dart';

const ntesUrl = 'https://enquiry.indianrail.gov.in/mntes/';
const _yatriStore = 'https://play.google.com/store/apps/details?id=in.juspay.jatrisaathi';
const _passengerApps = MethodChannel('com.abhranil.commute_planner/passenger_apps');
bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

// The bridge only receives one of these method names. Even an exact train
// number stays out of the intent. Copying is a separate rider action.
String? _launchMethod(String url) => switch (url) {
  ntesUrl => 'openNtes',
  _yatriStore => 'openYatriSathi',
  _ => null,
};

// BusBusGo uses its own catalogue IDs. These passenger pages were checked
// against the 20261006 Kolkata timetable. They open a corridor, not a
// specific bus or direction. Never construct a URL from a rider's search.
String? _busPage(RouteLeg leg) => switch ((leg.line, leg.ride?.tripId, leg.headsign)) {
  ('45', 'bus_45_d0', 'Baishnabghata') || ('45', 'bus_45_d1', 'Airport 1no') => '1db5438c921b8922e84e',
  ('45B', 'bus_45b_d0', 'Garia Station') || ('45B', 'bus_45b_d1', 'Building More') => 'a8520d168d34a7e64010',
  ('VS-1', 'bus_vs1_d0', 'Esplanade L20') || ('VS-1', 'bus_vs1_d1', 'Kaikhali') => '02fef0f89b767d2ebfd1',
  ('VS-2', 'bus_vs2_d0', 'Howrah Station') || ('VS-2', 'bus_vs2_d1', 'Kaikhali') => '2835e736f36a802d1efc',
  _ => null,
};

/// Only open a passenger service on a tap. The only dynamic URL components
/// are a train number, station code or a checked train position. Never include a saved pin.
class RiderLink extends StatelessWidget {
  const RiderLink(this.label, this.url, {super.key, this.beforeOpen, this.primary = false, this.appFirst = true});
  final String label, url;
  final VoidCallback? beforeOpen;
  final bool primary, appFirst;

  @override
  Widget build(BuildContext context) {
    Future<void> open() async {
      beforeOpen?.call();
      final method = appFirst && _android ? _launchMethod(url) : null;
      if (method != null) {
        try {
          if (await _passengerApps.invokeMethod<bool>(method) == true) return;
        } on PlatformException {
          // An Android policy can block launching the installed application.
        } on MissingPluginException {
          // An older host can still open the public passenger link.
        }
        if (!context.mounted) return;
      }
      try {
        if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication, webOnlyWindowName: '_blank')) return;
      } catch (_) {
        /* Show the same action for blocked links and missing browsers. */
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              url == ntesUrl
                  ? 'NTES didn’t open. Try RailOne or call 139.'
                  : 'Could not open the link. Check your browser.',
            ),
          ),
        );
      }
    }

    if (primary) {
      return FilledButton.icon(
        onPressed: open,
        icon: const Icon(Icons.open_in_new, size: 17),
        label: Text(label, textAlign: TextAlign.center),
      );
    }
    return TextButton.icon(
      style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), alignment: Alignment.centerLeft),
      onPressed: open,
      icon: const Icon(Icons.open_in_new, size: 15),
      label: Text(
        label,
        style: AppText.body(size: 13, color: AppColors.amber, w: FontWeight.w600),
      ),
    );
  }
}

class RiderLinks extends StatelessWidget {
  const RiderLinks(this.route, {super.key});
  final RouteResult route;

  @override
  Widget build(BuildContext context) {
    final modes = route.legs.map((l) => l.mode).toSet();
    final metro = route.legs.where((l) => l.mode == 'METRO').map((l) => l.line?.split(' ').first).toSet();
    const timetables = {'Blue': 128, 'Green': 129, 'Purple': 130, 'Orange': 131, 'Yellow': 132};
    final trains = route.legs.map(trainNumber).whereType<String>().toSet();
    final links = <Widget>[
      if (modes.contains('TRAIN')) ...[
        _note('Check service changes with Indian Railways. For a different date, select the day the train starts.'),
        const RiderLink('Indian Railways · NTES', ntesUrl),
        if (_android) const RiderLink('NTES website', ntesUrl, appFirst: false),
        for (final number in trains) RiderLink('RailRadar · $number', 'https://railradar.in/train-status/$number'),
      ],
      if (metro.isNotEmpty) ...[
        _note('Metro Railway Kolkata publishes day-specific timetables. Check notices for service changes.'),
        for (final line in metro)
          if (timetables.containsKey(line))
            RiderLink(
              '$line Line timetable',
              'https://mtp.indianrailways.gov.in/offerings/schemes-and-services/preview/${timetables[line]}',
            ),
        const RiderLink('Metro service notices', 'https://mtp.indianrailways.gov.in/documents/press-release'),
      ],
      if (modes.contains('BUS')) ...[..._busLinks()],
      if (modes.contains('FERRY')) ...[
        _note('Confirm the next sailing and boarding jetty at the ghat.'),
        const RiderLink(
          'West Bengal ferry information',
          'https://transport.wb.gov.in/transport-services/ferry-services/passenger-ferry-services/',
        ),
      ],
      if (modes.contains('TRAM')) ...[
        _note('Confirm tram operation before relying on this connection.'),
        const RiderLink('Calcutta Tramways · contacts', 'https://www.calcuttatramways.com/contact-us/'),
      ],
      if (modes.contains('AUTO'))
        _note('Shared auto departures are estimates. Confirm the destination, wait and fare at the stand.'),
    ];
    if (links.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      title: Text('Check with operators', style: AppText.body(w: FontWeight.w600)),
      children: links,
    );
  }

  List<Widget> _busLinks() {
    final buses = route.legs.where((leg) => leg.mode == 'BUS');
    final reviewed = route.feedVersion == '20261006';
    final pages = <String, String>{};
    if (reviewed) {
      for (final bus in buses) {
        if (_busPage(bus) case final String page) pages[bus.line!] = page;
      }
    }
    // The GTFS trips stop at Kaikhali even where the public route name
    // mentions the airport. Avoid promising a terminal pickup or drop-off.
    final airport =
        reviewed &&
        buses.any(
          (bus) => {'VS-1', 'VS-2', 'AC-39'}.contains(bus.line) && (bus.from == 'Kaikhali' || bus.to == 'Kaikhali'),
        );
    return [
      if (airport) _note('This timetable stops at Kaikhali. Confirm airport service before boarding.'),
      _note(
        'BusBusGo shows rider reports. Check the direction and report time. A missing report does not mean the bus is cancelled.',
      ),
      for (final page in pages.entries)
        RiderLink('BusBusGo · ${page.key} sightings', 'https://www.busbusgo.in/community/ref-route-${page.value}'),
      if (buses.any((bus) => !reviewed || _busPage(bus) == null))
        const RiderLink('BusBusGo · search by route', 'https://www.busbusgo.in/'),
      _note(
        'For participating buses, try Where Is My Bus in Yatri Sathi. WBTC notices and contacts cover state buses.',
      ),
      if (_android) ...[
        _note('Opens Yatri Sathi if installed, or Google Play otherwise. Select your route in the app.'),
        const RiderLink('Open Yatri Sathi', _yatriStore),
      ],
      const RiderLink('Yatri Sathi · Google Play', _yatriStore, appFirst: false),
      const RiderLink('WBTC · bus notices', 'https://www.calcuttatramways.com/notice/'),
      const RiderLink(
        'WBTC · control room numbers (PDF)',
        'https://www.calcuttatramways.com/wp-content/uploads/2026/07/control_room_order_of_3_stus.pdf',
      ),
    ];
  }

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(text, style: AppText.body(size: 13)),
  );
}
