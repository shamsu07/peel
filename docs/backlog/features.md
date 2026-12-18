# Peel feature requests

Pick these up one at a time. When one ships, move it to **Done** with the
version.

## Open

### F1. Delete a pack

There is no way to delete a pack today, only one sticker at a time. This is
part of the lifecycle design in `docs/spec/02-sticker-lifecycle.md` (main
checkout, not committed yet). It also fixes part of bug B3.

### F2. Sticker lifecycle with WhatsApp

Decide what happens on share, on delete in Peel, and on delete in WhatsApp.
Let a sticker that was removed from WhatsApp be added again. The design is in
`docs/spec/02-sticker-lifecycle.md`, and it fixes bug B3.

### F3. Edit a sticker

Let people tweak a sticker they already made: framing, trim, text and sound.
This is also covered in `docs/spec/02-sticker-lifecycle.md`.

### F4. Rename a pack

Requested by a user on 18 Dec 2026. Still to check: whether WhatsApp shows the
new name after the pack is sent again, on both Android and iPhone.

### F5. Photos and videos in the same pack

WhatsApp requires each pack to be either all moving or all still, so the two
can't be mixed as they are. One idea is to turn a photo into a moving sticker
with a single frame so it can join a video pack. That needs testing in
WhatsApp first.

### F6. Check for updates sooner (Android, website APK)

This turned out to be a bug and is now tracked as B2 in `bugs.md`.

## Done

- **1.2.1:**
  - Trim like iPhone Photos: holding a handle zooms the filmstrip in on the
    chosen part, and letting go zooms back out.
  - Reliable pinch and drag to frame photos and videos, which users had
    complained about.
