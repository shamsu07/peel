// Run with node design/readme/banner.mjs after changing the website artwork.
// GitHub displays SVGs as images, so package their dependencies inline.
import { readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const here = fileURLToPath(new URL('.', import.meta.url));
const site = join(here, '../../website/public');
const index = await readFile(join(site, 'index.html'), 'utf8');
const wordmark = index.match(/<img src="(\/assets\/img\/wordmark\.[\da-f]+\.svg)"/)?.[1];
const drawing = index.match(/<svg class="art"[^>]*>([\s\S]*?)<\/svg>/)?.[1];
if (!drawing || !wordmark) throw new Error('Cannot find the welcome sticker or wordmark');

async function embed(asset, type) {
  return `data:image/${type};base64,${await readFile(join(site, asset), 'base64')}`;
}

const logo = await embed(wordmark, 'svg+xml');
let face = drawing.replace(/^ *<image [^>]*display="none"[^>]*\/>\n/gm, '');
for (const [, path] of face.matchAll(/href="(\/assets\/img\/[^"]+\.webp)"/g)) {
  face = face.replace(path, await embed(path, 'webp'));
}

for (const [mode, paper, ink] of [
  ['light', '#f1eee9', '#111113'],
  ['dark', '#17171c', '#f4f2ee'],
]) {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 456" width="1280" height="456" role="img" aria-label="Peel">
  <rect width="1280" height="456" rx="52" fill="${paper}"/>
  <image x="62" y="46" width="630" height="347" href="${logo}"/>
  <g transform="translate(675 24) scale(1.66)" color="${ink}" fill="none">${face}</g>
</svg>
`;
  await writeFile(join(here, `banner-${mode}.svg`), svg);
}

// GitHub does not accept CSS on README images. Frame the unmodified Flutter
// renders here so their corners and shadows look the same in both themes.
for (const mode of ['light', 'dark']) {
  const dark = mode === 'dark';
  const panels = [];
  for (const [i, name, lightTint, darkTint] of [
    [0, 'library', '#ffe896', '#473b28'],
    [1, 'text', '#e2d6ff', '#37314e'],
    [2, 'packs', '#d5efce', '#243f36'],
  ]) {
    const src = await embed(`screens/${name}${dark ? '-dark' : ''}.png`, 'png');
    panels.push(`  <g transform="translate(${i * 472} 0)">
    <rect width="448" height="900" rx="48" fill="${dark ? darkTint : lightTint}"/>
    <g transform="translate(44 50)">
      <rect x="-8" y="-8" width="376" height="816" rx="50" fill="#18181c" filter="url(#shadow)"/>
      <image width="360" height="800" clip-path="url(#screen)" href="${src}"/>
      <circle cx="180" cy="21" r="5" fill="#111113"/>
    </g>
  </g>`);
  }
  await writeFile(join(here, `screens-${mode}.svg`), `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1392 900" width="1392" height="900" role="img" aria-label="Peel library, text editor and packs">
  <defs>
    <clipPath id="screen"><rect width="360" height="800" rx="42"/></clipPath>
    <filter id="shadow" x="-15%" y="-10%" width="130%" height="125%">
      <feDropShadow dx="0" dy="12" stdDeviation="12" flood-color="#181413" flood-opacity=".2"/>
    </filter>
  </defs>
${panels.join('\n')}
</svg>
`);
}
