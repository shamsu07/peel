// Run from the repository root with node --test website/tool/build.test.mjs.
// Exercise the in-place builder against copies. Never touch the live feed.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { cp, mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const repo = fileURLToPath(new URL('../../', import.meta.url));
const read = (dir, name) => readFile(join(dir, name), 'utf8');

test('the website and app update feed follow the downloadable APK', async () => {
  const base = join(repo, 'website/build');
  await mkdir(base, { recursive: true });
  const root = await mkdtemp(join(base, 'test-'));
  const site = join(root, 'website');
  const pub = join(site, 'public');

  // Stub GitHub locally. A real release can be older than the local app.
  const build = (response, ...args) => execFileSync(process.execPath, [
    '--input-type=module', '-e',
    `globalThis.fetch = async () => (${response}); await import('./tool/build.mjs');`,
    '--', ...args,
  ], { cwd: site, env: { SITE_URL: '', SUPPORT_EMAIL: '' }, stdio: 'pipe' });

  try {
    for (const path of [
      'docs/store/privacy-policy.md', 'website/tool/build.mjs', 'website/tool/assets.json',
      'website/guides', 'website/public/index.html',
    ]) {
      await cp(join(repo, path), join(root, path), { recursive: true });
    }
    await writeFile(join(site, 'site.config.json'), JSON.stringify({
      siteUrl: 'https://peel.test', githubRepo: 'example/peel',
    }));
    await mkdir(join(root, 'app'));
    await writeFile(join(root, 'app/pubspec.yaml'), 'version: 9.9.9+99999\n');
    await mkdir(join(pub, 'download'));
    await writeFile(join(pub, 'download/peel.apk'), 'local test build');

    const release = { tag_name: 'v1.2.3', assets: [{ name: 'peel.apk', size: 12345678 }] };
    build(`{ ok: true, json: async () => (${JSON.stringify(release)}) }`);
    const home = await read(pub, 'index.html');
    const feed = await read(pub, 'version.json');
    assert.deepEqual(JSON.parse(feed), { version: '1.2.3', url: 'https://peel.test/download/peel.apk' });
    assert.match(home, /data-apk-version>1\.2\.3</);
    assert.match(home, /data-apk-size>12\.3 MB</);
    const graph = JSON.parse(home.match(/id="structured-data">([\s\S]*?)<\/script>/)[1])['@graph'];
    assert.equal(graph.find(x => x['@type'] === 'SoftwareApplication').softwareVersion, '1.2.3');
    const questions = graph.find(x => x['@type'] === 'FAQPage').mainEntity;
    assert.ok(questions.length > 0);
    for (const question of questions) {
      assert.doesNotMatch(question.acceptedAnswer.text, /[.!?][A-Z]/);
    }
    assert.equal(questions.length, home.match(/<summary>/g).length);
    assert.doesNotMatch(await read(pub, 'privacy.html'), /your support email/);

    // Network failure, a release without an APK, and offline mode must all
    // leave the release details untouched, even with a newer local build.
    for (const args of [
      ['Promise.reject(new Error("offline"))'],
      ['{ok: true, json: async () => ({assets: []})}'],
      ['process.exit(1)', '--offline'],
    ]) {
      build(...args);
      assert.equal(await read(pub, 'version.json'), feed);
      assert.equal(await read(pub, 'index.html'), home);
    }
    build('process.exit(1)', '--offline', '--contact', 'hello@peel.test');
    assert.match(await read(pub, 'privacy.html'), /href="mailto:hello@peel.test"/);
  } finally {
    await rm(root, { recursive: true, force: true });
  }
});
