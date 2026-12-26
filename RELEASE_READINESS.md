# Kal Route 1.2.1 release readiness

**On-demand release · 26 December 2026**

## Trip comparisons in v1.2.1

Version 1.2.1 (Android code 10201) adds **Plan → Compare trips**. The public build uses the same timetable and on-demand transit checks as v1.2.0. Automatic vehicle updates remain disabled by default.

The local Android test used a public Esplanade pin on a Xiaomi. All three individual trips and six visit orders returned results. The test opened a journey and advanced a stop manually. It did not sample a new GPS location. Mobile Chrome tests used a simulated Esplanade origin at 320 and 390 pixels wide. The local suite passed 334 tests with the Kolkata timetable ZIP.

The phone test build uses a separate debug key. The release workflow checks the public signing certificate before publishing. Only the signed [GitHub release APK](https://github.com/abhranilp1998/kal-route/releases/latest) can update earlier GitHub builds in place.

## Previous release checks for v1.2.0

For v1.2.0 the built-in planner uses the reviewed schedule. [India transit checks](research/india-live.md) use rider-initiated searches. Matching automatic updates to the full Kolkata network still requires a separate authorized feed. The final local analysis passed along with 326 Flutter tests including the timetable ZIP and 52 offline Python tests. Optimized Chrome checks exercised Delhi bus positions and the Kolkata Esplanade timetable.

The [phone walkthrough and installation report](MOBILE_READINESS.md) covers the latest local tests. On 26 December the Xiaomi passed the native walkthrough and installed the Chrome web app through Google Play from a USB-forwarded local origin. The standalone web app reopened a saved trip with the local server disconnected. We verified a single foreground location reading on the phone and simulated movement in Chrome. A physical WebAPK installation on the public origin and an actual journey in motion require separate checks. The release workflow verifies signing against the v1.1.0 certificate.

### Provider review on 25 December

[Passenger checks on Indian Railways NTES](research/kolkata/live-check-2026-12-25.md) covered 29 train numbers across all [27 scheduled rail corridors](research/kolkata/corridors.md). Nine were compared with [Train data by Loko](https://loko.devh.in) in the local web app during this round. The sources agreed on a cancellation but differed on some times and platform listings. Android tries the official NTES app first and falls back to the separate passenger site. **Direct in-app NTES access is not authorized or connected.** The [gateway client and access request](research/kolkata/ntes-access.md) have been prepared. Only synthetic tests exercised that interface.

The [late-night check](research/kolkata/android-check-2026-12-25.md#late-night-follow-up--25-december-2026) compares the same 37289 departure across two Loko views and NTES and documents the conflict warning. The [Android evening check](research/kolkata/android-check-2026-12-25.md) covers foreground GPS, four timetable journeys and interactive tests on a physical Xiaomi, plus individual Loko comparisons with NTES on the handset and emulator. This follow-up used a locked Xiaomi for the native tests and an emulator for the interactive checks. Live train access on the production browser origin remains unverified. There is no authenticated RailCore trial or automatic vehicle feed. The public timetable and place lookup work. That round involved no deployment.

See the latest [railway licensing contacts](research/kolkata/ntes-access-update.md), [New Town and WBTC requests](research/kolkata/wb-bus-access.md) and [trial costs](research/kolkata/paid-access.md). The [Kolkata provider assessment](research/kolkata/README.md) identifies a suburban rail pilot, bus access requests and the current limitations of the public URL setting. The [offline guide](research/kolkata/index.html) includes contact drafts and a request budget. Research checks cannot approve a release.

## What users can see

| Screen | Available information |
|---|---|
| [Local trains](screenshots/1.2.0-local/train-check.png) | [Search](screenshots/1.2.0-local/train-search.png) by station, code, direct destination or train number. Change boarding and exit stops. Check the origin date on NTES and use **Check train** for Loko. For a mapped run near departure, request the [Loko station listing](screenshots/1.2.0-local/train-board.png). A [conflict warning](screenshots/1.2.0-local/train-board-conflict.png) replaces disputed predictions. Both screenshots use simulated records. The same controls appear in the planner and saved trips. |
| [NTES gateway · simulation only](screenshots/1.2.0-local/ntes-simulated.png) | The optional build checks a single run. Test views show a [cancellation](screenshots/1.2.0-local/ntes-cancelled.png) and a [labelled fallback](screenshots/1.2.0-local/ntes-fallback.png) without combining predictions from different sources. |
| [Example report · simulated](screenshots/1.2.0-local/train-simulated.png) | Status, last station, delay, stop forecasts, provisional platforms, approximate map link, report and retrieval times. Live fields expire within 90 seconds. [Last known](screenshots/1.2.0-local/train-history.png) keeps only the observation time, check time, station and historical delay for up to 15 minutes after observation. Check NTES using the displayed origin date. |
| [Nearby stops · simulated location](screenshots/1.2.0-local/nearby-train.png) | Optional one-time location, map or saved pin. [Prepare nearby stops](screenshots/1.2.0-local/prefetch-home.png) adds a foreground-only, two-minute nearby summary with a scheduled departure when available. Filter within 3 km, inspect lines, open departures or save a public stop and plan from there. |
| [Trip comparison](screenshots/1.2.0-local/comparison.png) | Today or tomorrow, arrival target, up to five distinct routes, buffered departure, arrival, duration, transfers, walking, lines and known or unknown fares. The preview identifies excluded routes when matched updates rule them out. |
| [Journey detail](screenshots/1.2.0-local/all-stops.png) | Saved timetable version, device time zone, walks, waits, directions, intermediate stops, boarding and arrival times, frequency estimates and fares. Matched updates add observed time, vehicle map links, early or late times, skipped stops, cancellations and warnings about missed connections or arrival targets. |
| [Start journey](screenshots/1.2.0-local/mobile/xiaomi/active.png) | Follow stops manually or enable phone location, see the next transfer, add personal emoji markers, and try onward routes without overwriting the saved plan. Lines are approximate stop connections. The rider's location cannot establish a vehicle's location. |
| [Feed setup](screenshots/1.2.0-local/feed-settings.png) | Provider URL, test, save and reset controls. Validation shows format, freshness, matched trips, vehicles, updates, predicted trips and the count of bus runs with a position or prediction. |
| [Timetable coverage](screenshots/1.2.0-local/feed-coverage.png) | Source, service dates, version, download time, mode and route counts, trips, stops, transfers and the next Kolkata service day's coverage. |
| [Outage handling](screenshots/1.2.0-local/feed-outage.png) | Failed route refreshes keep the last saved route and show a warning. A missing or unhealthy real-time feed falls back to explicitly labelled schedule estimates. |

## Verified inputs

The [Calcutta Transport timetable](https://github.com/arkodeepg/calcutta-transport) returned version 20261006, valid 6 October 2026 through 6 October 2027. It contained 801 routes, 1,800 stops, 3,199 trip records, 48,344 stop times and 56 transfers. The calendar check found 800 routes scheduled for 26 December 2026. Counts cover the downloaded dataset and can change on refresh. They do not measure actual operations.

All 355 suburban station IDs matched the bundled code map. The 26 December timetable yielded 1,626 active numbered services, each checked for run identity and scheduled endpoints. The whole schedule contains 1,637 train records. A timetable version change requires a reviewed map update before further provider matches. See [rider checks](research/kolkata/README.md#rider-check-before-release) and the [RailCore evaluation procedure](research/kolkata/railcore.md).

| Mode | Timetable routes |
|---|---:|
| Bus | 603 |
| Auto | 156 |
| Train | 27 |
| Ferry | 8 |
| Metro | 5 |
| Tram | 2 |

The [place index](https://arkodeepg.github.io/calcutta-transport/data/places.json) contained 18,179 records when checked. Search for Park Street worked on the public index. The three sample journeys returned a Blue Line to Green Line transfer, a walk, and bus 45B. These are timetable results for test pins. Walking times, transfer feasibility, actual fares and street conditions require on-the-ground verification. See [attribution and upstream sources](https://github.com/arkodeepg/calcutta-transport/blob/main/CREDITS.md).

## Further provider and device checks

1. **Request NTES access.** Send the [prepared CRIS enquiry](research/kolkata/ntes-access.md#draft-for-cris-leadership-unsent) only with approval. Obtain written rights to display predictions and platforms, credentials for a test environment, the source schema and service terms. Implement the approved upstream connector on a server. Verify the licensed response and normalized client together before enabling any gateway. This is separate from the automatic network-wide feed below.

2. **Obtain an authorized network feed.** Confirm coverage, service hours, licensing, attribution, quotas and a stable mapping to trip IDs, stop sequences, direction and Kolkata service day. For private credentials or separate endpoints, serve an authorized combined snapshot from a backend. Keep secrets off devices and out of source control.
3. **Validate a real connection locally.** Open **Settings → Transit feeds**, test the public URL, inspect match counts and timestamps, and save it on the test device. Run the dedicated probe below. Verify representative routes in both directions during operating hours and compare observations with the provider. Check a vehicle in motion, early/late service, outages and recovery. Confirm the contract and call budget before wider polling.
4. **Run device acceptance.** Verify notification delivery, service-day rollover, the normal overnight schedule, power restrictions, network transitions, browser storage, font rendering and a signed upgrade from the prior version. Check map and feed capacity for the intended audience. Review the [OSM tile usage policy](https://operations.osmfoundation.org/policies/tiles/) and arrange a suitable tile provider if needed.
5. **Approve the selected release mode.** For on-demand checks only, leave `GTFS_RT_URL` empty and temporarily set the repository variable `KAL_ROUTE_ON_DEMAND_TAG` to the exact approved tag. Remove it after publication. For a future automatic feed, configure a reviewed public `GTFS_RT_URL` and enable `KAL_ROUTE_RELEASE_ENABLED` only for that release. Its live probe must pass. Both modes require the current timetable probe, analysis, tests, signing verification, checksums and the web build. Verify the published packages, site and rider flows.

## Automatic network feed contract

- One direct public HTTPS GET on port 443 with a DNS hostname, no credentials, query string or fragment. No redirects. Return HTTP 200 and at most 8 MiB. Allow the Pages origin `https://abhranilp1998.github.io` or `*` with CORS. The mobile and web clients consume the same binary or JSON response.
- Use [GTFS Realtime 2.0](https://gtfs.org/documentation/realtime/reference/) full snapshots in [binary Protobuf](https://gtfs.org/documentation/realtime/proto/) or [ProtoJSON](https://protobuf.dev/programming-guides/json/) with a header timestamp and distinct entity IDs. Include a timestamp on each vehicle or trip update. Acceptable age is at most 90 seconds with up to five seconds of forward clock skew. See [GTFS freshness guidance](https://gtfs.org/documentation/realtime/realtime-best-practices/). Supply the matching timetable version when available.
- Each observation needs a matching trip ID and service date. Frequency records require the first-stop start time. Non-exact frequency runs use UNSCHEDULED and absolute event timestamps. The UI separates these vehicles from an estimated trip. It never assigns a vehicle to a calculated headway departure solely because the route names agree.
- For scheduled services, board and exit predictions are checked against walking time, transfers and the arrival target. Expired observations, wrong versions, unrelated trips, incomplete entities and ambiguous runs cannot drive those decisions. Cancellations and skipped stops can affect a journey but cannot alone validate a vehicle or prediction feed. General service alerts and differential updates are outside the current adapter.
- Visible transit journeys poll every 30 seconds. Observations live in memory and expire independently of saved itineraries. Requests share a client cache. Only a verified URL is stored in device settings. The release default is independent of those device preferences.

Run in `app/` with the approved public endpoint in the environment.

```bash
flutter test tool/check_realtime.dart --dart-define=GTFS_RT_URL="$GTFS_RT_URL" --reporter expanded
```

The probe requires fresh, matching positions or predictions and checks that both the feed timestamp and the newest matched observation advance on a subsequent sample. It checks up to three times at 30-second intervals after the first sample. Run while services are active. This checks data movement and format. A human review is still needed to establish source authorization and practical coverage.

## Local verification on 25 December

| Check | Result |
|---|---|
| Database, analysis and whitespace | Drift schema 2 adds the optional intermediate stop and minimum stay. Migration tests preserve version 1 records. Flutter analysis and whitespace checks passed. |
| Flutter suite with coverage | 305 passed with the reviewed ZIP. Includes exact codes, train numbers and directions, destination filters, clipped runs, gateway priority and outage handling. Also covers overnight travel, 5–120 minute breaks, tight changes, stale stop edits, invalid routes, location expiry, foreground permissions, provider timestamps, identity, cancellation conflicts, history isolation and notification failures. |
| Offline provider and catalogue checks | 52 Python tests passed. Verified 53 scheduled runs across 27 corridors offline. RailCore Free evaluated against published limits, local passenger boards and synthetic responses. No authenticated request made. |
| Public network probe | Passed for all three timetable routes and place lookup. |
| Chrome integration | Passed at 320×640 and 390×844. The optimized build at the Pages base path also passed clean start, simulated GPS, selection, stop list, reload, HTTP 503, retry and coverage checks. |
| Real-time simulation | Intercepted all rail-provider calls in browser tests for 34164. Covered copying, blocked clipboard, origin date, NTES client, provider outage, fallback, recovery, expiry, mismatch, service cancellation and day switching. Tested a separate loopback RailCore pilot with synthetic data. An intercepted Blue Line update exercised setup, saving, restart and travel-day vehicle context. These checks cannot approve publication. |
| Android emulator | Passed app flow and simulated Sealdah foreground location. The initial location request timed out with Play Services. Using Android’s system location manager passed with injected test fixes. The test verified the shared stop result, opt-out and no saved place. The earlier shortened native WorkManager run opened SQLite, refreshed a trip, posted the system notification and scheduled the next run. |
| Android handset | Xiaomi on Android 13 installed the local APK. The isolated network and SQLite test planned and reloaded four journeys. Both UI journeys passed. Verified one-time foreground location, clearing nearby results on hide, bus and train filters, station departures, three manual Loko checks, stale report handling and in-place test updates. |
| Build artifacts | Optimized web, APK and AAB built locally. APK version 1.2.0, code 10200. The APK uses the Android debug certificate and the bundle verified locally. Both are for testing only. |
| Publication hold | Workflow YAML parsed, all four approval/URL-presence combinations behaved as intended, and the real-time probe failed as expected without a URL. The positive production probe and GitHub Actions release have not run. |

The test system reported a missing-glyph warning in web integration and Android build warnings about the WorkManager Kotlin plugin and Cupertino font discovery. They did not fail the builds. Normal overnight notification delivery on the handset, production signing and network-wide accuracy remain open. See [test commands](app/README.md).
