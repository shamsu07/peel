# Peel website

[peelsticker.fun](https://www.peelsticker.fun/) hosts the Android download,
sticker guides and privacy policy. The Android APK also checks
[`/version.json`](https://www.peelsticker.fun/version.json) for updates.

## Preview locally

Run these commands from the repository root. The static build uses Node.js
18.3 or newer and needs no npm packages.

```sh
node website/tool/build.mjs --offline
node --test website/tool/build.test.mjs
python3 -m http.server 4173 --bind 127.0.0.1 --directory website/public
```

Open [the home page](http://127.0.0.1:4173/). The Python server needs
`.html` on article URLs such as [privacy.html](http://127.0.0.1:4173/privacy.html).
Use a Vercel preview to test clean URLs, redirects and the custom 404 page.

## Make a change

| To change | Edit |
| --- | --- |
| Home page and FAQ | [public/index.html](public/index.html) |
| Sticker interaction, preview dialogs, QR and Android download flow | [public/peel.js](public/peel.js) |
| Shared typography, colours and layout | [public/peel.css](public/peel.css) |
| App previews | [public/screens/](public/screens/) |
| Guides | [guides/](guides/) · Copy an existing file, keep its metadata fields and set `updated` to the revision date. The filename becomes the URL. |
| Privacy policy | [docs/store/privacy-policy.md](../docs/store/privacy-policy.md) |
| Article templates and generated metadata | [tool/build.mjs](tool/build.mjs) |
| Domain, public contact and release repository | [site.config.json](site.config.json) |

Rebuild after editing. The script updates the home page **in place** and
generates the guides, privacy page, 404 page, manifest, sitemap, crawler
files and update feed. Keep the shared head and guide markers, FAQ markup
and download data attributes intact. Review and commit generated changes
alongside their sources.

`--site` and `--contact` (or `SITE_URL` and `SUPPORT_EMAIL`) write back to
the config. With no support address, the privacy page directs general
questions to public GitHub issues and warns against sharing personal data.

### Refresh brand assets

Only run this when the fonts, stickers, icons, wordmark or QR code change.
The media tools require Node.js 20.9 or newer.

```sh
cd website/tool
npm ci
node media.mjs
node build.mjs --offline
```

[media.mjs](tool/media.mjs) replaces `public/assets/` with content-hashed
files and updates [the asset map](tool/assets.json). Keep screenshots in
`public/screens/` so a rebuild preserves them. After updating the logo,
home sticker or app previews, run `node design/readme/banner.mjs` from the
repository root to regenerate both themes of the GitHub README artwork.

## Deploy and release

Vercel builds pushes to `main` with `website` as the project root.
[vercel.json](vercel.json) runs `node tool/build.mjs`, serves `public/` and
redirects `/download/peel.apk` to the latest GitHub release.

The build reads the version from the release tag and the size from the
`peel.apk` asset. With `--offline`, or if GitHub is unavailable, it reuses
the checked-in version from `public/version.json` and size from the home
page. A local test build can safely be ahead of the public download.

To publish an APK, follow the [release guide](../docs/store/release.md).
A matching `vX.Y.Z` tag triggers the [release workflow](../.github/workflows/release.yml).
The download redirect follows the new release immediately. The page and
update feed refresh on the next deployment. Set `VERCEL_DEPLOY_HOOK` for
an automatic redeploy, or redeploy after publication. Run
`node website/tool/build.mjs` online and commit the refreshed files to
keep the offline fallback current.

### Signing

`website/tool/build_apk.sh --offline` creates a local arm64 test APK in
`website/public/download/peel.apk`. Git ignores it. Without
`app/android/key.properties`, the script warns and uses a debug key.
Use the same signing certificate as the installed APK for in-place updates.
**Uninstalling Peel deletes its local sticker library.**

## Check before shipping

- Try a narrow phone and a wide desktop in light and dark mode. Check the
  previews, keyboard focus, FAQ and reduced motion.
- Check Android download and install guidance, the in-app browser fallback
  and the desktop QR code. Confirm iPhone and iPad visitors see no APK.
- Open each guide, the privacy policy and a missing URL on Vercel. Check
  that fonts, images and links load.
- Compare the home page and `/version.json` with the latest published
  release. Follow `/download/peel.apk` and confirm it resolves to that APK.
