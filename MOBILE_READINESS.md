# Kal Route 1.2.0 on Android phones

**26 December 2026 · Local device test report**

**The Xiaomi installed the Chrome web app through Google Play.** The walkthrough passed on the phone. The installed app reopened a Park Street to Sealdah trip after a cold start with the local server disconnected. The preview uses a USB-forwarded local origin. These tests predate the India network picker. They left the rider's native installation intact.

## A rider's first trip

The [Plan screen](screenshots/1.2.0-local/mobile/android-start.png) offers a sample trip or immediate entry. A rider can skip the sample, go back, or [replay it in Settings](screenshots/1.2.0-local/mobile/android-settings.png). The sample saves no places or trips and uses no location, notification or live train requests.

| 1. Pick an arrival | 2. Compare trains | 3. Check when to leave | 4. Start planning |
|---|---|---|---|
| ![Arrival time](screenshots/1.2.0-local/mobile/guide-1.png) | ![Two trains](screenshots/1.2.0-local/mobile/guide-2.png) | ![Departure and buffer](screenshots/1.2.0-local/mobile/guide-3.png) | ![Start a real journey](screenshots/1.2.0-local/mobile/guide-4.png) |

The example uses two scheduled Howrah to Bandel runs from timetable 20261006. Train 37651 leaves at 08:35 and arrives at 09:24. The sample leave time is 08:28 after allowing five minutes of buffer and two minutes to board. Choosing [train 37221](screenshots/1.2.0-local/mobile/chrome-example.png) changes the leave time to 08:13. These are fixed examples. Riders should check the service for their travel date.

## From Park Street to Sealdah on the Xiaomi

| Plan | Join midway | Transfer | Change route |
|---|---|---|---|
| ![Park Street to Sealdah](screenshots/1.2.0-local/mobile/xiaomi/new-detail.png) | ![Esplanade](screenshots/1.2.0-local/mobile/xiaomi/midway.png) | ![Central](screenshots/1.2.0-local/mobile/xiaomi/transfer.png) | ![Switch to C36](screenshots/1.2.0-local/mobile/xiaomi/replacement.png) |

1. Used the public place index to find Park Street and Sealdah. Set today's arrival to 15:54 IST. Compared five options including KB12 and a Blue Line connection to C11. Saved the Metro and bus option with a 14:45 leave time.
2. Reopened the [saved route](screenshots/1.2.0-local/mobile/xiaomi/offdetail.png) with the web server disconnected. After reconnecting, opened **Start journey** and manually chose Esplanade. The next stop was Chandni Chowk. At Central the instructions changed to boarding C11.
3. Set a pin at Central and compared [five onward options](screenshots/1.2.0-local/mobile/xiaomi/reroute.png). Selected [C36](screenshots/1.2.0-local/mobile/xiaomi/reroute2.png), then ended the journey. The [original plan](screenshots/1.2.0-local/mobile/xiaomi/retained.png) was unchanged.
4. Used **+** on the map, named the marker Test Tree and used the [custom emoji picker](screenshots/1.2.0-local/mobile/xiaomi/emojiopen.png) to select 🌳. The marker [survived a cold start](screenshots/1.2.0-local/mobile/xiaomi/tree-restore.png). Opened [Edit marker](screenshots/1.2.0-local/mobile/xiaomi/tree-verify.png), confirmed removal and checked the [map afterwards](screenshots/1.2.0-local/mobile/xiaomi/tree-removed.png).

**One real train enquiry.** At 14:40 IST on 26 December the [Loko response for Howrah to Bandel train 37253](screenshots/1.2.0-local/mobile/xiaomi/train-checked.png) said “Yet to start”. The app left departure unconfirmed and marked the platform provisional. This was a single passenger enquiry. No automatic network-wide vehicle feed was connected.

**One real GPS reading.** With Android's **Only this time** permission the isolated test consumed one fresh foreground fix, passed it to the journey matcher, cleared it and ended the subscription. No rider coordinates were logged, saved in a trip or captured on screen. The journey above used manual progress. No one rode the route for this test.

**Simulated movement in Chrome.** An optimized build followed [test GPS](screenshots/1.2.0-local/mobile/journey-following.png), rejected an imprecise reading, warned after [repeated deviation](screenshots/1.2.0-local/mobile/journey-away.png), recovered, paused, resumed and [stopped location at arrival](screenshots/1.2.0-local/mobile/journey-arrival.png). Denying permission still allowed **Next stop**. A temporary position error between readings no longer cancels the watch. Map lines connect scheduled stops directly. Curved roads and tracks, missed stops and weak GPS can make alignment uncertain. A physical journey is still needed to assess accuracy.

## Installation and storage

The [web entry screen](screenshots/1.2.0-local/mobile/web-options.png) offers **Install web app**, **Use in browser** and **Get the Android app** before loading Flutter. The native app also has [Installation options](screenshots/1.2.0-local/mobile/android-options.png). The links still lead to previously published software until release.

