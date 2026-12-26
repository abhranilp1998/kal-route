# Commercial feed options for Kolkata

**25 December 2026 · Hold publication.** None of the offers reviewed established both current Kolkata coverage and permission to display an existing WBTC or direct NTES feed in Kal Route. No account, purchase, contact or authenticated vendor request was made. Prices below are advertised terms, subject to confirmation.

Prioritize [direct NTES access](ntes-access-update.md) and the [New Town stop displays and WBTC](wb-bus-access.md). For a separate rail trial, use the existing RailCore pilot. If the bus operators cannot export an existing feed, a willing operator could generate a new one on a single route.

## Rail trials

| Candidate | Advertised terms | Decision |
|---|---|---|
| [RailCore](https://railcore.tech/pricing) | Free evaluation allows 500 requests a month, 100 a day. Starter costs ₹699 a month for 40,000 requests and supports commercial use. | Request a private trial for Sealdah and Howrah. Follow the [pilot runbook](railcore.md) and [API terms](https://railcore.tech/legal/api-terms). Keep keys on the server, show fetch time and discard live data within 24 hours. The retention limit does not determine freshness. |
| [RailRadar](https://railradar.in/pricing) | Enterprise explicitly includes live suburban data. Pricing is by agreement. | Ask contact@railradar.in for a Kolkata sample and a capped quote. The lower tiers' local train lookup does not establish live access. Confirm rider display, notifications and attribution under the [terms](https://railradar.in/terms). |
| [Zyla Labs](https://zylalabs.com/api-marketplace/travel%2B%26%2Btransportation/indian%2Btrain%2Brunning%2Bstatus%2Bapi/13997) | Basic costs US$24.99 per month for 200 requests, with extra charges above the cap. | Require a sample containing the actual observation time, stop-level delay, platform provenance and suburban service date before spending. |
| [IRCTC.dev](https://irctc.dev/) | The independent service advertises 10,000 sign-in credits and ₹99 for a 100,000-request top-up. | Its [terms](https://irctc.dev/terms/) restrict aggregation and redistribution. Seek written permission for the planner and evidence of upstream rights before considering it. |

**A five-day RailCore test would use 100 successful requests.** Each day, fetch [station boards](https://railcore.tech/docs/api/live-station-board) twice in each of two time windows at both stations (8 calls). Check six operating [trains](https://railcore.tech/docs/api/live-train) twice each (12 calls). Rotate corridors, directions, weekdays, weekends and a midnight crossing. Count other projects on the same account against the cap. Disable automatic retries on quota errors.

Compare each observation against a contemporaneous manual NTES check. Include the [previous platform disagreements on 31339 and 30123](android-check-2026-12-25.md) when operating. Match origin service day in IST, train number, station and scheduled call. Count missing reports, stale reports and mismatches separately. Suppress conflicting platform advice and keep missing delays unknown. A matching train number alone cannot verify an observation.

## Bus options with operator consent

These suppliers sell tools to operators. Access to a fleet requires the operator's agreement, confirmed route assignments and permission to show vehicle positions or derived arrivals to riders.

| Option | Cost for three buses | What the pilot would need |
|---|---|---|
| [AddTransit driver app](https://addtransit.com/driver-app.php) | US$45/month for GPS tracking at US$15 per vehicle. Optional hosted timetable adds US$15/month for one route. [Pricing](https://addtransit.com/pricing.php) | Operator-issued Android phones can publish GTFS Realtime positions. Confirm India support, private feed export, trip assignment and on-duty tracking only. The timetable plan includes automatic submission to other consumers. Require an isolated test feed with distribution disabled. |
| [Fleettrack API](https://fleettrack.in/pages/fleettrack-api-integration) | ₹1,200 for three tracking licences and API add-ons at ₹200 each per vehicle for each component. Confirm the billing period. Sandbox testing is free. | Best fit for compatible existing trackers. Ask for the REST or webhook sample, capture timestamp and a separate dispatch mapping from vehicle to run. Exclude vehicle registration, driver details and history. |
| [EchoWeb](https://echoweb.in/live-bus-tracking-software) | ₹750–1,200/month at ₹250–400 per bus. | The vendor lists Kolkata and Howrah. Require an API export demonstration, total hardware and data costs, and permission for passenger use. |
| [Traccar API](https://www.traccar.org/traccar-api/) | [Hosted accounts](https://www.traccar.org/pricing) start at US$9.95/month. Confirm capacity and device costs. | Suitable if the operator already uses Traccar or needs a fleet server. An authorized position stream still needs dispatch assignments before it can identify a bus approaching a given stop. |

Run a private trial on one operator-approved route in both directions. Keep rider GPS separate. Obtain written permission covering display, retention, revocation and outage handling. Use pseudonymous vehicle IDs and match route, direction, service date, trip ID and instance start time for frequency service. Test a vehicle swap, a missed report, a route reversal and an off-duty phone.

Follow [GTFS Realtime best practices](https://gtfs.org/documentation/realtime/realtime-best-practices/) for updates at least every 30 seconds and position or trip observations no older than 90 seconds. Check the measurement timestamp even if the feed header is fresh. Verify arrivals at two stops before displaying predictions. A GPS point alone cannot establish a delay against a frequency estimate.

## Providers to revisit only after coverage changes

- [Mappls World](https://developers.mappls.world/docs/guides/transit) documents vehicle and departure endpoints. Its guide describes `transit.realtime` as empty. Require current Kolkata records with measured times and the live flag before integration.
- [JodoYatra](https://jodoyatra.in/en/developers) labels bus corridors as scheduled or estimated. Its developer allowance does not establish vehicle tracking.
