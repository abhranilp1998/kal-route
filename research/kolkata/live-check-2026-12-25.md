# Kolkata local train field check · 25 December 2026

**Release on hold.** A first comparison of two trains was followed by [checks across all 27 rail corridors](#corridor-checks-16121626). These are observations from the passenger services at the times below, all in IST. The pages change throughout the day. They do not provide archived evidence or prove which physical platform was used.

[Train data by Loko](https://loko.devh.in) · [Indian Railways NTES](https://enquiry.indianrail.gov.in/mntes/) · [CRIS description of NTES](https://www.cris.org.in/loadpage?page=proNTES)

## Initial check, 15:31–15:34

I selected each number in Kal Route’s local web build, checked the origin date, boarding and exit stations against the reviewed timetable (20261006), and requested **Check train**. I compared the results with **Spot Your Train** for 25 December and the public Loko journey pages. I used the passenger pages for intermediate calls. The app only requested its selected run. No scripts queried live rail services, and no passenger locations or raw responses were saved.

| Train | Kal Route with Loko | NTES | Other details in Loko’s passenger timeline |
|---|---|---|---|
| [31831](https://loko.devh.in/train/live/31831) · Sealdah to Krishnanagar City · 15:25–17:50 | At 15:32:22, the report timestamp was 15:32:17. Running, last station SDAH, no delay reported. The listed arrival repeated the timetable. No destination platform. | Updated 15:28. Departed SDAH on time at 15:25 from platform 4. Krishnanagar City 17:50, provisional platform 2. | Updated 15:32. Running on time, but the origin row showed 15:21 and no platform. Barrackpore arrival 16:01 versus 15:58 in NTES. |
| [37255](https://loko.devh.in/train/live/37255) · Howrah to Bandel · 15:00–16:05 | At about 15:33, the app rejected an old observation and displayed only the stale warning. | Updated 15:27. Left Uttarpara (UPA) at 15:26, eight minutes late. Howrah departure 15:00, platform 4. Bandel 16:05, provisional platform 3. | Updated 15:28. Left Konnagar (KOG), nine minutes late. At **the same stop** UPA, departure 15:27 versus 15:26. Origin row showed 15:18 without a platform. Bandel arrival 16:09. |

Comparing the headline delays at different stations would be misleading. For example, at UPA the schedule shows 15:18. The two reported UPA departures differ by one minute. The Bandel arrival forecasts differ by four minutes. Neither establishes actual arrival. Two other Howrah searches, 37257 and 38913, still showed “Yet to start” and were excluded.

| Train and station | Loko platform | NTES platform |
|---|---:|---:|
| 31831 · Dum Dum | 3 | 1* |
| 31831 · Sodpur | 1 | 3* |
| 31831 · Barrackpore | 1A | 1A* |
| 37255 · Liluah | 1 | 3 |
| 37255 · Uttarpara | 3 | 3 |
| 37255 · Bandel | 3 | 3* |

An asterisk denotes a provisional NTES listing. Check announcements and station displays even where the numbers agree. This is a small, selected sample. It cannot establish a network accuracy rate.

## Follow-up after the fix, 15:39–15:40

- **37255** showed Rishra (RIS) at 15:33:35 and ten minutes late then. NTES, updated at 15:33, still showed departure from Konnagar at 15:32, nine minutes late, platform 3. This matched the earlier Loko delay at Konnagar.
- **31831** was checked on the Sealdah–Barrackpore leg. The app showed Dum Dum (DDJ) at 15:37:44 and two minutes late then. NTES still showed departure from Kankurgachhi Road Junction at 15:31, updated at 15:33. It had no actual Dum Dum departure in that view. Barrackpore stayed at provisional 1A.
- Both app reports appeared under **Last known**. Neither supplied active predictions, platforms or map links. A later report at another stop cannot independently confirm a train-wide delay at the earlier stop.

## Same-stop comparison, 15:47

The [31831](https://loko.devh.in/train/live/31831) and [37255](https://loko.devh.in/train/live/37255) passenger timelines both displayed a 15:45 update. [NTES](https://enquiry.indianrail.gov.in/mntes/) displayed 15:39 for 31831 and 15:42 for 37255. The table uses departure rows at the **same station**, independent of the last station each source was showing. All times are IST.

| Train and stop | Scheduled departure | Loko time · delay · platform | NTES time · delay · platform |
|---|---|---|---|
| 31831 · Dum Dum | 15:37 | 15:39 · +2 min · 3 | 15:38 · +1 min · 1 |
| 37255 · Liluah | 15:09 | 15:20 · +11 min · 1 | 15:18 · +9 min · 3 |
| 37255 · Konnagar | 15:23 | 15:34 · +11 min · 3 | 15:32 · +9 min · 3 |
| 37255 · Rishra | 15:26 | 15:37 · +11 min · 3 | 15:36 · +10 min · 3 |
| 37255 · Serampore | 15:29 | 15:40 · +11 min · 3 | 15:40 · +11 min · 3 |

NTES showed the same Rishra delay as the earlier app report. Later, Loko’s public timeline showed eleven minutes there and also changed the earlier Konnagar row. Those values may incorporate estimates. Do not treat past rows as immutable observations or reconstruct a journey history from the current headline delay. This sample demonstrates provider access from the local browser. It cannot establish network-wide accuracy.

## Corridor checks, 16:12–16:26

I used **Spot Your Train** on [Indian Railways NTES](https://enquiry.indianrail.gov.in/mntes/) for 29 distinct numbers on 25 December. I matched these numbers to all 27 categories in the [timetable audit](corridors.md). Of these, 26 had a movement report, two showed no departure yet (33730 and 38721) and one was cancelled (37118). Some movement reports were already minutes old. This samples each category once or twice, without establishing current coverage of every branch or direction.

| Timetable group | Numbers checked in NTES |
|---|---|
| Circular and north–south through services | 30122, 30312, 33061 |
| Dankuni, Katwa–Sealdah, Barddhaman–Sealdah, Naihati–Bandel | 32239, 31112, 31152, 37543 |
| Hasnabad, Ranaghat–Bangaon, Sealdah–Bangaon | 33527, 33730, 33865 |
| Shantipur, Gede, Krishnanagar, Kalyani Simanta, Naihati main | 31527, 31922, 31831, 31331, 31429 |
| Budge Budge, Canning, Lakshmikantapur, Diamond Harbour, Baruipur short service | 34148, 34534, 34736, 34842, 34638 |
| Howrah via Katwa line, Tarakeswar, Belur Math, Barddhaman main and chord | 37919, 37342, 37118, 37837, 36833 |
| Amta, Haldia, Panskura and Kharagpur | 38916, 38056, 38433, 38721 |

### Nine in-app comparisons

For these numbers I also selected **Check train** in the local web build. [Train data by Loko](https://loko.devh.in). Each observation is a passenger check, independent of the [proposed NTES connector](ntes-access.md). No automated job collected train reports. The differences below are between snapshots, not measured errors against the actual train.

| Train | What the rider saw and what changed |
|---|---|
| 37118 · Belur Math | NTES initially selected 23 December. After explicitly selecting **25 December**, NTES and Loko both reported cancellation. The app suppressed forecasts and platforms. A current cancellation now stays visible on returning to the same day's results. |
| 31922 · Gede | Both listed Sealdah platform 1. NTES at 16:20 estimated 17:18, Loko at 16:22:14 estimated 17:23. The last reported delay of 37 minutes in Loko was distinct from its 23-minute arrival delay. |
| 36833 · Barddhaman chord | Both listed Barddhaman platform 2. NTES at 16:12 estimated 17:42, Loko at 16:13:04 estimated 17:46. The main-line service 37837 had no terminal platform in the passenger view. Never transfer a platform between services or from a preceding station. |
| 38721 · Kharagpur line | The timetable ends at Panskura but the train continues to Kharagpur. The original app rejected the run. The rebuilt app matched the covered leg through the 17:42 arrival and 17:43 departure. Both showed no start yet and Panskura platform 2. Loko lacked an origin platform. A passed boarding time now triggers an unconfirmed-departure warning. |
| 37919 · Katwa line | Verified the onward service through Mertala Phaleya. NTES placed arrival there at 16:49 with no platform in the displayed row. Loko estimated 16:56 and listed platform 2. That listing remains provisional. In the reverse direction, 31112 starts outside timetable coverage. The app directs riders to verify its original start date in NTES. |
| 38056 · Haldia | Both referred to Raghunathbari. The NTES departure delay was 14 minutes. The later Loko observation showed 21 minutes at that station and was already too old for a live estimate. The two fields need not describe the same event. |
| 37342, 33527, 33865 | The last reported stations differed. Loko showed Serampore, Beliaghata Road and Madhyamgram respectively. Only historical observations were available in the app. Comparing headline delay values as if they described the same stop would mislead riders. |

Several NTES requests produced a blank page. Reopening the official passenger search and selecting the number again recovered the checks. No blank result counted as an on-time train. The fallback and official figures were never combined into a single prediction.

## Changes to the planner

- Keep a live result for less than 90 seconds. Use the earliest relevant timestamp for expiration, while displaying the provider’s actual train timestamp. A future time identical to the timetable stays in the scheduled row. No general delay is added to future stops.
- For a matched running service, a last report can show the station, observation time and delay then for up to 15 minutes from observation. It has no map, platform, predictions, boarding flags or effect on trip selection. Only the on-demand Loko check supports this historical display.
- **Copy number & open NTES** opens the passenger page in a separate tab and copies only the five digits. Verify the start date in **Spot Your Train**. This build has no automated NTES access or background Loko requests. [Loko terms](https://loko.devh.in/terms)
- Keep Android and the intended web origin on the verification list. Sample both directions, busy and quiet periods, weekends and midnight crossings. Verify actual departures, platform changes and missed connections independently before making accuracy claims.
