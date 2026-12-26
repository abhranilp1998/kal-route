# Android journey checks · 25 December 2026

**Release on hold.** All times here are IST. The timetable was [Calcutta Transport](https://github.com/arkodeepg/calcutta-transport), version 20261006. The train observations below were time-limited passenger enquiries. Recheck before travelling.

## Physical Xiaomi · Android 13

Installed and launched the local 1.2.0 APK and updated it in place after the fixes. On the unlocked phone, **Nearby stops → Use my location → Only this time** returned a device fix and 28 stops within 3 km. The train filter returned two stations, and **Departures** opened the correct station and date. A second foreground lookup returned the same count. The bus filter returned 20 stops and expanding a stop showed 15 scheduled lines. No location was injected on the phone, no personal pin was saved and no location screenshot was added to this repository.

After the tests, the original stay-awake setting was restored and the display was switched off. Android subsequently reported the one-time fine and coarse location permissions had both expired. The temporary handset screenshot was removed.

The separate debug test package used public stops, its own SQLite database and the actual network timetable. Each of these Saturday 26 December journeys was planned, saved and read back on the handset with a 10:00 arrival target.

| Journey | Leave with buffer | Arrive | Timetable result |
|---|---|---|---|
| Alipore Zoo → Sealdah → Dum Dum Junction | 08:30 | 09:55 | Bus 230, walk, 15-minute break, local 31229 |
| Sealdah → Dum Dum Junction → Barrackpore | 08:31 | 09:28 | Local 31223, 15-minute minimum break, local 31517 |
| Howrah Junction → Bandel Junction | 08:28 | 09:24 | Local 37651 |
| Sealdah → Baruipur Junction | 08:50 | 09:39 | Local 34826 |

These are timetable plans. The [device test](../../app/integration_test/itinerary_device_test.dart) checked exact train identity, the arrival deadline, the break and the saved route. It made no vehicle or running-status requests. The [interactive test](../../app/integration_test/app_flow_test.dart) passed on both the physical Xiaomi and the emulator. It opened the station search, map, stop list, route details, saved break and nightly refresh.

### Bus 230 and train 31229 on the emulator

1. With one-time foreground permission, simulated public stop locations returned Alipore Zoo, Dum Dum Junction and Sealdah. The rail and metro stops at Dum Dum were distinguishable. Saved the three station pins, selected Sealdah as the intermediate stop and chose Saturday at 10:00.
2. The [route preview](../../screenshots/1.2.0-local/android/emulator-break-preview.png) included 85 minutes from leave time to arrival. The [full stop list](../../screenshots/1.2.0-local/android/emulator-bus-rail-stops.png) showed an estimated bus at 08:50, Sealdah Station at 09:21, a six-minute walk and a 09:27–09:42 break. The timetable left **two minutes** to board local 31229 at 09:44. Bus timing and the station transfer remain uncertain.
3. Saved and reopened the [journey timeline](../../screenshots/1.2.0-local/android/emulator-bus-rail-timeline.png). The five-minute preparation buffer, estimated bus wait, walk and break were distinct. The route arrived five minutes before the target. Check the actual platform and allow more time for a transfer when needed.

## Passenger checks · Friday evening

Compared individual [Indian Railways NTES](https://enquiry.indianrail.gov.in/mntes/) enquiries on the Mac with manual [Train data by Loko](https://loko.devh.in) checks in the Android app. 34746 and 34549 were checked on the phone, 37201 on both the phone and the emulator, and the other services on the emulator. No licensed server gateway was active. An asterisk on NTES denotes a provisional value. A delay at one station cannot validate a forecast or observation at a different stop.

| Service | Observation and discrepancy |
|---|---|
| 34746 Sealdah → Lakshmikantapur | At 19:51:19 the handset showed a 19:49:53 Loko report from Ballygunge, 4 minutes late. The selected section showed 20:01–21:16, with both platforms listed as 2. NTES at 19:52 showed an older 19:41 update, a 19:36 on-time departure from Sealdah and provisional 19:57–21:12 times. NTES gave no boarding platform and listed destination platform 2. Only the latter matched. |
| 34549 Canning → Sealdah | At 19:51:31 the phone identified a 19:49:44 Champahati report of 7 minutes late as last known. No current predictions or platforms were shown. NTES updated at 19:51 and showed a 19:49 departure from Champahati, 5 minutes late. NTES listed provisional Sealdah platform 20 and no platform at the selected boarding stop. |
| 37201 Howrah → Bandel | At 19:31, NTES showed Belur departure at 19:14, 7 minutes late, and Bandel at 19:55. Loko's 19:30:30 observation was at Rishra, 11 minutes late, with Bandel expected at 20:00. Both listed Bandel platform 1. At 19:55 the handset showed only an older Loko report, one minute early at Bhadreswar. NTES showed departure from that station 17 minutes late and a later report at Chuchura 11 minutes late. NTES had revised the Bandel forecast to 20:00, platform 1. The stale report must not guide boarding. |
| 31923 Sealdah → Gede | NTES showed Ichhapur at 19:10, 6 minutes late. The 19:31 Android check showed only a last-known Naihati observation at 19:26:37, 1 minute late then. The app suppressed current predictions and platforms for the stale report. |
| 31339 Sealdah → Dum Dum | Around 19:26, both showed the 20:05–20:16 section before departure. NTES listed platforms 3 and 1. Loko listed 2 and 1. |
| 30123 Dum Dum → Barrackpore | Both showed the 20:34–20:55 section. NTES listed platforms 3 and 3. Loko listed 4 and 1A. |
| 34644 Sealdah → Baruipur | Around 19:20 both had the 19:24–20:10 service yet to start, with platforms 17 and 3. A subsequent Android check after 19:24 warned that the boarding time had passed and departure was unconfirmed. No delay was inferred. |
| 31839 Sealdah → Krishnanagar | The timetable contained the run. NTES returned an invalid train number and the app could not match the fallback report. This did not establish cancellation. |

The emulator saved the 31339 → 30123 journey and reopened the [timeline](../../screenshots/1.2.0-local/android/emulator-break-timeline.png). Leave 19:58, five-minute buffer, two minutes to board, arrive at Dum Dum at 20:16, break for 15 minutes with one minute spare, allow two minutes to board, arrive at 20:55. The elapsed duration is 57 minutes. An earlier preview omitted the five-minute buffer from its duration. The corrected summary now includes it once.

## Bus and location limits

Bus 230 was a frequency estimate. No verified current vehicle or delay was available. Passenger checks for [45](https://www.busbusgo.in/community/ref-route-1db5438c921b8922e84e), [45B](https://www.busbusgo.in/community/ref-route-a8520d168d34a7e64010), [VS-1](https://www.busbusgo.in/community/ref-route-02fef0f89b767d2ebfd1) and [VS-2](https://www.busbusgo.in/community/ref-route-2835e736f36a802d1efc) showed no active tracker in the snapshots reviewed. [WBTC notices](https://www.calcuttatramways.com/notice/) provide operator information. NTES covers rail. Missing bus reports establish neither punctuality nor cancellation.

Simulated station locations on the Android emulator exercised the one-time permission flow and nearby search at Sealdah, Dum Dum, Alipore Zoo and Barrackpore. Stale, future and very imprecise fixes, loss of permission, hiding the app and opting out are covered separately by automated checks. An initial handset test exposed that the manual results survived backgrounding. After the fix, a fresh foreground lookup returned 28 stops. Backgrounding and reopening the same activity cleared the results and offered a new lookup. A two-minute expiry and late response suppression passed in widget tests. The physical test used the Android location service. Its reported distances are approximate straight-line distances, and no independent survey of position accuracy was performed.

## Release blockers

Recheck conflicting platforms on station displays. Obtain authorized live feed access, validate fresh observations against the right services and review coverage. The [NTES gateway](ntes-access.md) remains disabled. Use the [release checklist](../../RELEASE_READINESS.md) before any publication decision.

## Late-night follow-up · 25 December 2026

All observations below are test evidence in IST. They have expired. No NTES or bus feed was activated.

**Xiaomi.** The phone remained locked for this round. The isolated test package downloaded the timetable, planned and reloaded the same four journeys, then exercised two synthetic scenarios on the handset. The Howrah 37291 check selected the correct date among repeated listings, collapsed consistent reports and refused contradictory platforms. The bus 230 check accepted a matching binary GTFS Realtime position, rejected a 91-second-old fix and rejected a different 230 route variant. A position did not turn an estimated trip into an exact departure. The test package used a separate database. The local debug-signed 1.2.0 rider APK was updated in place at 23:48. The test package was removed. The display was left in doze with stay-awake disabled. GPS and interactive passenger checks on the handset are from the earlier session above.

**Live passenger checks.** The [Loko station API](https://loko.devh.in/docs/live-station) and [train API](https://loko.devh.in/docs/live-train-status) were checked manually in Kal Route on a temporary Android emulator. The [NTES enquiry](https://enquiry.indianrail.gov.in/mntes/) was opened separately in the desktop browser. No private endpoint or station display credentials were used.

- **37557 at Naihati** produced an unmatched board response. No live departure was verified. The app must not infer cancellation.
- **37291 at Howrah** appeared more than once on the station board. At 23:38 the train view indicated it had yet to start. The listed platforms were provisional. The original board parser rejected repeated numbers before checking the run. The fix matches each row against the origin day, train number, termini, boarding station and scheduled instant. On recheck at 23:43 there was no usable station observation. An entry without live data now has a separate explanation.
- **37289 at Chandannagar** exposed conflicting predictions. The train left its origin on 25 December. The scheduled departure at Chandannagar was 23:59. Each source predicted that departure would occur after midnight on 26 December. They were observed at different times, so the differences do not establish which source was right.

| Source | Provider update on 25 December | Predicted departure on 26 December | Delay at this stop | Platform |
|---|---|---|---|---|
| Loko station board | 23:43:59 | 00:04 | 5 min | 3 |
| Loko train report | 23:44:08 | 00:12 | 13 min | 3 |
| NTES passenger site, inspected at 23:45 | 23:42 | 00:07 | 8 min | 3, provisional |

At 23:44:33 the station check correctly warned that the two Loko reports disagreed. The planner now keeps this warning for the exact leg in either lookup order while both reports are current. It suppresses disputed forecasts and platform advice. A train-wide delay is separate from a boarding estimate. Earlier or later dates, other boarding stops and other trains cannot inherit this conflict. No arrival, actual departure or physical platform was verified on site.

**Android links.** Neither the NTES app nor Yatri Sathi was installed on this Xiaomi. The Android bridge tries the published app package only when tapped and passes no route or coordinates. Automated tests simulated both installed and missing apps, blocked launches and web fallback. A physical handoff to either installed app remains unverified.
