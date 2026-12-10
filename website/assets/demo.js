// Scripted illustrations only: this is not a second implementation of SI's engine.
(() => {
    const motionPreference = window.matchMedia('(prefers-reduced-motion: reduce)');
    if ('IntersectionObserver' in window && !motionPreference.matches) {
        const reveals = new IntersectionObserver(entries => {
            for (const entry of entries) {
                if (!entry.isIntersecting) continue;
                entry.target.classList.add('is-revealed');
                reveals.unobserve(entry.target);
            }
        }, { threshold: 0.15 });
        document.querySelectorAll('.offline-top, .privacy-points, .idea-heading').forEach(element => reveals.observe(element));
    }
    const demo = document.querySelector('[data-demo]');
    if (!demo) return;
    const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
    const narrowLayout = window.matchMedia('(max-width: 480px)');
    const buttons = [...demo.querySelectorAll('[data-scene]')];
    const composition = demo.querySelector('[data-composition]');
    const committed = demo.querySelector('[data-committed]');
    const candidates = demo.querySelector('[data-candidates]');
    const candidateGrid = demo.querySelector('[data-candidate-grid]');
    const templates = [...demo.querySelectorAll('[data-scene-candidates]')];
    const toggle = demo.querySelector('[data-toggle]');
    const status = demo.querySelector('[data-scene-status]');
    const keyHint = demo.querySelector('[data-key-hint]');
    const space = demo.querySelector('[data-space-key]');
    const scenes = [
        { input: 'shi', result: null, duration: 6200, key: 'space' },
        { input: 'woxiangyaodeploy', result: '我想要deploy', duration: 6800, key: 'space' },
        { input: 'SI_build42', result: 'SI_build42', duration: 5800, key: 'return' },
    ];
    let scene = 0;
    let elapsed = 0;
    let playing = !reducedMotion.matches;
    let lastTime = null;
    let frame = null;
    let onScreen = true;
    let candidateLayout = '';

    function renderCandidates(expanded) {
        const columns = scene === 0 ? (narrowLayout.matches ? 3 : 6) : scene === 1 && !narrowLayout.matches ? 2 : 1;
        const layout = `${scene}:${columns}:${expanded}`;
        if (candidateLayout === layout) return;
        candidateLayout = layout;
        candidates.style.setProperty('--candidate-columns', columns);
        candidates.dataset.expanded = String(expanded);
        [...candidateGrid.querySelectorAll('[data-candidate]')].forEach((candidate, index) => {
            candidate.querySelector('[data-candidate-number]').textContent = String(index % columns + 1);
            candidate.dataset.keyboardRow = String(index < columns);
            candidate.hidden = !expanded && index >= columns;
        });
    }

    function updateControl() {
        const label = playing ? demo.dataset.pauseLabel : demo.dataset.playLabel;
        toggle.setAttribute('aria-label', label);
        demo.querySelector('[data-toggle-label]').textContent = label;
        demo.querySelector('[data-toggle-icon]').textContent = playing ? 'Ⅱ' : '▷';
        demo.dataset.paused = String(!playing || !onScreen || document.hidden);
    }

    function render() {
        const current = scenes[scene];
        const typedAt = 400;
        const commitAt = Math.max(3400, typedAt + current.input.length * 130 + 1200);
        const isCommitted = current.result !== null && elapsed >= commitAt;
        const length = Math.max(0, Math.min(current.input.length, Math.floor((elapsed - typedAt) / 130) + 1));
        const expanding = scene < 2 && elapsed >= 2800;
        renderCandidates(expanding);
        composition.textContent = isCommitted ? '' : current.input.slice(0, length);
        committed.textContent = isCommitted ? current.result : '';
        candidates.hidden = length < current.input.length || isCommitted;
        space.classList.toggle('is-pressed', isCommitted && elapsed < commitAt + 350);
        space.hidden = isCommitted && elapsed >= commitAt + 350;
        const showExpansionKey = scene < 2 && !expanding;
        space.textContent = showExpansionKey ? '↓' : current.key;
        keyHint.textContent = isCommitted ? demo.dataset.resultHint : showExpansionKey ? demo.dataset.expandHint : current.key === 'return' ? demo.dataset.literalHint : demo.dataset.keyHint;
        demo.dataset.committed = String(isCommitted);
        buttons[scene].style.setProperty('--progress', String(Math.min(1, elapsed / current.duration)));
    }

    function selectScene(index, announce = false) {
        scene = index;
        demo.dataset.scene = String(index);
        candidateGrid.replaceChildren(templates[index].content.cloneNode(true));
        candidateLayout = '';
        buttons.forEach((button, i) => {
            button.setAttribute('aria-pressed', String(i === index));
            button.style.setProperty('--progress', '0');
        });
        if (announce) {
            const button = buttons[index];
            status.textContent = `${button.querySelector('[data-scene-title]').textContent}. ${button.querySelector('[data-scene-description]').textContent}`;
        }
        render();
    }

    function stopFrame() {
        if (frame !== null) cancelAnimationFrame(frame);
        frame = null;
        lastTime = null;
    }

    function schedule() {
        stopFrame();
        updateControl();
        if (playing && onScreen && !document.hidden) frame = requestAnimationFrame(tick);
    }

    function tick(time) {
        if (lastTime !== null) elapsed += time - lastTime;
        lastTime = time;
        if (elapsed >= scenes[scene].duration) {
            elapsed = 0;
            selectScene((scene + 1) % scenes.length);
        }
        render();
        if (playing && onScreen && !document.hidden) frame = requestAnimationFrame(tick);
    }

    toggle.addEventListener('click', () => {
        playing = !playing;
        schedule();
    });
    demo.querySelector('[data-replay]').addEventListener('click', () => {
        elapsed = 0;
        selectScene(0, true);
        playing = true;
        schedule();
    });
    buttons.forEach((button, index) => {
        button.disabled = false;
        button.addEventListener('click', () => {
            // Manual steps stay still so visitors can read at their own pace.
            playing = false;
            elapsed = Math.max(2800, 400 + scenes[index].input.length * 130);
            selectScene(index, true);
            schedule();
        });
    });
    reducedMotion.addEventListener('change', () => {
        playing = !reducedMotion.matches;
        elapsed = reducedMotion.matches ? 2800 : 0;
        render();
        schedule();
    });
    document.addEventListener('visibilitychange', schedule);
    narrowLayout.addEventListener('change', render);
    if ('IntersectionObserver' in window) {
        new IntersectionObserver(entries => {
            onScreen = entries[0].isIntersecting;
            schedule();
        }, { threshold: 0 }).observe(demo);
    }
    demo.querySelector('[data-playback]').hidden = false;
    elapsed = reducedMotion.matches ? 2800 : 0;
    selectScene(0);
    schedule();
})();
