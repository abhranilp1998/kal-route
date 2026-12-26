# Kolkata bus access review · 25 December 2026

**Hold publication.** The best defined first request is for two live stop displays in New Town. In parallel, ask WBTC for a Kolkata pilot. No reusable public endpoint or priced subscription with verified, current WBTC coverage emerged from these checks. No account, purchase or access request was made.

## First request · New Town

1. [NKDA’s command centre](https://nkdamar.org/iccc) describes estimated arrivals covering 600 buses and 29 bus stops. The [earlier national case study, page 110](https://niua.in/intranet/sites/default/files/2805.pdf#page=110) describes about 441 buses, combining GPS, RFID, traffic data and depot input. Treat these counts as project descriptions. Request a current list of connected stops, operators and routes.
2. The official [IUDX provider record](https://cos.iudx.org.in/iudx/cat/v1/item?id=c831f409-9562-4d49-a504-81d0a6bb26d4) identifies **New Town Kolkata Green Smart City Corporation Limited**. Ask the [NKDA help desk](https://nkdamar.org/contact-us) at helpdesk@nkda.in to route a request to that corporation’s passenger display team. Request an opt-in trial of the ETA data sent to two screens on one corridor in both directions. Ask for a sharing agreement and a quote for a direct export or a separate secure IUDX resource.
3. I rechecked the public catalogue. [Kolkata](https://cos.iudx.org.in/iudx/cat/v1/search?q=%22Kolkata%22&limit=100) returned 11 records and [WBTC](https://cos.iudx.org.in/iudx/cat/v1/search?q=%22WBTC%22&limit=100) returned zero. The [passenger display resource](https://cos.iudx.org.in/iudx/cat/v1/item?id=21e1ef27-3af8-4303-9a00-e9236aa63909) is restricted to equipment coordinates in a [points-of-interest group](https://cos.iudx.org.in/iudx/cat/v1/item?id=81fffc2c-cb48-4223-8681-48cdf527472a). Registering to access that record alone would leave the planner without arrivals. For a **new** live resource, request the resource ID, read rights, and separate permission to show derived predictions to riders. The [consumer instructions](https://docs.iudx.org.in/docs/consumer/consumer/) describe registration and token-based access.

If New Town publishes an arrival resource, use the assigned server and a server-side IUDX token to read [the latest record](https://docs.iudx.org.in/docs/consumer/consumer_data_access_apis/) at `GET …/entities/{id}`. Check the source timestamp on each sample. The last published record can be stale. For continuous updates request a separate [subscription policy](https://docs.iudx.org.in/docs/provider/provider_manage_policies/) and use the [subscription API](https://docs.iudx.org.in/docs/consumer/consumer_data_access_subscription/) to obtain the stream details. No live Kolkata resource ID was identified.

## WBTC, Yatri Sathi and vendor options

- **Passenger access today.** The [state IT department’s Android listing](https://play.google.com/store/apps/details?id=in.juspay.jatrisaathi) advertises bus tracking and booking. A rider can use *Where Is My Bus* in Yatri Sathi. The [launch announcement](https://www.linkedin.com/posts/nammayatri_yatrisathi-whereismybus-govtofwestbengal-activity-7327281462121062400-4gxU) described 60 buses on 16 routes. [A July 2025 report](https://timesofindia.indiatimes.com/city/kolkata/push-for-pvt-bus-app-rollout-by-durga-puja/articleshow/122232920.cms) subsequently reported about 350 integrated buses and expansion plans. Neither count verifies a specific route or current service.
- **Access request.** Ask [WBTC operating and traffic management](https://www.calcuttatramways.com/wp-content/uploads/2026/10/rti_disclosure_detailed_report_final_new.pdf#page=6) via mdwbtc2020@gmail.com and [Yatri Sathi support](https://www.yatrisathi.in/Terms%20Of%20Use%20-%20YatriSathi.pdf) via yatrisathi.support@wb.gov.in for a passenger-only feed, rate limits and commercial terms. Request both directions of VS-1, VS-2 and AC-39 and a distinct entitlement for privately operated 230 and 45B. Ask where the airport services actually terminate. Do not copy private app traffic or use the [state device backend for equipment manufacturers](https://transport.wb.gov.in/wp-content/uploads/2022/12/437-VLTD-T-DTE-2022-1.pdf).
- **Paid implementation lead.** [Ideation’s public transport product](https://www.ideationts.com/index.php/ideal-transport/) supports route assignment, vehicle reporting and stop ETAs. Its [portfolio](https://www.ideationts.com/index.php/portfolio/transport-optimization/) dates the project to 2016. Ask for an operator-backed pilot quote only if WBTC or a willing private operator confirms current authority to supply data. No current WBTC resale right or price was found. A competing deployment could collect positions directly with an operator’s permission.
- **Crowd reports.** [WB Bus](https://play.google.com/store/apps/details?id=com.wbbus.service) advertises passenger delay reports. Obtain written access, source age and moderation details before considering a separate rider-report layer. These reports cannot verify vehicle GPS or trip-specific delay.

## Trial acceptance

Ask for two successive samples of the same service, display-to-stop mapping, route and direction, service date, trip instance, ordered calls, measured time, predicted arrival and the observation timestamp. Compare predictions to actual arrivals at both displays. Require clear pricing, permissions for rider display and alerts, retention limits and an outage policy. Keep tokens server-side and reject registration numbers, passenger details and driver identifiers.

If the trial provides display predictions only, show them beside the correct stop and direction. Do not infer a vehicle position or assign the ETA to a particular planned departure. The timetable uses frequency templates. Replanning needs an unambiguous run and fresh matching events. See the [integration plan](README.md) and [publication checks](../../RELEASE_READINESS.md).

## Pilot requests ready for review

These drafts have not been sent.

### New Town display operator

**Subject — Request for a two-stop passenger arrival trial in New Town**

Could you connect us with the team that operates New Town’s real-time bus arrival displays? We are testing Kal Route, a Kolkata trip planner. We would like to compare a read-only data sample with two working displays on one route in both directions. We need the arrival predictions, not a map of the equipment.

Can you share the available stops, direction and route identifiers, measurement time, predicted arrival and a service identifier where available? A sample covering consecutive updates and a service gap would help us check stale reports. Please indicate whether this can be provided through IUDX or another approved channel and quote the pilot and production charges separately. We need written terms for passenger display on Android and web. We do not need registration numbers, passenger data or driver details.

### WBTC and Yatri Sathi

**Subject — Authorized Kolkata bus information for VS-1, VS-2 and AC-39**

Which team can approve passenger information access for a route planner? We would like a limited test of both directions on VS-1, VS-2 and AC-39. Please confirm the airport and Kaikhali stops, the participating routes and whether any private routes, particularly 230 or 45B, require separate agreements.

Could you offer a time-limited sample of GTFS Realtime positions or stop predictions with the matching timetable, trip identifiers and observation times? If you use a different format, a data dictionary and two successive observations from the same trip would help us assess the work. Please indicate charges, permitted rider display, attribution, request limits, retention and the contact for reporting service errors. The pilot will remain private until separately approved.
