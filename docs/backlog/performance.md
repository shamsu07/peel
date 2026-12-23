# Peel performance

From the 17 Dec 2026 performance test of 1.1.0: a release build on the
Android emulator (Android 15). The test stopped before writing its report; the
raw numbers are in `docs/testing/2026-12-17/performance/` in the main
checkout. The emulator draws on the Mac's processor, so frame times there
are worse than on a phone. Measure on a real phone before acting on any of
these.

## What was fine

- **Cold start:** about 125 ms to the first screen (`startup_release_probe`).
  The first start after installing, under load, took 2.8 s.
- **Building screens:** 0.4 to 0.6 ms per frame, everywhere.
- **The date scrubber:** no missed frames.
- **No growth over time:** opening and closing the sticker sheet, Ready, Sent
  and the video editor 10 times each.

## Open

| ID | Issue | Numbers | Idea | Priority |
|---|---|---|---|---|
| PERF-MEM | Memory jumps after the first photo cut-out and never comes back down. That could get Peel killed in the background on low-memory phones, losing the draft (UX-07). | 175 MB before, 520 to 585 MB after, in every later screen (`segment_normal`, `leak_peel_photo_editor`). | 1.2.3 closes the segmenter after cut-out. Measure memory before and after repeated cut-outs on a phone. | P1 |
| PERF-FIRSTCUT | The first cut-out after opening Peel is slow while ML Kit loads its model. | 2.2 to 2.6 s the first time, about 180 ms after that. Photo to editor: 2.3 s the first time, 0.3 s after. | Warm the segmenter while the photo picker is open. | P2 |
| PERF-SCROLL | Scrolling the library missed most frames on the emulator. Building is fast; drawing is the slow part. | Drawing 16.5 ms on average for a 16.7 ms budget; 450 to 540 of about 600 frames missed while scrolling and flinging 120 stickers. | Measure on a real phone first. The library was redone in 1.2.0, so measure that version. If it's slow there too, look at the sticker thumbnails' decode size and shadows. | P2 (if real) |
| PERF-VIDEO | Making a video sticker is slow and the Making screen stutters. | 11 to 18 s on the emulator. 178 to 534 missed frames while making (`heavy_video_sticker_*`). B1's fix adds about 5% to encoding. | Measure on a real phone. Ideas: encode at the final frame rate first instead of working down the quality steps, and keep the Making screen's animation light. | P3 |
| PERF-SAVE | Saving a photo sticker stutters, and the first save is slow. | 1.6 s from Save to Ready (3.8 s the first time); 81 to 91 missed frames. | 1.3.0 defers the sound video until export (UX-22). Remeasure on a phone. | P3 |
| PERF-SOUND | Turning a sound into Opus stutters the screen. | 56 to 101 missed frames for 3 s to 60 s sounds (`heavy_opus_*`). | Check that the encoding isn't on the UI thread. | P3 |
| PERF-APK | The arm64 APK also carries x86_64 and armeabi-v7a copies of `libdartjni.so`. | About 200 KB. | Exclude the other ABIs in Gradle packaging. | P3 |

## Measure next time

- The same set on a real mid-range Android phone (the Samsung SM-A165F) and on
  the iPhone. Nothing above has been measured on a phone yet.
- The size and encoding time of video stickers after B1's fix, on the phone.
