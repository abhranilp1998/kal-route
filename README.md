# Kal Route

[![CI](https://github.com/abhranilp1998/kal-route/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/abhranilp1998/kal-route/actions/workflows/ci.yml)
[![Release](https://github.com/abhranilp1998/kal-route/actions/workflows/release.yml/badge.svg)](https://github.com/abhranilp1998/kal-route/actions/workflows/release.yml)
[![Latest release](https://img.shields.io/github/v/release/abhranilp1998/kal-route)](https://github.com/abhranilp1998/kal-route/releases/latest)
[![Web demo](https://img.shields.io/badge/web-GitHub%20Pages-blue)](https://abhranilp1998.github.io/kal-route/)

Kal Route plans Kolkata journeys for today and tomorrow on Android and the web. Version 1.2.1 adds trip comparisons alongside India-wide transit lookups, foreground journey guidance, suburban train checks and personal map markers. See [release checks and provider setup](RELEASE_READINESS.md).

## Compare trips

1. Open **Plan → Compare trips**. Choose **Place or pin** or tap **Use my location** for a single reading. Add up to three destinations, or select **Use Kolkata outing** for South City Mall, Gariahat Market and Park Street Metro.
2. Choose **Separate trips** to see routes to each destination from the same start. Choose **All orders** for one outing. Set the time to spend at each place and when you want to reach the last stop. Three destinations give six possible orders.
3. Set your priority and adjust **Walking, delays & transfers**. Select **Compare routes** or **Compare 6 orders**. Open a route or leg to see its stops and start a journey. Return to the comparison for the next leg.

Times come from the timetable. The outing total includes the last visit and excludes a return trip. Walking speed and road delays are planning estimates. The comparison leaves saved places and trips unchanged.

## Check a bus in India

Open **Plan → Live transit** and choose a city or operator. Kolkata is selected first. Search by local name, such as কলকাতা, दिल्ली or ಬೆಂಗಳೂರು. Try **Delhi → Route → ५३४ → Find buses**, then tap a bus and choose **Update position**. You can also search a bus ID or a stop where supported. Times use IST.

The [India data guide](research/india-live.md) covers 72 networks. The provider lists 16 with vehicle positions and 12 with arrival predictions. Coverage and freshness vary. **Kolkata and WBTC have timetable searches only** through this source. Look for **Check stop** during a bus journey. The optional **International** directory opens independent vehicle lookups. Selecting a network leaves the planner's timetable and saved trips unchanged.

## Start on a phone

On your first web visit, [choose how to open Kal Route](screenshots/1.2.0-local/mobile/web-options.png) before the planner downloads. **Use in browser** suits a phone with limited space. **Install web app** asks Chrome for an app that opens in its own window. Confirm **Install** and check Android Settings → Apps for Kal Route. If Chrome offers only a shortcut, cancel and continue in the browser. **Get the Android app** opens the latest published release. Only the native Android app has nightly notifications.

On the [Plan tab](screenshots/1.2.0-local/mobile/web-start.png), choose **Try a sample trip** to compare two Howrah to Bandel trains, or go straight to **Add place**. The example needs no GPS, account or timetable download. Skip at any time. **Settings → Replay walkthrough** opens it again. **Settings → Installation options** explains each choice.

Use **Check installation** if Chrome has accepted the request and you are still waiting. The chooser checks for this web app and hides the duplicate install button when it finds it. If installation stays unconfirmed, check Android Settings → Apps and Google Play. The browser and installed web app use site storage. The native app keeps its own data. There is no sync between them. Reopening a saved journey offline on the web depends on the app files and local data still being available. Clearing site data can remove saved trips. See the [phone test report](MOBILE_READINESS.md) for installation status and limitations.

## Find a train or stop

- **Local trains** finds a service by number, boarding station or code. Try **SDAH**, tap **Add destination** and enter **BP** for direct departures to Barrackpore. Search **31922** for a specific train, including an earlier departure. You can use Bengali, Devanagari or Western digits. Select a train to change the boarding or exit stop. Times are in IST. Station searches use the day you board, including after midnight.
- **Copy number & open NTES** opens [Indian Railways](https://enquiry.indianrail.gov.in/mntes/) from train details, route previews and saved trips. Paste the five digits into **Spot Your Train**. Verify the date it left its original station, especially for overnight journeys and partial timetables. NTES can initially select an earlier day.
- **Check train** requests an in-app fallback using the train number and start date. [Train data by Loko](https://loko.devh.in). The card distinguishes the latest reported delay from boarding and arrival estimates. Current results expire within 90 seconds. An older station observation can remain under **Last known** for up to 15 minutes. [Checks across 27 rail corridors](research/kolkata/live-check-2026-12-25.md) found conflicting times and platforms. Confirm at the station. See [a simulated report](screenshots/1.2.0-local/train-simulated.png).
- **Check departures with Loko** sends a station code when you tap. Look for it within three hours of a mapped train’s boarding time. It checks the [station listing](https://loko.devh.in/docs/live-station) for that run. A disagreement with the train report prompts a station check. The listing never changes your itinerary.
- **Nearby stops** searches within 3 km of a saved place, map pin or one-time location. Distance is straight-line. Select a mode, save a public stop, choose **Plan from here** with a second pin or use **Departures** for a station. Enable **Prepare nearby stops** here or in Settings to see the closest stop and, when available, a scheduled train in the next hour at the nearest rail station. GPS stays off by default. The app keeps these results in memory for at most two minutes and clears them on hide or opt-out. It never tracks in the background or sends your position to train services.
- **Check with operators** opens relevant passenger services. These include NTES, RailRadar, Metro Railway notices and line timetables, Yatri Sathi, BusBusGo, ferry information and tram contacts. These links open outside Kal Route and may have their own permissions and coverage limits.

The [NTES access plan](research/kolkata/ntes-access.md) covers the opt-in client and required railway authorization. On Android, NTES and Yatri Sathi open directly when installed. Otherwise you get the NTES website or the Yatri Sathi store listing. Live in-app NTES access and physical platform accuracy remain unverified. The [RailCore pilot](research/kolkata/railcore.md) runs separately on loopback with a server-side key.

## Kolkata live data research

See the [rail access contacts](research/kolkata/ntes-access-update.md), [bus pilots](research/kolkata/wb-bus-access.md) and [commercial comparison](research/kolkata/paid-access.md). The [provider guide](research/kolkata/index.html) works offline. Open it in a browser to filter sources, draft access requests, estimate call volume and look up rail station codes. The [access and integration plan](research/kolkata/README.md) includes public catalogue results, provider conditions and sample checks. [Download the comparison as CSV](research/kolkata/providers.csv).

## Plan a trip

1. On **Plan**, tap **Add place** and **Search or pick on map**. Search an area or landmark, tap the map or use the current location. Check the pin and its name. Repeat for the destination.
2. Select **Add trip**. Choose the start, destination, travel day and arrival time in the [trip planner](screenshots/1.2.0-local/mobile/preview.png). Tomorrow is the default. Today suggests an arrival 90 minutes ahead, capped at 23:59. Times are in the device time zone.
3. For a planned break, save a third pin and choose **Add a stop**. Choose one intermediate place and a minimum stay of 5–120 minutes in five-minute steps. The planner works back from your arrival deadline. It shows any spare time at the stop separately from the wait to board. If the two sections don’t fit, change the time, shorten the break or remove the stop.
4. Compare up to five distinct routes. Each shows the buffered leave time, arrival, duration, transit lines, transfers, walking and available fare. Pick a route and expand **All stops and times** for intermediate stops, directions and waits. Short connections flag less than five scheduled minutes to board a train after the minimum break and any walk.
5. **Plan it** saves the selected timetable locally. The leave time and duration include the configured buffer once. Refresh favours a chosen route if the same transit legs still meet the constraints. Only a direct trip can be saved without a route.
6. Open a trip from **Today** or the tomorrow list to check service updates. Use refresh to fetch a new timetable and replan. If the fetch fails, the saved itinerary stays visible with a warning. Check the reported station and time when comparing sources. Platform listings are provisional.
7. On Android, choose **Settings → Enable nightly notifications** to request a nightly card. You can refresh and read the summary in the app without notification permission.

In **Settings → Transit feeds**, view the timetable source, version, validity dates, download time, service counts, modes and next-day coverage. An optional provider can supply matched predictions or positions. The screen tests a public URL before allowing it to be saved on that device. **Automatic GTFS Realtime updates are off by default.** Never enter a key or a train lookup endpoint here. The app never treats an absent observation as evidence that a vehicle is on time.

## Follow a journey

1. Open a saved timetable and tap [Start journey](screenshots/1.2.0-local/mobile/xiaomi/new-detail.png). The map shows stops, changes and walking connections. **Choose stop** lets you join [partway through a trip](screenshots/1.2.0-local/mobile/xiaomi/midway.png) or correct progress. **Next stop** works without GPS. **Finish break** resumes after a planned stay.
2. Tap **Use live location** to follow your phone in the foreground. Blue shows your position. Green appears only for a fresh vehicle report matched to the run. Timetable lines join stops directly and can diverge from streets or tracks. Check your stop if you see a deviation warning. **Walk in Google Maps** sends the next walking destination to Maps.
3. Tap [Routes from here](screenshots/1.2.0-local/mobile/xiaomi/reroute.png) to plan from a recent accurate fix or a pin. Compare options, allow 30 minutes more if necessary, and select **Follow this route**. Upcoming breaks carry over. The alternative lasts for this session. **End** returns to the saved plan.
4. Tap **+** and touch the map to save a named marker. On the place picker, use **+** at the selected pin. In the emoji choices, tap [the second +](screenshots/1.2.0-local/mobile/xiaomi/emojiopen.png) to choose another symbol or enter an emoji from the keyboard. Tap a saved marker to edit or remove it. Markers stay on the device and leave your itinerary unchanged.

GPS stops when you pause it, hide the app, leave the journey or reach the destination. It does not save a trail. The map loads tiles for the area on screen. If GPS is too approximate or unavailable, you can keep using the stop list. Older saved trips may require the original timetable or a refresh to show stop locations.

## Data and limitations

- The [Calcutta Transport GTFS archive](https://github.com/arkodeepg/calcutta-transport) supplies scheduled times and frequency estimates. Bus and auto services can be approximate. The client downloads one timetable for all journeys, plans locally, and reuses the validated archive in memory for up to an hour. A network connection is needed to load or refresh it. Saved routes remain readable offline.
- The router checks Kolkata service days, calendar exceptions, overnight service and directed transfers. It searches backwards from the arrival deadline with up to three vehicles, a five-hour search window and up to one hour between connections. It reserves a full headway for frequency estimates or two minutes for scheduled boarding. Results are a bounded selection. Walking uses distance estimates, with water-crossing checks, up to 1.2 km at either end and up to 900 m for walk-only options. Verify the street route and accessibility before setting off.
- The [place index](https://arkodeepg.github.io/calcutta-transport/data/places.json) is searched locally after download. Neither the timetable nor the index request includes saved coordinates or the address query. Nearby landmarks can be approximate. The map requests [OpenStreetMap](https://www.openstreetmap.org/copyright) tiles for the visible area. Opening Google Maps shares the journey endpoints with Google. Vehicle links open their coordinates in OpenStreetMap.
- Calcutta Transport and © OpenStreetMap contributors, ODbL 1.0. See the [source credits](https://github.com/arkodeepg/calcutta-transport/blob/main/CREDITS.md), including place data credits. The derived water geometry is included in [kolkata_water.json](app/assets/kolkata_water.json). [extract_water.py](tools/extract_water.py) rebuilds it from the public network file.
- Nightly refresh covers tomorrow's active trips. Android WorkManager requires connectivity and can be delayed by system power policies. Notifications depend on user permission and the channel. Web users can run the refresh in Settings. An unavailable route is counted separately and its old leave time is excluded from the new summary.

## Development

Use Flutter 3.50.x, Dart 3.14 and JDK 21 for Android. The Flutter package is in [app](app). CI pins its SDK in [ci.yml](.github/workflows/ci.yml).

```bash
cd app
flutter pub get --enforce-lockfile
dart run build_runner build
flutter analyze
flutter test --coverage
flutter test tool/check_feed.dart --reporter expanded
flutter run -d chrome
```

The deterministic tests use fixtures. The separate feed check exercises public timetable and place downloads. For browser and emulator instructions see [app/README.md](app/README.md). [DRY_RUN.md](DRY_RUN.md) and the original screenshots are historical.

## Storage and upgrades

Drift stores places, trips and the timetable snapshot for each saved route in SQLite. The web build uses WebAssembly and browser storage. The Android worker opens the same database in its own engine. The UI refreshes queries on resume. A changed pin invalidates affected plans. Refreshes check the previous trip data before writing to avoid overwriting concurrent edits.

Schema version 2 adds an optional intermediate place and minimum break. The migration preserves version 1 trips as journeys with no requested stop. Existing route JSON can lack service identifiers. Those routes require a refresh for live matching. Legacy example routes keep their source label. New installations start empty. The original preferences import remains transactional. For future schema changes, update the migration strategy, run `dart run drift_dev make-migrations`, and verify the checked-in schema and migration tests.

## Release process

[release.yml](.github/workflows/release.yml) checks approval, the public timetable, analysis and tests before building. A release with automatic tracking also requires the real-time feed probe. On-demand releases require separate approval for the exact tag and leave the default automatic feed empty. Tag versions map to `major * 10000 + minor * 100 + patch`. The workflow verifies the signed APK and bundle, creates checksums, attaches the Android assets to a GitHub Release and deploys the web build under `/kal-route/`. The approval and verification steps are described in [RELEASE_READINESS.md](RELEASE_READINESS.md).

Repository secrets used by the release workflow:

| Secret | Purpose |
|---|---|
| `KAL_UPLOAD_KEYSTORE_BASE64` | base64 of the upload keystore (`.jks`, PKCS12) |
| `KAL_UPLOAD_STORE_PASSWORD` | keystore password |
| `KAL_UPLOAD_KEY_ALIAS` | key alias |
| `KAL_UPLOAD_KEY_PASSWORD` | key password |

**Signing locally.** `android/app/build.gradle.kts` reads signing values from the environment
(`KAL_ROUTE_KEYSTORE_PATH`, `KAL_ROUTE_KEYSTORE_PASSWORD`, `KAL_ROUTE_KEY_ALIAS`, `KAL_ROUTE_KEY_PASSWORD`)
or from a git-ignored `app/android/key.properties`:

```properties
storeFile=/absolute/path/to/kal-route-upload.jks
storePassword=...
keyAlias=upload
keyPassword=...
```

With neither present, release builds are signed with the debug key so `flutter run --release` still
works. Gradle must run on JDK 21 (AGP 9 lint needs it); the app bytecode still targets Java 17.
