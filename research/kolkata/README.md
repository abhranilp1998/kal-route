# Kolkata real-time transit data

**25 December 2026 · Release on hold**

[Open the local access guide](index.html) · [Provider comparison CSV](providers.csv) · [Public catalogue evidence](catalog-check.json) · [Station codes](rail-stations.json)

The guide contains **40 research entries** covering individual providers, grouped operators, official systems, catalogues and exclusions. These are leads of different quality. [Passenger checks](live-check-2026-12-25.md) covered 29 numbers across [27 timetable corridors](corridors.md), including nine follow-up comparisons in the local web app. Reporting gaps and platform disagreements limit the conclusions. No application was submitted, account created, fee paid or production configuration changed.

## Latest access checks

- [Direct NTES and UMANG](ntes-access-update.md) lists the licensing decision maker and the CRIS Kolkata and NTES contacts.
- [New Town and WBTC](wb-bus-access.md) identifies the display operator, the limits of the public catalogue and the requirements for a two-stop trial.
- [Paid options](paid-access.md) compares a 100-request RailCore trial and three-bus tracking options.

## Decision

Run a **rail delay pilot** and **bus access requests** in parallel. Rail is the quickest way to test exact matching. The current timetable has 1,637 numbered suburban services with scheduled calls. The other 1,562 trip records use non-exact intervals. A bus arriving around 09:07 cannot be assigned to a particular vehicle from a matching route label alone.

Request [NTES access from CRIS](ntes-access.md) first. Use Loko as fallback only when a rider requests a train check. For ongoing service, ask RailCore for local train samples and RailRadar for an Enterprise trial. Approach WBTC and the New Town authority together for the bus network. Pursue a separate Metro agreement. Do not purchase any service on a generic India coverage claim.

### Who to approach

