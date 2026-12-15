(() => {
    const origin = 'https://downloads.caterm.com';
    const architectures = { arm64: 'Apple Silicon (arm64)', x86_64: 'Intel (x86_64)' };
    const cards = [...document.querySelectorAll('[data-release-architecture]')];
    const requests = new WeakMap();

    async function refresh(card) {
        const architecture = card.dataset.releaseArchitecture;
        if (!Object.hasOwn(architectures, architecture)) return;
        const request = {};
        requests.set(card, request);
        const status = card.querySelector('[data-release-status]');
        status.textContent = card.dataset.checkingLabel;
        status.hidden = false;
        try {
            const response = await fetch(`${origin}/si/channels/mac/stable-${architecture}.json`, {
                cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer',
                signal: AbortSignal.timeout(10000),
            });
            if (!response.ok) throw new Error('Release channel unavailable');
            const release = await response.json();
            if (release.platform !== 'macos' || release.architecture !== architecture
                || !/^\d+\.\d+\.\d+$/.test(release.version)) {
                throw new Error('Invalid release channel');
            }
            const image = `SI-${release.version}-${architecture}.dmg`;
            const assets = {};
            for (const [key, name] of Object.entries({ download: image, checksum: `${image}.sha256`, source: `SI-${release.version}-source.tar.gz` })) {
                const asset = release.assets?.[name];
                if (asset?.url !== `${origin}/si/releases/${release.version}/mac/${architecture}/${name}`
                    || !Number.isSafeInteger(asset.size) || asset.size <= 0 || !/^[a-f0-9]{64}$/.test(asset.sha256)) {
                    throw new Error('Invalid release asset');
                }
                assets[key] = asset;
            }
            const size = new Intl.NumberFormat(document.documentElement.lang, {
                minimumFractionDigits: 1, maximumFractionDigits: 1,
            }).format(assets.download.size / 1_000_000);
            if (requests.get(card) !== request) return;
            // Validate the complete set before replacing any version-specific links.
            for (const [key, asset] of Object.entries(assets)) {
                card.querySelector(`[data-release-${key}]`).href = asset.url;
            }
            card.querySelector('[data-release-details]').textContent = `v${release.version} · ${architectures[architecture]} · ${size} MB · DMG`;
            status.textContent = '';
            status.hidden = true;
        } catch {
            if (requests.get(card) !== request) return;
            status.textContent = card.dataset.failedLabel;
        }
    }

    const refreshAll = () => Promise.all(cards.map(refresh));
    refreshAll();
    // Back/forward navigation can restore the page without executing scripts again.
    window.addEventListener('pageshow', event => {
        if (event.persisted) refreshAll();
    });
})();
