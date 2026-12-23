# Peel feature requests

## In 1.3.0 testing

- **F1. Delete a pack** keeps its stickers by default. Deleting the stickers too
  is an explicit choice. Both actions support Undo.
- **F2. Sticker lifecycle with WhatsApp (B3)** adds re-send, move, multi-select
  and pack status. Android rechecks on open and resume. iPhone shows what
  was sent and which changes are local.
- **F3. Edit a sticker** keeps its position and membership, or saves a separate
  copy. Older stickers have sound editing. Video edits use the original saved
  square clip.
- **F4. Rename a pack** preserves the pack identifier. On iPhone, sending
  the updated pack adds another copy.
- **F7. Recover an edit (UX-07)** offers the latest unfinished draft on restart.

See the [phone checks](../testing/v1.3.0-ios.md) before moving these to Done.

## Open

### F5. Photos and videos in the same pack

WhatsApp requires each pack to be either all moving or all still, so the two
can't be mixed as they are. One idea is to turn a photo into a moving sticker
with a single frame, so it can join a video pack. That needs testing in
WhatsApp first.

### F6. Fewer taps to a sound sticker (UX-TAPS)

A sound sticker took 7 taps from a photo and 3 from a video with its own
sound, against the "one or two taps" promise (17 Dec test). This is a product
decision. Ideas: offer the sound step right after picking, and pick sensible
defaults.

### F8. Publish on the App Store and Google Play

The steps are in `docs/store/release.md`. The parts only you can do are the
developer accounts, screenshots and the store forms. Play also needs a closed
test with 12 testers for 14 days before Production opens. Before the store
builds, remove the encoder lab screen (`TODO(launch)` in
`lib/features/lab/encoder_lab_screen.dart`).

## Done

- **1.2.1:**
  - Trim like iPhone Photos: holding a handle zooms the filmstrip in on the
    chosen part, and letting go zooms back out.
  - Reliable pinch and drag to frame photos and videos, which users had asked
    for.
- **1.2.0:**
  - Stickers and Packs tabs in the library.
  - Filters.
  - Adding waiting stickers in one go.
  - Use the whole photo instead of the cut-out.
  - A sample sticker on a new phone.
