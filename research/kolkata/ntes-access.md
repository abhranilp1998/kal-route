# NTES access for Kolkata suburban trains

**25 December 2026 · Release on hold**

The [NTES passenger terms](https://enquiry.indianrail.gov.in/mntes/disclaimerDisplay.html) permit links to the official site in a separate window and restrict copying, framing, automated retrieval and redistribution. The passenger site is available for individual enquiries. I could not verify a public, self-service NTES API that allows Kal Route to retrieve and display running status, delay and platform data on Android and the web. No direct-access credentials, tariff or published train-specific deep-link format were established. No application, purchase or outreach was made.

## What a rider can do now

Open [Indian Railways NTES](https://enquiry.indianrail.gov.in/mntes/) and use **Spot Your Train** with the five-digit train number and the date it left its origin in India. This can be yesterday for a train boarded after midnight. Check **Live Station** at the boarding station for its upcoming departures. Confirm the platform on site. The [CRIS project page](https://cris.org.in/loadpage?page=proNTES) describes both functions. RailOne and **139** are other official passenger channels. [Ministry of Railways, 12 August 2026](https://www.pib.gov.in/PressReleasePage.aspx?PRID=2298355&lang=2&reg=48)

The local [Sealdah and Howrah comparison](live-check-2026-12-25.md) found different delay and platform reports for the same stops. A Railway Board review on 18 February 2025 recorded that locally overridden platforms could fail to reach NTES and that train running information could be delayed upstream. This is a documented reason to treat any listed platform as provisional. It does not identify the cause of a particular Kolkata discrepancy. [Railway Board minutes, items 2 and 3](https://rb.indianrailways.gov.in/uploads/directorate/tele_comm/ImpLetters/MoM_IntegrationwithNTES18.02.2025.pdf)

## How to request direct access

1. **Request a written access decision from CRIS.** Address the request to **CPE/COA & NTES** through [contactus@cris.org.in](mailto:contactus@cris.org.in). The [CRIS directory of 12 June 2026, row 27](https://cris.org.in/PDF/Contact%20details%20of%20CRIS%20Officials%20%28as%20on%2012.06.26%29.pdf) lists Achal Jain at +91 11 24104525 or +91 11 24106717, extension 334. Check the latest directory before contacting. The [Kolkata regional office](https://cris.org.in/loadpage?page=proNTES) is at +91 33 22425909. Request routing to Eastern Railway and South Eastern Railway for station-level validation.
2. **Ask for the approved channel.** Request an agreement, an official partner introduction, an API Setu publisher and API identifier, or a supported passenger deep link. A separate open-data request can be routed through **Write to CDO** on the [Ministry of Railways catalogue](https://www.data.gov.in/catalog/indian-railways-train-time-table). The listed timetable was last updated in January 2018. Its catalogue API cannot verify current delays.
3. **Confirm entitlement before budgeting.** Ask for a limited evaluation on numbered EMU and MEMU services across both zones, including overnight and short-terminated runs. Require permission for display on both platforms, journey planning, fallback, comparison, attribution, caching and data retention. Request a tariff covering onboarding, deposits, minimum commitments, usage units, taxes, quotas, bursts, test traffic and SLA. Include service hours, update latency, support and incident procedures. No public NTES feed cost could be verified.
4. **Obtain test access and examples.** Ask the provider for its supported endpoint and data dictionary, timestamp semantics, authentication process, credential rotation, network restrictions and a test environment. Verify whether a field is scheduled, predicted or observed and whether local platform changes are propagated. Ask for null, multi-platform, cancellation, diversion, rescheduling and partial service examples.

### Draft for CRIS leadership, unsent

> **Subject — Kolkata suburban NTES running-status pilot for Kal Route**
>
> We are testing a Kolkata trip planner for Android and web. Can CRIS authorize a limited on-demand enquiry pilot for Eastern and South Eastern Railway suburban trains? We need train number and origin date matching, the last reported station and time, station-specific arrival and departure times and delays, expected platform and changes, and service exceptions. We do not need passenger or booking data.
>
> Please advise the approved API, distributor or passenger link, whether use for public display and journey planning is permitted, and whom we should contact for a trial. We would appreciate the test process, sample records, coverage, update cadence, commercial terms, attribution, retention limits and authentication requirements.

## Why the other official paths are insufficient

| Path | Evidence and decision |
|---|---|
| NTES station displays | The [Railway Board’s NTES–IPIS documentation](https://rb.indianrailways.gov.in/uploads/directorate/tele_comm/ImpLetters/API_based_NTES-IPIS_Integration.pdf#page=44) limits the integration to authorized railway use with station-specific vendor oversight. Do not use station credentials or repurpose that interface for Kal Route. |
| API Setu | No suitable public NTES entry surfaced in the [directory](https://directory.apisetu.gov.in/) or indexed search. This leaves open the possibility of restricted access. If CRIS identifies a service, follow the [consumer approval procedure](https://apisetu.gov.in/sop) and verify its scope. |
| IRCTC TIES | [Policy v2.1, section 2](https://contents.irctc.co.in/en/TIES_Policy.pdf#page=2) covers schedules, fares, availability, station and PNR enquiries. It gives no documented entitlement to the requested running status or platforms. For web and app together the general-firm fee is ₹15 lakh upfront and ₹7.5 lakh minimum annually plus taxes. The eligible startup/MSME figures are ₹7.5 lakh and ₹3.75 lakh. [Fee table, section 6](https://contents.irctc.co.in/en/TIES_Policy.pdf#page=3) A separate refundable ₹5 lakh deposit also applies. [Section 12](https://contents.irctc.co.in/en/TIES_Policy.pdf#page=4) These are **TIES fees only**. Do not use them to estimate an NTES budget. |
| Passenger website or app | Provide a direct external link and a copyable number. A passenger search page alone gives no documented server authentication, stable data contract or redistribution licence. Keep browser cookies, session-based endpoints and page scraping out of the provider connector. |

## Integration and validation plan

- **Primary source.** Once authorized, send the train number and origin day to a narrowly scoped backend. Verify the termini, stop order and timetable locally. Keep any provider secrets on the server. Avoid GPS, personal pins, booking data and raw response logs. Treat Kal Route’s own normalized model as an internal contract until the provider confirms its schema.
- **Match and time.** Check the exact service and the requested segment. Keep source update time, fetch time and event times separate. Retain the project's conservative freshness checks. A stale response, unknown timezone, invalid date, negative elapsed time beyond allowed skew or unmatched run cannot drive a route warning. Repeated timetable values supply no independent ETA. Separate station arrival delay, departure delay and train-wide delay.
- **Fallback.** Prefer a fresh, matching official report. Missing platforms stay unknown. A valid cancellation, diversion, skipped stop or ended run takes precedence over conflicting running data. In the standard build, the rider can use **Check train** after a passenger enquiry. In a configured build, a tap on **Check NTES** can try Loko once on an outage, missing data, denial, request limit or expired report. This is disclosed before the tap. A malformed response or wrong run stops the check. A still-current official report takes priority during a failed refresh. Keep the sources and timestamps distinct. Never silently splice one provider's platform onto another provider’s ETA. Keyless Loko checks require a rider action and visible [Train data by Loko](https://loko.devh.in) credit. [Loko usage rules](https://loko.devh.in/terms)
- **Before release.** Validate each major corridor in both directions at peak, off-peak and weekends. Compare the same station, event type, date and service across sources. Count unanswered, mismatched and expired checks separately. Independently verify platform changes on site. Exercise failure, recovery and expiry with synthetic responses in CI. Confirm an authenticated production-origin request and a physical Android check under the approved terms. Keep the release hold independent of feed success.

## Kal Route backend contract, version 1

The [Flutter client](../../app/lib/core/api/ntes_client.dart) is disabled unless a private build defines `NTES_GATEWAY` as the public HTTPS address of a Kal Route backend authorized to supply this data. This is a proposed internal protocol. No upstream railway interface is implemented here. A working URL or a JSON source label does not establish authority. Verify the operator, access agreement, data provenance and approved origins before configuration. Keep the gateway unset until those checks pass.

Configure only a public DNS hostname over HTTPS on port 443, without user info, query or fragment. Use no secrets in the URL or app. The backend must handle approved upstream authentication, query limits, authorization, attribution, and expiry. For browsers, handle CORS preflight for the approved application origin, JSON content type and POST. Return `Cache-Control: no-store`. The client follows no redirects, allows eight seconds and caps the response at 256 KiB. There is no automatic retry or background request in this client.

### Synthetic request and response

One rider check sends an HTTP POST with this JSON body. The date is the origin date in IST. No boarding point, destination, passenger details or device location are sent.

```json
{"version":1,"number":"00123","date":"2026-12-25"}
```

The following fictitious response is for the [offline unit tests](../../app/test/ntes_client_test.dart), with a client clock of 26 December 2026 at 00:01 IST. A rider boarding at BBB and leaving at CCC should see a two-minute departure shift and a three-minute arrival shift. The train-wide delay is separate.

```json
{
  "version": 1,
  "source": "NTES",
  "number": "00123",
  "date": "2026-12-25",
  "origin": "AAA",
  "terminus": "DDD",
  "state": "running",
  "observedAt": 1798223453000,
  "delayMinutes": 3,
  "calls": [
    {
      "station": "AAA",
      "progress": "departed",
      "scheduledDeparture": 1798223280000
    },
    {
      "station": "BBB",
      "progress": "pending",
      "scheduledArrival": 1798223640000,
      "scheduledDeparture": 1798223700000,
      "updatedAt": 1798223440000,
      "expectedDeparture": 1798223820000,
      "platform": "1A"
    },
    {
      "station": "CCC",
      "progress": "pending",
      "scheduledArrival": 1798224120000,
      "scheduledDeparture": 1798224180000,
      "updatedAt": 1798223453000,
      "expectedArrival": 1798224300000,
      "platform": "12"
    },
    {
      "station": "DDD",
      "progress": "pending",
      "scheduledArrival": 1798224420000
    }
  ]
}
```

### Validation rules

- Supply `source` equal to `NTES` and `version` equal to 1. The partner backend must keep observations from other providers out of these responses. A fallback result belongs to its own source.
- Return the same five-digit number as a string, including leading zeroes, and the same origin day. Include both termini and 2–512 original scheduled calls in order. Station codes are uppercase alphanumeric strings of up to eight characters. Omit the first scheduled arrival and last scheduled departure. Keep the timetable for cancellations and diversions. Match the origin departure, terminal arrival, boarding departure and subsequent exit arrival to the app's schedule. The client rejects a run with an unknown original start. For an outbound partial timetable it requires a matching origin departure, both times at the last covered station, and a later final call matching the true terminus.
- Use integer Unix milliseconds for all instants. `observedAt` is the authoritative source observation. Never substitute a fetch, cache or conversion time. The client records receipt independently, rejects observations 90 seconds old or older, and allows at most five seconds of forward skew. Keep schedules inside the 48-hour window starting at midnight IST on the origin day. The first departure must be on that origin day.
- Supported `state` values are `notStarted`, `running`, `atStation`, `ended`, `cancelled`, `partial` and `diverted`. For each call send `progress` as `departed`, `arrived`, `pending`, or `skipped`. Use a departed prefix followed by at most one arrived call, then pending calls. Skips keep their scheduled position. A selected skipped stop produces a partial-service warning. For a cancelled run, retain the original schedule and mark cancelled calls skipped. Use `ended` on arrival at the terminus.
- Derive progress only from provider evidence. The client derives the last reported station from progress. Optional `delayMinutes` is a signed integer at that report, positive for delay and negative for early running. Omit it if unknown. Preserve a measured zero. Without a train-wide delay, the client displays no invented value.
- Future calls may include `expectedDeparture`, `expectedArrival` and `platform`. Supply the oldest source timestamp for those fields as `updatedAt` on that call. Omit any field whose provenance cannot be established. A platform must be one unambiguous string such as `4` or `1A`. A stale, future-dated or untimed hint is suppressed. Passed stops lose predictions and platform hints. The client suppresses forecasts equal to the timetable and does not extrapolate a last reported delay. Disruption reports show no platform or forecast.
- Return HTTP 200 for a match, 400 for malformed input, 401/403 for access refused, 402/429 for quota, 404 for no report, 409/422 for a mismatched run and 410 for expired data. No response body from an error is displayed. The recipient treats other non-200 codes as unavailable. Fail closed when official coverage is unknown.

Run `flutter test --no-pub test/ntes_client_test.dart` from `app/` for the synthetic checks. They use an intercepted HTTP client and never poll railway services.
