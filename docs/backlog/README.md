# Peel backlog

Peel [1.3.0 for Android](https://github.com/shamsu07/peel/releases/tag/v1.3.0)
shipped on 24 December 2026. iPhone testing continues. See the
[release notes](../releases/v1.3.0.md) and [device checklist](../testing/v1.3.0-ios.md).

| File | What's in it |
|---|---|
| [bugs.md](bugs.md) | Crashes, broken flows, layout and accessibility problems, by priority |
| [performance.md](performance.md) | Speed, memory and size, with the numbers from the 17 Dec test |
| [features.md](features.md) | Feature requests, product ideas and launch tasks |

## Where items come from

- **User reports and our own testing**, from 1.1.1 to 1.2.1. These have IDs
  like B1 or F1.
- **The 17 Dec 2026 app test of 1.1.0** (UX, visual, stability and
  performance). These keep their report IDs (UX-, VIS-, CRASH-, PERF-) so the
  evidence can be looked up. The summary is in
  `docs/testing/issues-2026-12-17.md`. The full reports, screenshots and logs
  are in `docs/testing/2026-12-17/` in the main checkout, which isn't in git.
- **The lifecycle and editing design** in `docs/spec/02-sticker-lifecycle.md`,
  also in the main checkout and not committed yet.

## Status words

| Status | Meaning |
|---|---|
| Open | Checked against the code on 18 Dec: still there. |
| Open, not rechecked | Reported on 1.1.0. The code wasn't looked at again. |
| Recheck | The screen or code was redone since it was reported, so it may be fixed. Try it before working on it. |
| Partly fixed | Part of it is done. The rest is spelled out. |
| In 1.3.0 testing | Included in the Android release. Device verification is still open. |
| Fixed in x.y.z | Shipped. |

## Release status

1. **1.2.2** fixed B1, B2 and CRASH-16. The Samsung playback check passed.
2. **1.2.3** shipped sound import and native media fixes. Measure memory
   after cut-out on a real Android phone during the next Android pass.
3. **1.3.0** covers index recovery, concurrent writes, sticker and pack
   changes (F1–F4, B3), drafts (F7), and library accessibility fixes.
   The published APK uses the same signing certificate as 1.2.3 and raises
   the version code from 10203 to 10300. The Samsung upgrade, WhatsApp
   handoff and memory checks remain open.
4. Keep lower-priority rechecks, performance measurements, mixed packs (F5),
   creation shortcuts (F6) and store publishing (F8) open.

## WhatsApp's limits (not ours to fix)

These decide what Peel can build. Check them again when WhatsApp changes its
sticker rules.

- **Packs:**
  - A pack is all moving or all still stickers, with 3 to 30 stickers.
  - Moving stickers are at most 10 s and 500 KB.
  - Each sticker can have one sound: Ogg Opus, at most 256 KB and 10 s. One
    bad sound makes WhatsApp refuse the whole pack.
  - Sounds need WhatsApp 2.26.48.10 on Android or 2.26.48.23 on iOS. Older
    versions add the pack without its sounds.
- **Sending one sticker:** WhatsApp refuses to take one sticker straight into
  a chat from Peel ("the calling package is not trusted"). A shared `.webp`
  arrives as a photo, not a sticker.
- **Updating packs:** WhatsApp on iOS can't update a pack it already has.
  Sending it again adds a copy.
- **Ruled out:** unofficial WhatsApp clients and linked-device automation
  (they risk a ban), and the old "finish it in WhatsApp's Create sticker"
  hand-off.
