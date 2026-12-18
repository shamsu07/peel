# Peel bugs

Pick these up one at a time, top first. When one ships, move it to **Fixed**
with the version.

## Open

### B1. Video sticker is blank in WhatsApp (Android)

- **Reported:** 18 Dec 2026, by an early user on Android. The sticker used the
  video's own sound, and the framing was left as Peel set it.
- **What happens:** the sticker plays fine in Peel. In WhatsApp it shows only
  the white edge over the chat background, and the sound still plays. A 4 s
  version of the same clip showed blocky white holes on Peel's Ready screen but
  looked fine in WhatsApp.
- **Cause (found):** Peel's encoder (libwebp, a full frame every 9 to 17
  frames) writes most frames as partial updates. Some of them mark the
  unchanged blocks as transparent, so a player has to lay each frame over the
  one before. A player that doesn't shows holes or an empty sticker. Long clips
  get squeezed hardest (5 fps, quality 30), which leaves more of the picture
  transparent.
  - Reproduced with the user's video: 3 of 8 clips had such frames, up to 43%
    of the picture in one frame.
- **Fix (in progress):** make every frame a complete, stand-alone picture
  (`kmax = 1` in `app/lib/sticker_engine/webp_encoder.dart`). On all 8 test
  clips it kept the same quality level, and files grew 3 to 5%, all under
  WhatsApp's 500 KB limit.
- **Status:** fixed in the worktree, not committed. The new test
  `app/test/sticker_engine/stand_alone_frames_test.dart` fails on the old
  setting, and all 177 tests pass. On the Android phone (Samsung SM-A165F) as
  a local 1.2.1 build since 18 Dec.
- **Left to do:**
  - Make a long video sticker on the phone and check it in WhatsApp.
  - Stickers made before the fix stay broken and have to be made again.

### B2. Peel 1.1.1 on Android shows no Update option for 1.2.1

- **Phone:** Samsung SM-A165F, Peel 1.1.1 (10101), installed 18 Dec at 14:25.
- **What happens:** 1.2.1 is out, but Peel shows no Update chip.
- **Cause (found 18 Dec):** a saved "no update" answer hides new releases for
  up to 20 h.
  - Peel saves the answer from `version.json` and trusts it for 20 h
    (`_checkEvery` in `app/lib/core/updates.dart`), even when it says there is
    nothing new.
  - The phone downloaded the 1.1.1 website APK at 13:42 and checked while the
    site still said 1.1.1. The site moved to 1.2.0 at 14:45 and to 1.2.1 at
    16:57, but Peel kept its 13:42 answer. The real 1.1.1 release APK,
    installed again at 20:25, still showed no chip, although the phone could
    reach the site.
  - 1.2.0 and 1.2.1 have the same code, so every website user sees a new
    release up to 20 h late.
- **Also found:** before that, the phone ran a local build that had no update
  check compiled in (built without `--dart-define=PEEL_UPDATES=website`). Such
  builds never offer updates, so local test builds must always pass that flag.
- **Fix:** in the worktree, not committed.
  - A saved answer is trusted for 1 h (`checkEvery`). After that Peel asks
    again, and it falls back to the saved answer, of any age, only when it
    can't reach the site.
  - A saved answer dated in the future counts as old.
  - Tests in `app/test/updates_test.dart` cover this phone's case, which fails
    under the old 20 h rule.
  - It reaches users only from the next release on. Phones on 1.1.1 to 1.2.1
    keep the 20 h rule, so they still get the chip within 20 h.
- **Status:** the phone now runs a local 1.2.1 build with the update check on,
  so it can't show the chip until a newer version exists.

### B3. Stickers and packs deleted in WhatsApp stay in Peel

- **What happens:**
  - Deleting a sticker or a pack in WhatsApp leaves it in Peel.
  - Peel can't delete a whole pack, only one sticker at a time.
  - A sticker deleted from WhatsApp can't be added to WhatsApp again from Peel.
- **Plan:** the lifecycle design in `docs/spec/02-sticker-lifecycle.md`. It is
  in the main checkout and not committed yet. Fixing this needs F1 and F2.

## Fixed

- **1.2.1:**
  - Pinch and drag to frame a photo or video often did nothing unless the
    fingers were placed just right.
  - An extra bar appeared over the video editor when the trim was shorter than
    about 6.4 s (Android).
  - The trimmer's inner corners didn't match the rounded filmstrip, leaving a
    gap.
  - Holding one trim handle while the other sat at the very end pushed the
    handle off screen.
- **1.2.0:** the Library hid the first sticker at large text sizes.
