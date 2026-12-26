# Kal Route Flutter app

Read the [project guide](../README.md) and [release checklist](../RELEASE_READINESS.md) first. Run the following commands from this directory. A normal build needs no API key and starts with an empty database.

## Checks

```bash
flutter pub get --enforce-lockfile
dart run build_runner build
flutter analyze
flutter test --coverage
flutter test tool/check_feed.dart --reporter expanded
```

The final command needs the public timetable and place index. It checks three journeys, station mapping coverage and scheduled train identities for the next service day. It never contacts a running-status provider.

## Web integration

Install the browser runner with `npm ci --prefix ../tools`. Set `CHROME_PATH` to the Chrome executable when needed. Build and serve the integration target in a terminal.

```bash
flutter build web -t integration_test/app_flow_test.dart --profile -o build/itweb
python3 -m http.server 8111 --bind 127.0.0.1 --directory build/itweb
```

Run these in a second terminal.

```bash
IT_VIEWPORT=320x640 node ../tools/run_it_web.js 8111 600
IT_VIEWPORT=390x844 node ../tools/run_it_web.js 8111 600
```

To exercise the optimized build as it would be served on Pages, use a separate loopback server.

```bash
flutter build web --release --base-href /kal-route/ -o build/pages/kal-route
python3 -m http.server 8137 --bind 127.0.0.1 --directory build/pages
```

From the second terminal, run the following.

```bash
IT_SCREENSHOT_DIR=build/mobile node ../tools/check_mobile_install.js
IT_SCREENSHOT_DIR=build/smoke IT_JOURNEY=1 IT_SIMULATE_UPDATES=1 node ../tools/check_release.js
IT_SCREENSHOT_DIR=build/smoke node ../tools/check_train_ui.js
IT_SCREENSHOT_DIR=build/smoke node ../tools/check_prefetch_ui.js /path/to/20261006-gtfs.zip
```

For a one-off [India lookup](../research/india-live.md) during service hours run `node ../tools/check_india_ui.js` against this server. It checks a real Delhi bus and a timetable-only Kolkata stop. Pass the public base URL as an argument to exercise a deployment.

The mobile check uses clean Chrome profiles and real manifest checks. It simulates browser prompts and standalone display mode, exercises the guide with both routes, reopens offline and retries with site storage blocked then restored. A [separate Android check](../MOBILE_READINESS.md) is needed to confirm the OS installed a WebAPK.

The release check supplies test GPS coordinates, requests the real schedule, chooses a route, reopens it offline, tests a simulated outage and reads feed coverage. `IT_JOURNEY` adds foreground movement, low accuracy, repeated deviation, recovery, pause, arrival and denied permission in a disposable browser. `IT_SIMULATE_UPDATES` adds a browser-intercepted metro vehicle update and advances the browser clock to the travel day. This fixture depends on the current Calcutta Transport trip IDs. It never runs in the publication probe.

