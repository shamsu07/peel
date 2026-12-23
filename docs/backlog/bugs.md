# Peel bugs

Sorted by priority. The status words are explained in [README.md](README.md).
Performance problems are in [performance.md](performance.md).

| Priority | Meaning |
|---|---|
| P0 | Lost or hidden stickers. Fix next. |
| P1 | A crash, a stuck screen or a broken main flow. |
| P2 | Gets in the way, confuses, or fails accessibility. |
| P3 | Minor. |
| P4 | Polish. |

## Fixed in 1.2.2

### B1. Video sticker is blank in WhatsApp (Android)

- **Reported:** 18 Dec 2026, by an early user on Android. The sticker used the
  video's own sound, and the framing was left as Peel set it.
- **What happened:** the sticker played fine in Peel. In WhatsApp it showed
  only the white edge over the chat background, while the sound still played.
  A 4 s version of the same clip showed blocky white holes on Peel's Ready
  screen but looked fine in WhatsApp.
- **Cause:** Peel's encoder (libwebp, a full frame only every 9 to 17 frames)
  wrote most frames as partial updates. Some of them marked the unchanged
  blocks as transparent, so a player had to lay each frame over the one
  before. A player that doesn't shows holes or an empty sticker. Long clips
  get squeezed hardest (5 fps, quality 30), which leaves more of the picture
  transparent. Reproduced with the user's video: 3 of 8 clips had such frames,
  up to 43% of the picture in one frame.
- **Fix:** commit `e726e7e` makes every frame a complete picture of its own.
  - On all 8 test clips it kept the same quality level, and files grew 3 to
    5%, all under WhatsApp's 500 KB limit.
  - Test: `app/test/sticker_engine/stand_alone_frames_test.dart`, which fails
    on the old setting.
- **Verified:** a newly made near-10-second sticker with its original
  audio played correctly in WhatsApp on the Samsung SM-A165F.
- Stickers made before the fix stay broken and have to be made again.

### B2. Android doesn't offer a new version for up to 20 hours

- **Reported:** 18 Dec 2026. Peel 1.1.1 on Android showed no Update option
  for 1.2.0 or 1.2.1.
- **Cause:** Peel saved the answer from `version.json` and trusted it for 20 h,
  even when the answer was "nothing new".
  - The test phone downloaded the 1.1.1 website APK at 13:42 and checked while
    the site still said 1.1.1. The site moved to 1.2.0 at 14:45 and to 1.2.1 at
    16:57, but Peel kept its 13:42 answer.
  - The real 1.1.1 release APK, installed again at 20:25, still showed nothing,
    although the phone could reach the site.
- **Also found:** before that, the phone ran a local build with no update
  check compiled in (built without `--dart-define=PEEL_UPDATES=website`). Such
  builds never offer updates, so local test builds must always pass that flag.
- **Fix:** commit `0a56f61`.
  - A saved answer now counts for 1 h. After that Peel asks again, and it
    falls back to the saved answer, of any age, only when it can't reach the
    site.
  - A saved answer dated in the future counts as old.
  - Tests in `app/test/updates_test.dart` cover the phone's case.
- **Older installations:** phones on 1.1.1 to 1.2.1 keep the 20 h rule, so
  they see each new release within 20 h.

### CRASH-16. The "31st sticker" test timed out

The test was slow because making its 31 test stickers ran the full photo
quality search; the pack logic was never slow. Commit `2ff88b8` fixes it, and
the whole suite now runs in about 20 s.

## P0: lost or hidden stickers

| ID | Issue | Where | Fix | Status |
|---|---|---|---|---|
| CRASH-02 | A damaged `stickers.json` shows a blank page for about 39 s, then an empty first-run Home, as if every sticker were gone. Every save after that fails. | `library/library_store.dart` `load()` | Parse each record in its own try and skip the bad ones. If the whole file is unreadable, move it to `stickers.json.bad`, log it, and never write a fresh empty index over it. | In 1.3.0 testing. Damaged rows are isolated, indexes quarantined and backups or image pairs recovered. Unrecoverable data shows Try again without backoff. |
| CRASH-03 | Two library writes at once can lose stickers, bring deleted ones back or corrupt `stickers.json`, which then leads to CRASH-02. It happens for real when the 5 s delayed delete overlaps a save, `markSent` or `assignToPack`. Every write also uses the same `.tmp` file name. | `library_store.dart` `_save`, `pack_store.dart` `_save`, `sticker_detail_sheet.dart` | Run every `LibraryStore` and `PackStore` write through one async lock, and give each write its own temp file. | In 1.3.0 testing. Shared write queue, unique temp files, joint commit replay and concurrent mutation tests. |

## P1: crashes, stuck screens and broken main flows