| Android Chrome check | Result |
|---|---|
| Xiaomi 2109119DI · Android 13 · Chrome 161 | Used the [Install app prompt](screenshots/1.2.0-local/mobile/xiaomi/prompt.png) at `http://localhost:8137/kal-route/`. Play returned `webapk_install`, status 0. Android reported package `org.chromium.webapk.a206df5da2bc0571d_v2` with installer `com.android.vending`. Its launcher opened a standalone [Kal Route window](screenshots/1.2.0-local/mobile/xiaomi/webapk-plan.png). Chrome [detected the installation](screenshots/1.2.0-local/mobile/xiaomi/detected.png) and hid the duplicate button. |
| Xiaomi after disconnect | Removed the USB port mapping, stopped just the preview package and launched its MAIN/LAUNCHER activity. Android reported a cold launch into Chrome's WebAPK activity. The [saved trip appeared](screenshots/1.2.0-local/mobile/xiaomi/final-cached.png) without a toolbar. Internet access for other services remained available. The preview stays installed and depends on retained browser data. |
| Emulator without a working Play account | Both local and published origins offered a [1 × 1 shortcut](screenshots/1.2.0-local/mobile/chrome-shortcut.png) after an install attempt. Cancelled both. Play reported `WebAPK service unknown_account`. Kal Route never counts a prompt or shortcut as a confirmed installation. |
| Browser fallback | After [cancelling](screenshots/1.2.0-local/mobile/chrome-cancel.png), the rider could complete the walkthrough, select the second train and [open Add place](screenshots/1.2.0-local/mobile/chrome-plan.png) in Android Chrome. |
| Desktop Chrome at 320 × 640 and 390 × 844 | Manifest and Chrome installability checks passed under `/kal-route/`. Synthetic prompt responses covered dismissal, failure and acceptance. Simulated standalone mode bypassed the chooser. Blocked storage showed recovery instructions. Restoring access and retrying worked with service workers blocked. |

The initial HTML, installer, worker, manifest and 192 px icon total 20,421 uncompressed bytes. The scoped offline cache held 10,782,532 bytes of response bodies after the walkthrough in each test profile. These figures exclude browser overhead, HTTP cache, personal data and operating system storage. They do not predict total installation size. Clearing browser data or eviction can remove saved trips or offline access. The web and native databases are separate.

**Remaining installation check.** Repeat the package, launcher and cold-start checks on the release HTTPS origin after deployment. The local app cannot verify a different origin. The chooser uses [Chrome’s installed app check](https://developer.chrome.com/docs/capabilities/get-installed-related-apps) for its own manifest. A missing or blocked API leaves the result unconfirmed. Check Android Settings → Apps manually and cancel any shortcut prompt.

## Permissions and passenger actions

| Area | Evidence |
|---|---|
| Startup | The optimized APK launched from its declared activity with fine and coarse location and notifications ungranted. No first-run prompts. All five final APKs passed the [merged manifest check](tools/check_android_manifest.py). No background location, file storage, broad app queries or exact alarm permissions. |
| Nearby | After [denying location](screenshots/1.2.0-local/mobile/location-denied.png), a manual map pin returned [134 stops within 3 km](screenshots/1.2.0-local/mobile/manual-result.png). A separate simulated Sealdah fix verified opt-in, shared readings and clearing on opt-out. Chrome also passed permission revocation, restart and opt-out checks. |
| Notifications | Android prompted only after the Settings action. [Denying](screenshots/1.2.0-local/mobile/notification-denied.png) left planning available. With a grant, an accelerated WorkManager run opened SQLite, refreshed a plan and posted a card. Actual overnight delivery on a phone remains open. The web version uses manual refresh. |
| External links | The launcher, text processing and two passenger app queries are present. Chrome handled the native web link. Android resolved the NTES site, Play Store listing, Maps and OpenStreetMap intents. Direct launches of installed NTES and Yatri Sathi apps remain untested. Browser tests intercepted NTES and train data, including clipboard success and denial. |

## Verification and release risks

- Flutter analysis passed, with 319 Flutter tests and 52 Python tests passing. The public timetable and place probe covered 355 stations and 1,384 scheduled runs on 27 December. Train and vehicle edge cases used simulations.
- Six Android integration cases passed. Journeys included Alipore Zoo to Dum Dum via Sealdah, Sealdah to Barrackpore, Howrah to Bandel and Sealdah to Baruipur. Checks included a break, saving and reading back the route, overnight dates, conflicting platforms and stale vehicle reports.
- Both web sizes passed planning, a stopover and persistence. The optimized browser build also reopened a saved trip offline, retained it through an HTTP 503 and refreshed after recovery. Guide tests covered 200% text, landscape, Back, skipping, replay and both route choices.
- All six integration checks passed on the unlocked Xiaomi, including first run, backward navigation, replay, selection of both sample trains, manual journey progress and the public timetable. The temporary test package was removed and the original plugged-in stay-awake setting restored to 0. The phone retains a cached preview from before the last map centering adjustment. The final centering and browser error handling checks used desktop Chrome.
- The local APK and bundle built as 1.2.0 (10200) with the debug key. Signature checks ran locally. The bundle verifier also reported self-signing and JAR stream warnings. Use the production signing workflow and verify update continuity before distribution. Build logs also flag missing font coverage and future WorkManager Kotlin compatibility.
- [Release requirements](RELEASE_READINESS.md) still include approval and an authorized, verified real-time feed. See [how to rerun the tests](app/README.md). No tag, push or deployment was performed.

## Local test files

The optimized Android previews under `app/build/phone/` use the separate `.devicetest` package and a debug signature. The ARM64 preview is 23.8 MB and the ARMv7 preview is 21.9 MB. These are APK file sizes before installation. The per-processor builds passed signature and manifest checks. The phone integration tests used the isolated debug build. Avoid installing the universal rider-package build over an existing installation.

The web ZIP contains the `kal-route/` directory for a site served under that path. It needs an HTTPS or loopback server. Verify the local files by running `shasum -a 256 -c build/phone/SHA256SUMS.txt` from `app/`. Rebuilding or cleaning Flutter can replace the files.
