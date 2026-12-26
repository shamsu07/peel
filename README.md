<p align="center">
  <a href="https://www.peelsticker.fun/">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="design/readme/banner-dark.svg">
      <img src="design/readme/banner-light.svg" width="100%" alt="Peel">
    </picture>
  </a>
</p>

<p align="center">
  <strong>Make WhatsApp stickers from your photos and videos.</strong><br>
  Cut out a face, add a caption or record a laugh. It all happens on your phone.
</p>

<p align="center">
  <a href="https://www.peelsticker.fun/download/peel.apk"><strong>Get Peel for Android</strong></a> ·
  <a href="https://www.peelsticker.fun/#guides">Guides</a> ·
  <a href="#build-it">Build it</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="design/readme/screens-dark.svg">
    <img width="100%" src="design/readme/screens-light.svg" alt="Peel’s sticker library, caption editor and pack folders">
  </picture>
</p>

The [latest Android release](https://github.com/shamsu07/peel/releases/latest) runs on 64-bit ARM phones with Android 7 or later.
Install updates over your existing app to keep your library. You can build the iPhone app from source.

## Make a sticker

1. Choose a photo, take one with the camera or trim a video to a loop. Keep the whole photo or lift the subject out of the background.
2. Add a caption or [a sound](https://www.peelsticker.fun/whatsapp-stickers-with-sound). Use a recording, an audio file or the sound from a video.
3. Tap **Save sticker** and **Add to WhatsApp**. Pick a pack or name a new one, then confirm in WhatsApp or WhatsApp Business.

You can also copy a sticker straight into a chat. Moving stickers copy as GIFs.

### Edit and organise

Open a sticker made in Peel 1.3.0 or later to change its framing, text or sound. **Save changes** keeps its place in the pack. **Save as a copy** keeps both versions. You can still change the sound on older stickers.

Move stickers between packs, rename a pack or delete it and keep the stickers. On Android, if WhatsApp still shows the old pack, open it in Peel and add it again. Confirm **Update** in WhatsApp. If you deleted the whole pack, remove its copy in WhatsApp separately.

### Privacy

Peel processes your media on the device. It keeps a local draft and the source files needed for edits. There are no accounts, ads or analytics. The [privacy policy](https://www.peelsticker.fun/privacy) covers storage, sharing and update checks.

## Build it

Use Flutter 3.50.1, the version pinned in [CI](.github/workflows/ci.yml). Android builds need SDK 36 and NDK 28. For iOS, use Xcode 26 or later on macOS.

```sh
cd app
flutter pub get
(cd packages/peel_native && flutter pub get)
flutter analyze
flutter test
flutter run
```

The first build compiles libwebp for your target. Android cut-outs use Google Play services, which downloads the model on first use. To enable the on-device test lab, run `flutter run --dart-define=PEEL_LAB=true`.

## Inside the project

| Code | What it does |
| --- | --- |
| [Flutter app](app/lib) | Riverpod manages state and go_router handles navigation. |
| [Sticker engine](app/lib/sticker_engine) | Encodes WebP through Dart FFI. A [native assets hook](app/hook) builds the bundled libwebp and [C shim](app/native). |
| [Native plugin](app/packages/peel_native) | Connects Dart to ML Kit and Media3 on Android, Vision and AVFoundation on iOS through Pigeon. |
| [WhatsApp integration](app/lib/whatsapp) | Exposes packs through a content provider on Android and the pasteboard on iOS. |
| [Website](website/README.md) | Builds the download page, guides, privacy policy and update feed. |

<details>
<summary><strong>Sound format and compatibility</strong></summary>

Each sticker can carry one Ogg Opus sound, up to 10 seconds and 256 KB. Peel supplies it through `sticker_sound_file_name` on Android and `sound_data` on iOS. Playback requires WhatsApp 2.26.48.10 or later on Android or 2.26.48.23 or later on iPhone.

</details>

## Contributing

Read the [contribution guide](CONTRIBUTING.md) before opening a pull request. Follow the [release guide](docs/store/release.md) for signing and distribution. Report vulnerabilities privately using [SECURITY.md](SECURITY.md).

## Licence

Peel uses the [MIT licence](LICENSE). It bundles [libwebp](app/third_party/libwebp/COPYING) under BSD terms and [fonts](app/assets/google_fonts) under the SIL Open Font Licence.

Peel is independent of WhatsApp and Meta. WhatsApp is a trademark of its owner.