| ID | Issue | Where | Fix | Status |
|---|---|---|---|---|
| CRASH-05 | After an error, "Add to WhatsApp" stayed busy for good, and a damaged `packs.json` isn't handled. | `whatsapp/pack_store.dart` `load()` | Load packs as tolerantly as CRASH-02. | In 1.3.0 testing. Pack index recovery and missing membership checks added. |
| CRASH-06 | A sound file without an extension can't be saved. The extension comes from the whole path, and Android paths contain `app.peel.peel`. | `create/maker.dart` `keepSound` | Take the extension from the file name only, falling back to `m4a`. | Fixed in 1.2.3. |
| CRASH-07 | Reading a video with an unknown or NaN duration crashes the app instead of failing (`Int64(duration.seconds * 1000)`). iOS, found in code review. | `PeelNativePlugin.swift` `videoInfo`, `extractAudio` | Check `duration.isNumeric` and `isFinite` first, and return a Pigeon error. | Fixed in 1.2.3. |
| UX-07 / CRASH-12 | An edit is thrown away without asking. | The editors | Keep the draft on disk so it survives. | In 1.3.0 testing. One private draft with resume and discard. |
| PERF-MEM | Memory jumps to about 520 MB after a cut-out and stays there. | `Segmenter.kt` | See [performance.md](performance.md). | Partly fixed in 1.2.3. Segmenter cleanup landed. Physical memory measurement pending. |

## P2: gets in the way, confuses or fails accessibility

| ID | Issue | Where | Status |
|---|---|---|---|
| B3 | Stickers and packs deleted in WhatsApp stay in Peel. Peel can't delete a whole pack, and a sticker removed from WhatsApp can't be added again. Reported 17 Dec 2026. | Library, packs | In 1.3.0 testing. Re-add, move and delete are available. iPhone records handoff only. |
| UX-22 | Saving a photo sticker with sound took about 9 s on the emulator with no progress shown. Fix: show progress, and make the sound video after saving. | Photo save | In 1.3.0 testing. Save progress and on-demand sound video. Remeasure on a phone. |
| UX-09 | The video editor's sound choice was hidden under the Save button. | `video_editor_screen.dart` | Recheck: the editor was reworked in 1.2.0 and 1.2.1. |
| UX-14 | "Saved to Photos." appears behind the sticker sheet, so it's invisible. | `export/sticker_actions.dart` | Recheck: the code moved in 1.2.0. |
| UX-27 | The date scrubber's label is one section behind what's on screen. Fix: base the label on the section at the top edge. | `library/date_scrubber.dart` | In 1.3.0 testing. Label follows the section at the top edge. |
| VIS-01 | The pack card cut off its "N stickers" line at larger text sizes. | Packs tab | In 1.3.0 testing. Covered at large text sizes. |
| VIS-05 | In dark mode the selected segment is darker than its track (1.18:1), so it looks pressed in rather than selected. Fix: a lighter, raised fill. | `core/widgets/peel_segmented.dart` | In 1.3.0 testing. Raised fill and contrast checks. |
| VIS-06 | The green "WhatsApp" title on the Sent screen was 1.71:1 on light paper. | Sent screen | Recheck: 1.2.0 added WhatsApp's teal `#008069`. |
| VIS-07 | "Open WhatsApp" was cut to "Open Whats…" on phones up to 412 wide, and "Save to Photos" to "Save to…" up to 393 wide. | Export buttons | Recheck |
| VIS-08 | The Home headline was clipped at 1.3x text. | Home | In 1.3.0 testing. Covered at 1.3× and 2×. |
| VIS-10 | The status row on the sticker sheet overflowed at larger text. | `sticker_detail_sheet.dart` | In 1.3.0 testing. Status wraps at large text sizes. |
| VIS-11 / VIS-12 | Low contrast: "Delete sticker" (4.23:1 light, 3.64:1 dark), the error red in dark mode (2.34:1), and the suggested pack name (2.26:1). | `theme.dart`, `pack_picker.dart` | In 1.3.0 testing. Contrast checks and stronger pack-name hint. |

## P3: minor