The train check searches for 34164 in the real timetable and intercepts all Loko traffic before it leaves the browser. It verifies the request, forecasts, platforms, reported position, credit, repeat tap, NTES action and removal of expired forecasts. The prefetch check uses a local copy of the reviewed GTFS ZIP and simulates GPS at Sealdah. It checks permission loss, opt-out, reload, one shared reading and zero outgoing location or train requests. Do not automate calls to the real keyless API. For a personal evaluation see [the pilot notes](../research/kolkata/README.md#integration-status).

### NTES client validation

The default build opens the NTES app on Android when installed, otherwise the passenger page. Train status and the Loko station listing are separate rider actions. A station lookup sends only the boarding station code and a three-hour window. An approved backend would enable an NTES-first lookup on a rider tap. The [access notes and client contract](../research/kolkata/ntes-access.md) explain the missing upstream authorization. The HTTPS value below is a reserved test address. Use the intercepted browser test only.

Run the following commands from this directory, supplying the reviewed local timetable ZIP.

```bash
flutter test --dart-define=RAIL_TEST_FEED=/path/to/20261006-gtfs.zip --coverage
python3 -B ../tools/check_local_corridors.py --gtfs /path/to/20261006-gtfs.zip --at 2026-12-25T16:12
flutter build web --release --base-href /kal-route/ --dart-define=NTES_GATEWAY=https://example.invalid/ntes -o build/ntes-test/kal-route
python3 -m http.server 8138 --bind 127.0.0.1 --directory build/ntes-test
```

In another terminal from this directory, run the following.

```bash
IT_NTES_GATEWAY=1 IT_SCREENSHOT_DIR=build/smoke node ../tools/check_train_ui.js /path/to/20261006-gtfs.zip
```

Both build tests intercept the passenger page, clipboard and provider requests. The gateway test uses synthetic stop reports, failure and recovery, stale observations, run mismatch, cancellation and day switching. The real NTES and Loko comparisons were individual passenger enquiries. The [field notes](../research/kolkata/live-check-2026-12-25.md) document their limitations.

## Android integration

For a physical device, use an isolated debug package on an unlocked phone. This runs the map, public timetable, train search, trip, journey progress, planned break and manual refresh flows with test-only databases and preferences. The `.devicetest` suffix keeps the rider package separate. These tests skip real GPS and on-demand train reports.

For smaller local previews run `KAL_ROUTE_DEVICE_TEST=1 flutter build apk --release --split-per-abi`. Each APK uses the debug certificate and the separate test ID. Use the APK for the phone's processor. Save copies before building the normal release. Do not use the test package for rider upgrades or publishing.

With explicit consent for a single foreground reading, use the separate command below. Choose **Only this time**. It takes the first fresh fix, clears it after matching and never displays or prints coordinates. It does not simulate movement or open map tiles.

```bash
KAL_ROUTE_DEVICE_TEST=1 flutter test --dart-define=JOURNEY_ONE_FIX=true integration_test/foreground_journey_test.dart -d "$ANDROID_DEVICE_ID"
```

Run the standard checks separately.

```bash
KAL_ROUTE_DEVICE_TEST=1 flutter test integration_test/first_run_test.dart -d "$ANDROID_DEVICE_ID" --reporter expanded
KAL_ROUTE_DEVICE_TEST=1 flutter test integration_test/itinerary_device_test.dart -d "$ANDROID_DEVICE_ID" --reporter expanded
KAL_ROUTE_DEVICE_TEST=1 flutter test integration_test/app_flow_test.dart -d "$ANDROID_DEVICE_ID" --reporter expanded
```

The first test skips and replays the walkthrough, compares both trains and opens the real place editor with an empty database. The second uses the public timetable and four pairs of stops to check the phone’s network, rail identities, routing and native database. It also uses synthetic Howrah station records and binary bus 230 positions to check conflicts, overnight service dates, stale data and route variants on the device. The third interacts with app widgets. Keep the display unlocked. See the [Android journey checks](../research/kolkata/android-check-2026-12-25.md).

Check the packaged manifest including the permissions added by Android libraries. Use the SDK command-line tools and JDK 21.

```bash
flutter build apk --release
apkanalyzer manifest print build/app/outputs/flutter-apk/app-release.apk | python3 ../tools/check_android_manifest.py
```

Use an isolated emulator with an empty application database. The app flow uses its own test database. The separate worker test exercises the normal Android database and WorkManager queue, requires notification permission and refuses to run without the disposable-emulator flag.

```bash
flutter test integration_test/app_flow_test.dart -d "$EMULATOR_ID" --reporter expanded
adb -s "$EMULATOR_ID" install -r build/app/outputs/flutter-apk/app-debug.apk
adb -s "$EMULATOR_ID" shell pm grant com.abhranil.commute_planner android.permission.POST_NOTIFICATIONS
flutter test --dart-define=DISPOSABLE_EMULATOR=true integration_test/nightly_worker_test.dart -d "$EMULATOR_ID" --reporter expanded
```

For the separate nearby test, run the following on a disposable emulator that supplies test locations. After the test prints **Ready for simulated foreground location**, allow foreground location for the test APK. Flutter may reinstall it and clear a previous grant. Supply a fresh Sealdah test fix at 22.567965, 88.371104 with 10 m accuracy. The local test used Android's GPS and fused test providers. The test uses a separate database and mock preferences, exercises the real location plugin and timetable, and never checks a train provider.

```bash
flutter test --dart-define=DISPOSABLE_EMULATOR=true integration_test/nearby_emulator_test.dart -d "$EMULATOR_ID" --reporter expanded
```

## Configuration

| Setting | Use |
|---|---|
| `GTFS_URL` | Optional HTTPS timetable ZIP for a compatible Kolkata network. |
| `GTFS_RT_URL` | Public full GTFS Realtime 2.0 snapshot in binary Protobuf or JSON. A provider saved in Settings overrides this value on the device. |
| `NTES_GATEWAY` | Optional authorized NTES backend for on-demand checks. Leave unset in standard builds. Never supply a passenger page, provider secret or unapproved endpoint. |
| `RAILCORE_PILOT` | Opt in to the [separate local web pilot](../research/kolkata/railcore.md). Only the Python process reads the credential. |
| `NOMINATIM_URL` | Optional dedicated lookup service. Search text and reverse lookup coordinates go to that server. |
| `MAPS_KEY` | Legacy native debug-only route provider. Web and release builds ignore it. |

The Android nightly worker loads the same device preferences as the UI. Test-only example data is opt-in through `bootstrap(seed: true)`. No observations, coordinates or credentials belong in build flags for the real-time feed.
