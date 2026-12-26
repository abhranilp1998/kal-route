# Live transit in India

Reviewed 26 December 2026 for Kal Route 1.2.0. India is the default. The first selection is Kolkata and the app remembers a rider's choice of network. **Plan → Live transit** opens the local directory. Selecting a network does not start a download or request location.

## What riders can check

The [Reclaim system catalogue](https://api.reclaim.city/transit/v1/systems) advertised 73 systems. The [bundled index](../app/assets/india_transit.json) includes the 72 with a useful lookup. 70 offer timetable searches, 16 advertise bus positions and 12 advertise predicted arrivals. These categories overlap. Operators and statewide networks can share cities. A capability flag cannot establish that a vehicle is running now.

| Public check | What came back during testing |
|---|---|
| Delhi DTC and cluster buses, 534 | Route search returned vehicle observations. A mobile browser opened an individual bus on the map. Kashmere Gate returned predictions. |
| Bengaluru BMTC, KIA-8 | Both recent and older observations. Kempegowda Bus Station returned predicted arrivals. |
| Chennai MTC, 21G | Positions of different ages. The app drops old ones. |
| Mumbai region, 1 | Operator results included a route variant. Check the route on the vehicle row before boarding. |
| Kolkata, Esplanade | Weekday timetable. Neither Kolkata nor WBTC advertised bus GPS. |

The other GPS listings include Pune, Ahmedabad, Chandigarh, APSRTC, TGSRTC, Gujarat City Buses, Haryana Roadways, Kerala KSRTC, MP City Buses, OSRTC, Rajasthan Roadways and UPSRTC. Availability varies by service hours, provider health and observation age. The sample checks above do not certify every system.

- Search by route, fleet or registration ID where supported. Tap a vehicle, then **Update position** for another observation of that vehicle. A changed assignment prompts a destination check. Map tiles come from [OpenStreetMap](https://www.openstreetmap.org/copyright).
- Enter a public stop name where timetables are available. Check the returned stop name. Predictions and weekday times have separate headings. Holidays and Sundays can differ. Indian departure times use IST. The network picker understands common local names, and the search converts Indian-script digits. Provider spelling still matters.
- In a Kolkata bus journey, **Check stop** starts a lookup with the next stop. The rider confirms the request. The phone's foreground GPS and manual progress are independent of operator observations. A similar route number never assigns a bus to the saved trip.
- For Kolkata and WBTC try [Yatri Sathi](https://play.google.com/store/apps/details?id=in.juspay.jatrisaathi) for participating buses. [BusBusGo](https://www.busbusgo.in/data) is a separate passenger service. Neither supplies a confirmed compatible citywide public feed for this release.
- For Indian Railways, [NTES](https://enquiry.indianrail.gov.in/mntes/) provides the national passenger enquiry service. For mapped suburban services, [Loko](https://loko.devh.in/docs) supports individual in-app checks under its [usage terms](https://loko.devh.in/terms). Confirm platforms and disruptions with the operator. See [Kolkata research](kolkata/README.md).

## Data handling and limits

The [Transit API documentation and terms](https://api.reclaimchennai.city/docs/) describe public lookups, source delays, caching and attribution. The app sends the selected system and the submitted query to the buses or departures endpoint. No account, API key, phone location or saved trip is attached. Do not enter personal information. No provider request runs when the rider types. The app stores only the preferred Indian network from this screen. It credits the operator and links to its map via reclaim.city.

The app limits retries, allows for up to 15 seconds of cache age and checks the ages of the feed and individual fixes. It drops old, malformed or ambiguous observations. Live information expires within 90 seconds. Some systems report less often, so an empty result is possible on an operating route. The app never fabricates movement between fixes. A prediction is an estimate. Source timestamps may describe collection time where a device timestamp is unavailable.

These are interactive lookups. Continuous polling needs a shared server cache and coordination with the provider for heavier use. Raw location rights remain with the respective operators. Seek operator approval before archiving or distributing raw data. The Git repository includes network metadata only. Automatic updates for a saved trip remain disabled by default. The [feed contract](../RELEASE_READINESS.md#automatic-network-feed-contract) requires compatible trips, dates and stops. The [Calcutta Transport timetable](https://github.com/arkodeepg/calcutta-transport) remains the built-in routing dataset.

## Optional international view

**International** is a separate directory. No foreign provider receives an Indian search. Featured data comes from [Metro Transit](https://svc.metrotransit.org/index.html), [KTMB](https://developer.data.gov.my/realtime-api/gtfs-realtime), [Carris Metropolitana](https://github.com/carrismetropolitana/api), [MassDOT / MBTA](https://github.com/mbta/gtfs-documentation/blob/master/reference/gtfs-realtime.md) and [Translink Queensland](https://translink.com.au/about-translink/open-data). Data provided by MassDOT. See the [MassDOT developer agreement](https://www.mass.gov/files/documents/2017/10/27/develop_license_agree_0.pdf). KTMB and Translink Queensland data are filtered for display with [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) attribution. Boston, South East Queensland and Cairns require the native app because of browser access restrictions.

Direct checks found fresh positions on all six featured networks at different points during testing. Boston also returned matching predictions. A Minneapolis prediction request timed out and Queensland returned no exact matches in a sample. Network checks require matching source, vehicle when supplied, trip identity and service date. [GTFS freshness](https://gtfs.org/documentation/realtime/realtime-best-practices/) and [agency time zones](https://gtfs.org/documentation/schedule/reference/) govern live and scheduled data respectively. Additional [MobilityDatabase](https://mobilitydatabase.org/feeds) listings are explicitly marked unverified. The index selects credential-free HTTPS vehicle listings with CC0 or CC BY 4.0 metadata. A listing may have gone offline, changed terms or restricted browser access.

## Refresh the directories

Review the [system list](https://api.reclaim.city/transit/v1/systems) and [MobilityData export](https://files.mobilitydatabase.org/feeds_v2.csv) before updating the checked-in metadata. Run the generators from the repository root and inspect the diff for coverage changes, licences, operator credit and hostnames.

```sh
python3 tools/build_india_transit.py systems.json
python3 tools/build_open_networks.py feeds_v2.csv
```

The optional `node tools/check_india_ui.js` check uses the built Pages app and makes real rider lookups. Run it manually during service hours. Never schedule the interactive tests to poll passenger services.