| ID | Issue | Where | Status |
|---|---|---|---|
| CRASH-08 | Undo-delete can be lost or reversed if the app dies within the 5 s window. | `sticker_detail_sheet.dart` | In 1.3.0 testing. Delete commits immediately. Undo is available while the snackbar remains open. Restart finishes cleanup. |
| CRASH-09 | The Ogg checker throws a `RangeError` on some truncated sounds. | `sticker_engine/sticker_sound.dart` | Fixed in 1.2.3. |
| CRASH-10 / UX-28 | "Today" and "Yesterday" are wrong after a clock change, and go stale over midnight. | `library_screen.dart` | In 1.3.0 testing. Calendar-day comparison, midnight refresh and resume refresh. |
| CRASH-11 | Unhandled errors go nowhere: there's no `FlutterError.onError` or `PlatformDispatcher.onError`. | `main.dart` | In 1.3.0 testing. Flutter and dispatcher errors use the local error log. |
| CRASH-13 | The Android sound encoder has no overall timeout and divides by `channels`. `getClient` sits outside the try. | `StickerSoundEncoder.kt`, `Segmenter.kt` | Fixed in 1.2.3. |
| CRASH-14 | An empty audio buffer can crash the iOS sound encoder (force unwrap). | `StickerSoundEncoder.swift` `readMono` | Fixed in 1.2.3. |
| UX-06 | The microphone warning stayed after access was given. | `sound_sheet.dart` | Recheck: the sheet now checks again when Peel comes back. |
| UX-11 | "Mute" means two different things on the video editor. | `video_editor_screen.dart` | Recheck |
| UX-12 | "Record again" appeared for a sound that wasn't recorded. | Photo and video editors | Record again depends on sound origin in both editors. Recheck on device. |
| UX-13 | The caption is cut at 40 characters, and its placeholder "who, me?" looks like real text. | `text_editor_screen.dart` | The counter and new hint are in place. Recheck with the keyboard open. |
| UX-16 | At 2x text, tool labels are cut off and the Send badge collides with text. | Tool tiles | Recheck: 1.2.0's large-text work. |
| UX-17 / UX-18 | Long videos left a trim window too small to handle, and the default sound lengths don't line up with the video limits. | Sound trimmer | Partly fixed in 1.2.1: holding a handle zooms the trimmer in. The default lengths are still open. |
| UX-19 / UX-20 | Tiny photos get no low-resolution warning. TalkBack reads the Settings sections as one block. | Photo editor, Settings | Open, not rechecked |
| VIS-14 to VIS-16 | The "Ready for WhatsApp" chip overflowed at 2x, the waiting sheet at 320 wide and 2x, and the chat mock on the Sent screen by 28 px. | `common.dart`, `pending_sheet.dart`, `sent_screen.dart` | Recheck: 1.2.0's large-text work. |
| VIS-17 to VIS-20 | Some colours ignore dark mode, the date rail's ticks differ only by opacity, type goes below the 13 px floor, and hard-coded values drift from the tokens. | `making_screen.dart`, `date_scrubber.dart`, others | Open, not rechecked |

## P4: polish

All open, not rechecked, unless noted.

| ID | Issue |
|---|---|
| UX-23 | The keyboard pushes the header off screen in Add text. |
| UX-24 | The Licences page is the stock Material page, with US spelling. |
| UX-25 | Sheet titles have small inconsistencies. |
| UX-26 | A new sound starts muted in the preview. |
| UX-29 | The scrubber rail covers the right-hand column of stickers. |
| VIS-21 | Some pastel pairs collapse for colour-blind users. Each also has an icon or label, so nothing relies on colour alone. |
| VIS-22 | In 1.3.0 testing. Pack colours use a stable hash of the pack identifier. |
| VIS-23 / VIS-24 | Faint boundaries and other small inconsistencies. |

## Fixed and released

- **1.2.1:**
  - Pinch and drag to frame a photo or video often did nothing unless the
    fingers were placed just right. This was a common complaint from users.
  - An extra bar appeared over the video editor when the trim was shorter than
    about 6.4 s (Android).
  - The trimmer's inner corners didn't match the rounded filmstrip.
  - Holding one trim handle while the other sat at the very end pushed the
    handle off screen.
  - UX-15: the trim handles were 22 pt to touch (now at least 48).
- **1.2.0:**
  - UX-02: long-pressing the PEEL logo opened an error page.
  - UX-03 / CRASH-04: a photo that couldn't be opened left "Peeling" stuck.
  - UX-05: no way to Settings after the microphone was refused.
  - UX-08: Peel asked for a pack name before checking WhatsApp was installed.
  - UX-10: one action had two names, "Add to WhatsApp" and "Send to WhatsApp".
  - UX-15: controls were smaller than 48 dp.
  - UX-21: "WhatsApp · Not installed" in Settings did nothing when tapped.
  - VIS-02, VIS-03, VIS-04: the Sent and No WhatsApp screens, and every
    sheet, didn't scroll at large text sizes.
  - VIS-09: the Update chip pushed Settings off screen. It now becomes an icon
    at large text sizes.
  - VIS-13: bold type was faked instead of using the real font weights.
  - The Library hid the first sticker at large text sizes.
- **1.1.1:**
  - CRASH-SAVE / UX-01: the first sound sticker on a new phone never saved.
  - CRASH-01 / UX-04: photo cut-outs never worked in the Android release APK.

## Still to check

- **1.3.0 lifecycle** on both platforms. See the [device checklist](../testing/v1.3.0-ios.md).
- **An upgrade from 1.0.1 on a real Android phone.** An upgrade from 1.1.1 to
  1.2.1 on the Samsung kept every sticker on 18 Dec.
- **The launch animation:** it hasn't run on a real Android phone, and on the
  iPhone the fix for its one 8.4 ms frame (just over the 120 Hz budget) hasn't
  been measured.
