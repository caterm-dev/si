#!/usr/bin/env node
// Exercise the shipped download updater with synthetic channels and DOM fixtures.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const script = await readFile(new URL('../website/assets/releases.js', import.meta.url), 'utf8');
const origin = 'https://downloads.caterm.com';
function channel(architecture, version) {
    const image = `SI-${version}-${architecture}.dmg`;
    return { platform: 'macos', architecture, version, assets: Object.fromEntries(
        [image, `${image}.sha256`, `SI-${version}-source.tar.gz`].map(name => [name, {
            url: `${origin}/si/releases/${version}/mac/${architecture}/${name}`,
            size: 77_400_000, sha256: 'a'.repeat(64),
        }]),
    ) };
}

function fixture(fetchRelease, lang = 'en') {
    const cards = ['arm64', 'x86_64'].map(architecture => {
        const elements = Object.fromEntries(['details', 'status', 'download', 'checksum', 'source'].map(key =>
            [`[data-release-${key}]`, { textContent: 'saved release', href: `saved-${architecture}-${key}`, hidden: true }]));
        return {
            dataset: { releaseArchitecture: architecture, checkingLabel: 'Checking', failedLabel: 'Could not confirm latest' },
            querySelector: selector => elements[selector],
        };
    });
    const requests = [];
    const listeners = {};
    const context = vm.createContext({
        document: { querySelectorAll: () => cards, documentElement: { lang } },
        window: { addEventListener: (name, callback) => { listeners[name] = callback; } },
        Intl, AbortSignal,
        fetch: async (url, options) => {
            requests.push({ url, options });
            return fetchRelease(url, requests.length);
        },
    });
    vm.runInContext(script, context);
    const settle = () => new Promise(resolve => setImmediate(resolve));
    return { cards, requests, listeners, settle };
}
const response = release => ({ ok: true, json: async () => release });
const architectureFrom = url => url.endsWith('stable-arm64.json') ? 'arm64' : 'x86_64';

for (const lang of ['en', 'zh-CN']) {
    let version = '0.1.35';
    const page = fixture(url => response(channel(architectureFrom(url), architectureFrom(url) === 'arm64' ? version : '0.1.34')), lang);
    await page.settle();
    assert.equal(page.requests.length, 2);
    for (const { url, options } of page.requests) {
        assert.match(url, /^https:\/\/downloads\.caterm\.com\/si\/channels\/mac\/stable-(arm64|x86_64)\.json$/);
        assert.equal(options.cache, 'no-store');
        assert.equal(options.credentials, 'omit');
        assert.equal(options.referrerPolicy, 'no-referrer');
        assert.ok(options.signal instanceof AbortSignal);
    }
    for (const card of page.cards) {
        const architecture = card.dataset.releaseArchitecture;
        const expectedVersion = architecture === 'arm64' ? '0.1.35' : '0.1.34';
        assert.match(card.querySelector('[data-release-details]').textContent, new RegExp(`^v${expectedVersion.replaceAll('.', '\\.')} · .*77\\.4 MB · DMG$`));
        for (const key of ['download', 'checksum', 'source']) {
            assert.ok(card.querySelector(`[data-release-${key}]`).href.includes(`/releases/${expectedVersion}/mac/${architecture}/`));
        }
        assert.equal(card.querySelector('[data-release-status]').hidden, true);
    }
    page.listeners.pageshow({ persisted: false });
    assert.equal(page.requests.length, 2);
    version = '0.1.36';
    page.listeners.pageshow({ persisted: true });
    await page.settle();
    assert.equal(page.requests.length, 4);
    assert.match(page.cards[0].querySelector('[data-release-details]').textContent, /^v0\.1\.36/);
}

const invalid = [
    release => { release.architecture = 'universal'; },
    release => { release.platform = 'windows'; },
    release => { release.version = '<script>'; },
    release => { delete release.assets['SI-0.1.35-source.tar.gz']; },
    release => { release.assets['SI-0.1.35-arm64.dmg'].url = `${origin}/si/releases/0.1.35/mac/x86_64/SI-0.1.35-arm64.dmg`; },
    release => { release.assets['SI-0.1.35-arm64.dmg'].url = 'https://untrusted.invalid/SI.dmg'; },
    release => { release.assets['SI-0.1.35-arm64.dmg'].size = 0; },
    release => { release.assets['SI-0.1.35-arm64.dmg'].sha256 = 'invalid'; },
];
for (const mutate of invalid) {
    const release = channel('arm64', '0.1.35');
    mutate(release);
    const page = fixture(url => response(architectureFrom(url) === 'arm64' ? release : channel('x86_64', '0.1.34')));
    await page.settle();
    const [arm, intel] = page.cards;
    assert.equal(arm.querySelector('[data-release-details]').textContent, 'saved release');
    for (const key of ['download', 'checksum', 'source']) {
        assert.equal(arm.querySelector(`[data-release-${key}]`).href, `saved-arm64-${key}`);
    }
    assert.equal(arm.querySelector('[data-release-status]').textContent, 'Could not confirm latest');
    assert.equal(arm.querySelector('[data-release-status]').hidden, false);
    assert.match(intel.querySelector('[data-release-details]').textContent, /^v0\.1\.34/);
}

for (const fail of [() => { throw new Error('offline'); }, () => ({ ok: false }), () => ({ ok: true, json: async () => { throw new Error('bad JSON'); } })]) {
    const page = fixture(fail);
    await page.settle();
    assert.equal(page.cards[0].querySelector('[data-release-download]').href, 'saved-arm64-download');
    assert.equal(page.cards[0].querySelector('[data-release-status]').textContent, 'Could not confirm latest');
}

// A slower request from before a history restore must not overwrite fresher results.
let completeOld;
const old = new Promise(resolve => { completeOld = resolve; });
const page = fixture((url, count) => count <= 2 ? old : response(channel(architectureFrom(url), '0.1.36')));
page.listeners.pageshow({ persisted: true });
await page.settle();
completeOld(response(channel('arm64', '0.1.35')));
await page.settle();
for (const card of page.cards) assert.match(card.querySelector('[data-release-details]').textContent, /^v0\.1\.36/);

console.log('Verified live release refresh: both locales/architectures, history restore, fresh requests, atomic validation, stale responses, and failures.');