| Order | Data and access | Specific enquiry |
|---|---|---|
| 1 | [CRIS NTES](https://cris.org.in/loadpage?page=proNTES) via contactus@cris.org.in, Kolkata office 033-22425909 | Request a formal route to the NTES team and Eastern and South Eastern Railway. Ask for local train running information, exceptions, station codes and usage rights. Railway display interfaces have their own [access conditions](https://rb.indianrailways.gov.in/uploads/directorate/tele_comm/ImpLetters/API_based_NTES-IPIS_Integration.pdf#page=44). The reviewed [IRCTC TIES scope](https://contents.irctc.co.in/en/TIES_Policy.pdf#page=2) did not establish running-status access. |
| 2 | [RailCore](https://railcore.tech/contact) · [Station board API](https://railcore.tech/docs/api/live-station-board) · [Train API](https://railcore.tech/docs/api/live-train) | Ask for a live sample for Sealdah and Howrah, rights to derived in-app information and notifications, and evidence that suburban trains receive real reports. The [Sealdah](https://railcore.tech/tools/live-station/sdah) and [Howrah](https://railcore.tech/tools/live-station/hwh) pages establish local product coverage. They do not confirm data quality or entitlement for Kal Route. |
| 3 | [WBTC operating and traffic teams](https://www.calcuttatramways.com/wp-content/uploads/2026/10/rti_disclosure_detailed_report_final_new.pdf#page=6) via mdwbtc2020@gmail.com and [Yatri Sathi](https://www.yatrisathi.in/Terms%20Of%20Use%20-%20YatriSathi.pdf) via yatrisathi.support@wb.gov.in | Request an approved passenger subset of vehicle positions or predicted stop arrivals. Ask for VS-1, VS-2 and AC-39 in both directions. Ask separately whether any private operator supplies 45B. The [launch announcement](https://www.linkedin.com/posts/nammayatri_yatrisathi-whereismybus-govtofwestbengal-activity-7327281462121062400-4gxU) described a 60-bus, 16-route pilot. Current coverage needs confirmation. |
| 4 | [New Town Kolkata Development Authority](https://www.nkdamar.org/contact-us) via helpdesk@nkda.in | Ask for the RPIDS source, a two-stop demonstration and a mapping between display, stop and route IDs. [NKDA](https://www.nkdamar.org/iccc) describes 600 buses and 29 stops. An [earlier case study](https://niua.in/intranet/sites/default/files/2805.pdf#page=110) used a different fleet count. Treat both as project descriptions. |
| 5 | [RailRadar](https://railradar.in/contact) via contact@railradar.in | Request Enterprise access to local trains, sample timing provenance and clear use terms. The [Kolkata directory](https://railradar.in/docs/suburban-local-trains) returns numbers and names. The [live endpoint](https://railradar.in/docs/live-train-status) is separate. Ask for the distinction between measured GPS and extrapolated positions. |
| 6 | [Loko](https://devh.in/contact/) via satya@devh.in | Confirm the meaning of the last update time and specific local-train coverage. Ask about separate access for server use if necessary. The [public client rules](https://loko.devh.in/docs) do not allow unattended scraping or server polling without an arrangement. |
| 7 | [Metro Railway Kolkata Traffic Department](https://mtp.indianrailways.gov.in/connect/directory/preview/160) via PCOM 033-22264227 | Ask for the passenger display data at Esplanade, Blue and Green line directions, terminal changes and disruption notices. [Published schedules](https://mtp.indianrailways.gov.in/offerings/schemes-and-services/preview/128) remain useful as a baseline. |
| 8 | [West Bengal Inland Water Transport](https://transport.wb.gov.in/about-us/department-at-a-glance/directorate/directorate-iwt/) | Validate [ASPL’s AIS deployment report](https://www.asplindia.in/blog/ais-tracking-hooghly-river-ferries-2025). Ask for authorized vessel-to-sailing assignments on Howrah–Fairlie and Howrah–Millennium Park before commissioning [VesselFinder](https://www.vesselfinder.com/fleet-positions-api) or [Kpler](https://developers.kpler.com/spec/ais) coverage tests. |

Each pilot entry in the [guide](index.html) has an editable request. Use the documented institutional contacts for introductions only. No messages are sent by the guide. Ask for read-only trial access, operation hours, static companion data, measured versus predicted fields, dates and time zones, caching, retention, attribution, allowed screenshots, route planning, alerts, paid limits, upstream rights and revocation terms. Keep credentials out of correspondence and client builds.

## Why the open data search did not clear the hold

The [saved audit](catalog-check.json) was produced by [check_kolkata_catalogs.py](../../tools/check_kolkata_catalogs.py) on 25 December at 23:32 IST. It fetched public directory metadata, not restricted records.

| Source | Evidence and limits |
|---|---|
| [Reclaim systems](https://api.reclaim.city/transit/v1/systems) and [India GTFS](https://github.com/reclaimchennai/India_GTFS/tree/main/west-bengal) | 73 systems. Both Kolkata and WBTC reported false for live buses, arrivals and alerts. Other networks have real-time capabilities. |
| [Mobility Database](https://github.com/MobilityData/mobility-database-catalogs) | 8,206 records, including 2,123 GTFS Realtime entries worldwide. Of 28 India-tagged records, the only real-time record was Delhi Buses. The geographic screen surfaced a national rail schedule. Missing and exceptionally broad bounding boxes limit certainty. |
| [Transitland Atlas](https://github.com/transitland/transitland-atlas) | 800 feed files and 6,262 entries, including 939 real-time entries. No regional text match. A nationwide service might omit city names. [Transitous](https://github.com/public-transport/transitous/blob/main/feeds/in.json) references FlixBus real-time data, with no local mapping established. |
| [IUDX catalogue](https://cos.iudx.org.in/iudx/cat/v1/search?q=%22Kolkata%22&limit=100) | 11 Kolkata metadata records and zero WBTC matches. The [secure PIS entry](https://cos.iudx.org.in/iudx/cat/v1/item?id=21e1ef27-3af8-4303-9a00-e9236aa63909) describes physical display locations. The arrival stream would require separate access. |
| [State tracking policy](https://transport.wb.gov.in/wp-content/uploads/2023/02/VLTD-2-1.pdf#page=11), [Yatri Sathi terms](https://www.yatrisathi.in/Terms%20Of%20Use%20-%20YatriSathi.pdf), [Google’s local-train announcement](https://blog.google/intl/en-in/products/explore-communicate/ai-continues-to-supercharge-google-maps-for-india/) | A safety-monitoring system, an app for passengers and a map announcement are evidence of capability. None gives this project a reusable fleet feed. No passenger app was reverse engineered or polled. |

Searches included English and Bengali terms, government publications, operator sites, public code and data catalogues, product listings, API schemas, pricing and terms. The guide includes additional options such as Cityflo, ShuttleSpeed, BusBusGo, BusBondhu, Qrail, PNRNow, RailKit, HERE, Moovit, Mappls, transit marketplaces and ferry tracking. No authenticated APIs were called. This is a dated public search, with gaps for private contracts and unindexed services.

## Integration status

The [train panel](../../app/lib/features/route/ui/train_status.dart) is shared by **Local trains**, route preview and saved trips. These checks never run on a schedule. Publication remains on hold.

- **[Indian Railways NTES](https://enquiry.indianrail.gov.in/mntes/)** opens in a separate tab on request. An optional [gateway client](ntes-access.md) is ready for an authorized backend. When configured, the app tries NTES first. One explicit check can fall back to Loko on unavailable, expired or denied service. It rejects mismatched or inconsistent runs and never fills gaps in an official report from another provider. Only synthetic tests have exercised that contract.

- **[Train data by Loko](https://loko.devh.in)** is available on request in the standard build. The [direct client](../../app/lib/core/api/loko_client.dart) sends the number and date for a train check. The separate [station check](https://loko.devh.in/docs/live-station) sends the boarding station code and a three-hour window. Both requests identify the app and omit rider coordinates. [Loko’s terms](https://loko.devh.in/terms) reserve keyless use for rider actions. The origin can appear on Loko’s public metrics page. Automated tests substitute a local response. The [passenger checks](live-check-2026-12-25.md) include a confirmed cancellation and two trains that continue beyond the mapped stops. The [Android train checks](android-check-2026-12-25.md) include individual rider lookups. A check from the intended production browser origin remains outstanding.
- **[RailCore Free](railcore.md)** is a separate evaluation build. Its loopback server accepts only the reviewed schedule and verifies complete calls before showing derived information. The standard app also links to the public boarding station board. No key was available for an authenticated test.
- **Other travel options** open [passenger resources](../../app/lib/features/route/ui/rider_links.dart) for relevant modes only. These include [NTES](https://cris.org.in/loadpage?page=proNTES), [RailRadar](https://railradar.in/train-status/34164), [Metro Railway](https://mtp.indianrailways.gov.in/documents/press-release), [Yatri Sathi](https://play.google.com/store/apps/details?id=in.juspay.jatrisaathi), [BusBusGo](https://www.busbusgo.in/), [tram contacts](https://www.calcuttatramways.com/contact-us/) and [ferry information](https://transport.wb.gov.in/transport-services/ferry-services/passenger-ferry-services/). External pages, commercial leads and passenger sightings supply no automatic predictions to the planner.

### Rider check before release

1. Open **Local trains**, search by station or number and select a train starting today in IST. Check the boarding and exit stations. For a previous-day train after midnight, use the original start day shown on the card. The timetable search itself uses no train-status API.
2. Tap **Copy number & open NTES**, paste into **Spot Your Train** and verify the selected origin date. Use **Check train** for the fallback. Compare the reported station, delay, time and platform with the station display and the operator. A listed platform is provisional. Check again after a minute to confirm the report advances on the same run. A denial, mismatch, old time or unknown platform should remain explicit.
3. Try that train in the route planner. Compare the stop-specific arrival forecast plus any walk or interchange with the arrival deadline. A train-wide delay alone supplies no stop ETA. An unsafe choice cannot be saved while the warning is current. Confirm the saved plan holds scheduled values only.
4. Loko positions appear as an approximate OpenStreetMap link only for a running train with coordinates within 5 km of its reported station on the matched line. This is a local plausibility check, not a measurement of positional accuracy. The link shares a rounded provider position with OpenStreetMap. The rider's location never goes to either train lookup.
5. Repeat on Android and the intended browser origin. Log aggregate counts of successful, missing, denied, stale and mismatched results, together with ETA and platform accuracy. Use the [RailCore test budget](railcore.md#pilot-decision) for independent comparisons. Keep publication on hold pending actual coverage and approval.

### 1. Keep three access paths separate

| Path | Request and response | Changes for Kal Route |
|---|---|---|
| Licensed public GTFS Realtime | Keyless HTTPS full snapshot, accessible from both Android and the Pages origin. The client accepts binary Protobuf and JSON and reports the number of matched bus runs with positions or predictions. | Use the existing [client](../../app/lib/core/api/gtfs_client.dart), [parser](../../app/lib/core/api/gtfs_realtime.dart), [service details](../../app/lib/features/route/ui/service_updates.dart) and [release probe](../../app/tool/check_realtime.dart). Only this access path currently fits the public URL setting. |
| Authenticated rail, bus or ferry provider | A backend holds the credentials, checks entitlements and quotas, requests only needed runs or boards, deduplicates requests and returns a small trip-specific result. Never expose a raw vendor proxy. | Add a dedicated authenticated client outside the URL setting. Return stop predictions, status, platform basis, source time, display credit and expiry. Keep observations in memory. Add a matching private release probe only after authorization, with the same hold and freshness requirements. |
| Rider-triggered Loko | A person taps **Check train**. A direct client request uses the train number and the origin date. Show [Train data by Loko](https://loko.devh.in) next to each result in at least 12 px. Respect the [origin and client rules](https://loko.devh.in/contact). | Use a separate one-shot action on numbered rail legs. No timers, prefetch, overnight jobs, automated live QA or public relay. Handle plain-text denials even with HTTP 200, plus HTTP 401, 429 and timeouts. A manual lookup does not open the automatic feed gate. |

**Do not enter a commercial API or a key in Transit feeds.** In particular, [RailCore’s API terms](https://railcore.tech/legal/api-terms) restrict raw redistribution and proxies, require fetch-time disclosure and limit live-data retention. [RailRadar’s terms](https://railradar.in/terms) require written agreement for bulk redistribution. Wider commercial integration is subject to provider approval.

### 2. Match the actual service

The [rail crosswalk](rail-stations.json) links all 355 scheduled stations to unique Indian Railways codes, checked against 29,664 calls on 27 routes and 1,637 numbered trains. The inputs are [Calcutta Transport’s GTFS](https://github.com/arkodeepg/calcutta-transport) and [rail station table](https://github.com/arkodeepg/calcutta-transport/blob/main/data/rail/stops.csv). The mapping records version 20261006 and input hashes. Data attribution belongs to Calcutta Transport contributors and © OpenStreetMap contributors under [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). See [source credits](https://github.com/arkodeepg/calcutta-transport/blob/main/CREDITS.md).

| Test run | Scheduled IST | What it catches |
|---|---|---|
| 34164 · SDAH → KBGB | 22:04 → 22:56 | Kolkata local status and exact station order. Compare the [provider’s route](https://railradar.in/train-status/34164). |
| 38305 · SHM → MCA | 10:35 → 12:30 | The route label contains Howrah, but the origin is Shalimar. Santragachi (SRC) is scheduled at 10:45. Compare [38305](https://railradar.in/train-status/38305). |
| 37221 · HWH → BDC | 08:20 → 09:20 | Morning Howrah departures and service identity. |
| 37289 · HWH → BDC | 23:15 → 00:15 next day | The scheduled arrival is 24:15 in GTFS. Keep the original service date after midnight. |

Keep train numbers as strings. Require service date in Asia/Kolkata, both termini, ordered stations, matching scheduled times and version. Train numbers can be reused. A name-only or route-only match cannot establish run identity. Refresh the crosswalk on every timetable change. Recheck samples if the feed version changes.

For an authorized rail trial:

- **RailCore** uses `GET https://ir.railcore.tech/v1/stations/{code}/live` and `GET /v1/trains/{number}/live?date=YYYY-MM-DD`. Start with the station board. Check `start_date`, `timing_basis`, `last_reported_at`, station role, cancellation state and estimated event. Zero delay on a scheduled row is unknown. The train endpoint distinguishes reported, predicted, estimated and scheduled values. Keep usual platforms separate from announced ones. [Board reference](https://railcore.tech/docs/api/live-station-board) · [Train reference](https://railcore.tech/docs/api/live-train)
- **RailRadar** uses `GET https://api.railradar.in/v1/trains/{number}/live?date=YYYY-MM-DD`. Confirm suburban entitlement first. Require evidence for `isLive`, `trackingMode`, `lastUpdatedAt` and stop provenance. The response envelope time measures a different event. [Live reference](https://railradar.in/docs/live-train-status)
- **Loko** uses a rider-initiated `POST https://lokox.devh.in/api/v1/train/live/status` with `train_number` and `date`. Validate `start_date`, `running_status`, `lastUpdateIsoDate` and ordered scheduled stops. When the train number is absent in a response, retain the request identity and require an independent match. [Field guide](https://loko.devh.in/docs/live-train-status)

**Bus, metro, tram, ferry and shared auto** use non-exact frequency records in this timetable. Match route, direction, operational service day, instance start, stop order and dated operator assignment. A true run needs its own identifier and absolute event times. The published VS-1 and VS-2 templates begin at Kaikhali in one direction despite airport-facing route names. Resolve the actual airport stops with WBTC. Until verified, show observations as nearby services without changing the estimated journey. See [GTFS Realtime reference](https://gtfs.org/documentation/realtime/reference/).

### 3. Rider-facing behavior and acceptance

- Keep scheduled and predicted times together. Distinguish observed vehicle positions, reported delays, forecasts, crowd sightings and timetable-only estimates. Include provider and source age, plus fetch time where required. Suppress raw rider identifiers, unsupported precision and estimated GPS markers.
- A direct cancellation or skipped boarding or exit stop can exclude a matched run. Check the new arrival against the actual walk, transfer and arrival deadline. Preserve saved choices when still feasible. A missing report must never imply on-time operation.
- Recheck observation age independently of HTTP time. The existing limit is 90 seconds with at most five seconds forward skew. Remove stale values from live decisions immediately. Only the direct Loko card may retain limited, timestamped historical context for up to 15 minutes. Confirm source observations advance on the **same run**. A fresh wrapper alone is insufficient. [GTFS guidance](https://gtfs.org/documentation/realtime/realtime-best-practices/)
- For a pilot, sample weekday peak, off-peak, weekend and overnight service in both directions. Record submitted journeys, exact matches, fresh matches, unambiguous events, API errors and ETA error against actual arrivals. Report proportions with denominators by route and direction. Review uncertain matches manually. Negative tests should include schedule-only zero, stale and duplicated data, closed service days, unrelated routes, partial cancellations, quota errors, offline recovery and a timetable change.
- Keep service-specific coverage labels. Confirm rights, price, production source timestamp, rider experience on Android and Pages, notification behavior and the [existing release checklist](../../RELEASE_READINESS.md). A licensed, advancing source and explicit release approval are still outstanding. None of the offline checks changes release flags.

## Cost control

The [RailCore pricing table](https://railcore.tech/pricing) advertises 500 evaluation calls a month with a daily limit of 100. Starter lists 40,000 calls for ₹699 per month. A six-month Starter offer may apply to qualifying open-source projects. Eligibility has not been established. [RailRadar](https://railradar.in/pricing) places live suburban coverage in its Enterprise offering. Ask for a quote and verify it against the same sample set.

| Shared board scenario | Requests | Indicative RailCore plan |
|---|---:|---|
| Two stations, 20 minutes per day, one call per minute for five days | 200 total, 40 per day | Within the evaluation quota if eligible |
| Two stations, eight hours per day, every 60 seconds for 30 days | 28,800 | Starter · ₹699/month |
| Two stations, all day, every 30 seconds for 30 days | 172,800 | Scale · ₹6,499/month |

These are planning estimates, with no allowance for retries, extra trains, fees or taxes. Poll only where a contract permits it. Deduplicate by station or run, apply a provider-wide cap and stop when there is no demand. Check the interactive calculator for alternative assumptions. No purchase is recommended before the pilot.

## Reproduce the checks

Run from the repository root with Python 3.9 or later. The catalogue checker requests only public metadata. An incomplete lookup exits with code 2 and preserves the status of the other sources.

```bash
python3 -B tools/check_kolkata_catalogs.py --json
python3 -B -m unittest discover -s tools -p 'test_*.py'
node tools/check_feed_guide.js
```

The browser check uses Chrome and the existing Playwright dependency under `tools/`. Set `CHROME_PATH` if needed. Set `GUIDE_OUTPUT` to write screenshots and a CSV export. The guide works offline and its source links open only when selected.

For the next timetable refresh, use the matching GTFS ZIP and station CSV from the same upstream revision. The generator checks station names, coordinates, IDs, codes and exact rail timing. Compare the output with the reviewed mapping before replacing any files. After review, update both `research/kolkata/rail-stations.json` and `app/assets/rail-stations.json` and rerun the public timetable check. CI requires the two files to match.

```bash
python3 -B tools/build_rail_crosswalk.py --gtfs "$GTFS_ZIP" --stops "$RAIL_STOPS_CSV"
```

Run the following offline checks only with authorized, freshly obtained samples. Use the train’s actual departure date in IST. The checks read standard input, make no network requests and print brief diagnostics. They never grant production approval.

```bash
python3 -B tools/check_railcore_sample.py --gtfs "$GTFS_ZIP" \
  --train 34164 --date "$ORIGIN_DATE" --station SDAH < "$BOARD_SAMPLE"
python3 -B tools/check_loko_sample.py --train 38305 --date "$ORIGIN_DATE" \
  --stop SHM --stop SRC --depart 10:35 --arrive 10:45 < "$TRAIN_SAMPLE"
```

Exit 0 indicates a compatible sample, 1 a rejection, 2 invalid arguments and 3 manual review. A response that lacks a train number, a cancellation or a non-active service may require review. Keep provider responses, credentials and private enquiry details outside version control.
