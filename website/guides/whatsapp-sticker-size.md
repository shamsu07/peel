---
title: WhatsApp sticker size and format rules
seo_title: WhatsApp Sticker Size, Format and Pack Rules (512×512 WebP)
description: The exact WhatsApp sticker requirements: 512 × 512 px WebP, 100 KB for still stickers, 500 KB and 10 seconds for animated ones, and 3 to 30 per pack.
link: WhatsApp sticker size and rules
order: 4
updated: 2026-12-03
---
# WhatsApp sticker size and format rules

WhatsApp turns down a whole sticker pack if even one file breaks a rule, sometimes by a single byte. Here are the rules, taken from [WhatsApp’s official sticker guidelines](https://github.com/WhatsApp/stickers).

## Still stickers

- **Size:** exactly 512 × 512 pixels.
- **Format:** WebP, with a transparent background.
- **File size:** under 100 KB.

## Animated stickers

- **Size:** exactly 512 × 512 pixels.
- **Format:** animated WebP.
- **File size:** under 500 KB.
- **Length:** up to 10 seconds.
- **Frames:** each frame shows for at least 8 milliseconds.
- **First frame:** must show the whole sticker, because WhatsApp stops on it after the animation loops.

## Sticker packs

- **3 to 30 stickers** in each pack.
- **Still or animated, never both.** A pack is all one kind.
- **Tray icon:** a 96 × 96 pixel PNG, under 50 KB.
- **Emoji:** each sticker is tagged with 1 to 3 emoji, which WhatsApp uses for search.

## Sticker size in practice

Most still stickers end up far below 100 KB, around 15 KB. Animated stickers are the hard part: a few seconds of video at 512 × 512 easily goes over 500 KB, so the length, frame rate and quality have to be traded off against each other. Shorter clips look sharper.

## Let Peel handle it

[Peel](/) sizes, compresses and checks every sticker before WhatsApp sees it, and leaves a safety margin under each limit. It fills small packs up to 3 stickers, keeps still and moving stickers in separate packs, and makes the tray icon for you. To get started, see [how to make your own WhatsApp stickers](/how-to-make-whatsapp-stickers).
