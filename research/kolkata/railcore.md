# RailCore Free · Kolkata local train pilot

**25 December 2026 · Local evaluation only · Release on hold**

The [client](../../app/lib/core/api/railcore_client.dart) and [local server](../../tools/railcore_pilot.py) have passed synthetic checks. See the [simulated report](../../screenshots/1.2.0-local/railcore-simulated.png). No RailCore credential was available. We have made zero authenticated API calls. Live match rate, report age, forecast error and platform accuracy are still unknown.

## What looks promising

RailCore’s public passenger boards give us a shortlist for a trial. Indexed snapshots are historical and the linked pages change throughout the day.

| Station | Evidence from the passenger board | What to check in the API |
|---|---|---|
| [Brace Bridge](https://railcore.tech/tools/live-station?station=BRJ) | On 25 Dec, the board showed forecasts and platforms for 34118 and 34115, opposite directions between Sealdah and Budge Budge. Their scheduled calls here matched the reviewed timetable. Another train, 31051, had a timetable-only entry one minute later than our schedule. | Test the first two in both directions. Investigate the discrepancy on 31051 before considering a looser match. |
| [Mecheda](https://railcore.tech/tools/live-station?station=MCA) | A 21 Dec snapshot included a forecast and platform for Shalimar–Mecheda local 38305 alongside services with only a schedule. | Confirm SHM as the origin. Compare the departure at SRC and arrival at MCA. |
| [Howrah](https://railcore.tech/tools/live-station/hwh) and [Sealdah](https://railcore.tech/tools/live-station/sdah) | RailCore advertises both boards. Exact API coverage still needs measurement. | Sample 37221 and overnight 37289 from HWH, then 34164 from SDAH. Keep the original service day after midnight. |

The [quickstart](https://railcore.tech/docs/quickstart) lists **500 calls per monthly cycle, 100 per day, 60 per minute** across the account. [Live train status](https://railcore.tech/docs/api/live-train) and [station boards](https://railcore.tech/docs/api/live-station-board) each cost one successful request. The [terms](https://railcore.tech/legal/api-terms) limit Free to evaluation and personal use. Check the [current prices and open-source offer](https://railcore.tech/pricing) before considering production. The offer requires separate approval.

## Run privately

1. Use a trusted single-user machine with Python 3.9+, Flutter and a current browser. Follow the [RailCore quickstart](https://railcore.tech/docs/quickstart) to verify your email, review the terms and create a dedicated Free key with only `live:read`. Store it in a secret manager. Keep it out of chat, builds, screenshots, command history and repository files.
2. Download the [Calcutta Transport timetable ZIP](https://raw.githubusercontent.com/arkodeepg/calcutta-transport/main/gtfs/calcutta-transport-gtfs.zip) and set `GTFS_ZIP` to its local path. The server checks the exact hash against the [reviewed mapping](rail-stations.json). If upstream changed, review the mapping again using the [refresh instructions](README.md#reproduce-the-checks).
3. From the repository root, build a separate web pilot **before** loading any key. Inject `RAILCORE_KEY` into the Python process only. The example below prompts without echo on macOS zsh and limits the credential to a subshell.

```zsh
(cd app && flutter build web --profile --dart-define=RAILCORE_PILOT=true -o build/railcore)
(
  read -rs 'RAILCORE_KEY?RailCore key (hidden) '
  echo
  export RAILCORE_KEY
  python3 -B tools/railcore_pilot.py --gtfs "$GTFS_ZIP"
)
```

4. Open [the private web pilot](http://127.0.0.1:8776/) on this machine. Choose a numbered local train whose service starts today or a service that began yesterday and runs after midnight. Tap **Check RailCore · pilot**. The regular release and Android builds do not show this action. The passenger board links remain separate.
5. Stop the server with Ctrl+C when finished. Never expose it through a tunnel, LAN or public host. Loopback and browser origin checks do not isolate other processes on a shared computer. Revoke the dedicated key when evaluation ends.

## What a check does

The app supplies the exact leg to the local process. It verifies the date, calendar, stations, times and train number against the local ZIP. Only the train number, origin date and terminal station codes go to RailCore, using its train endpoint. The app sends no GPS coordinates, saved places or credentials. One tap can consume at most one request. No background refresh, bulk download, response logging or retry occurs.

Only an ordered match of every booked halt and time is eligible. We ignore non-stopping pass-through stations. Unknown diversions, changed schedules, inconsistent predictions and missing evidence fail closed. Report time and source retrieval time must both be less than 90 seconds old and within five seconds of forward clock skew. The passenger panel labels each timestamp and removes expired reports. A timetable-only event never supplies a delay. Cancellation and disruption reports suppress both timing and platform predictions.

The displayed delay measures the last reported train delay. Boarding and exit estimates are independent stop forecasts. When neither stop has a forecast, the pilot requires an actual event at the reported halt to corroborate the delay. A diversion that changes the ordered calls, flags a diverted station or carries an unrecognized official notice can appear as an unavailable or mismatched report. Check railway notices for route changes even when a check returns no report.

The train endpoint’s platform is **expected**. Check announcements at the station. A station-board record can separately distinguish announced, expected and usual platforms. The pilot deliberately avoids a second API request. Use the [board diagnostic](../../tools/check_railcore_sample.py) for authorized board samples.

The server accepts one request at a time, waits five seconds between attempts and 60 seconds between checks of the same train run. It stops calling the provider after 20 attempts in a session, or earlier on access refusal, throttling, exhausted credits or service backoff. Review your account and any provider wait period before a new session. Session limits reset on process restart. The provider enforces account-wide limits across sessions and keys.

## Pilot decision

Try ten separate journeys with two manual checks per journey, at least one minute apart, while running. Include peak, off-peak, weekend, both directions and one overnight trip. At most **20 calls** use **4%** of the monthly Free allowance. For each line count exact matches, fresh reports, advancing timestamps on the same run, forecasts, platforms and missing results, using all attempts as the denominator. Compare forecasts to actual station arrivals and platforms to display boards. Keep only aggregate results. Do not archive payloads.

Review missed or ambiguous cases before widening coverage. An active rider check does not establish fleet coverage or authorize release. Production access, real observations, device verification and [release approval](../../RELEASE_READINESS.md) remain separate.

### Offline checks

```sh
python3 -B -m unittest tools.test_railcore_pilot tools.test_check_railcore_sample
(cd app && flutter test test/railcore_client_test.dart)
```
