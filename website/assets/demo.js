// Fixed examples only. The website never receives or converts visitor input.
(() => {
    const demo = document.querySelector('[data-demo]');
    if (!demo) return;
    const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
    const narrowLayout = window.matchMedia('(max-width: 560px)');
    const buttons = [...demo.querySelectorAll('[data-scene]')];
    const composition = demo.querySelector('[data-composition]');
    const committed = demo.querySelector('[data-committed]');
    const candidates = demo.querySelector('[data-candidates]');
    const candidateGrid = demo.querySelector('[data-candidate-grid]');
    const toggle = demo.querySelector('[data-toggle]');
    const status = demo.querySelector('[data-scene-status]');
    const keyHint = demo.querySelector('[data-key-hint]');
    const key = demo.querySelector('[data-space-key]');
    const keystrokes = demo.querySelector('[data-keystrokes]');

    // Reuse the static first example and move the same candidate nodes between scenes.
    const choices = [[...candidateGrid.children]];
    for (const template of demo.querySelectorAll('[data-scene-candidates]')) {
        choices.push([...template.content.children]);
    }
    const expandAt = 2800;
    const scenes = [
        { input: 'shi', result: '是', interval: 145, commitAt: 5100, duration: 7100, key: 'space' },
        { input: 'woxiangyaodeploy', result: '我想要deploy', interval: 105, commitAt: 4250, duration: 6000, key: 'space' },
        { input: 'SI_build42', result: 'SI_build42', interval: 130, commitAt: 4000, duration: 5750, key: 'return' },
    ];
    let scene = 0;
    let elapsed = reducedMotion.matches ? expandAt : 0;
    let playing = !reducedMotion.matches;
    let lastTime = null;
    let frame = null;
    let onScreen = true;
    let lastStep = '';

    function showKeys(labels) {
        keystrokes.hidden = !labels.length;
        if (!labels.length) {
            keystrokes.replaceChildren();
            return;
        }
        for (const label of labels.slice(keystrokes.children.length)) {
            const cap = document.createElement('kbd');
            cap.textContent = label;
            keystrokes.append(cap);
        }
    }

    function renderCandidates(expanded) {
        const columns = scene === 0 ? (narrowLayout.matches ? 3 : 6) : scene === 1 && !narrowLayout.matches ? 2 : 1;
        candidates.style.setProperty('--candidate-columns', columns);
        candidates.dataset.expanded = String(expanded);
        choices[scene].forEach((candidate, index) => {
            candidate.querySelector('[data-candidate-number]').textContent = String(index % columns + 1);
            candidate.dataset.keyboardRow = String(index < columns);
            candidate.hidden = !expanded && index >= columns;
        });
    }

    function render() {
        const current = scenes[scene];
        buttons[scene].style.setProperty('--progress', String(elapsed / current.duration));
        const length = Math.max(0, Math.min(current.input.length, Math.floor((elapsed - 330) / current.interval) + 1));
        const typing = length < current.input.length;
        const expand = scene < 2 && elapsed < expandAt;
        const actionAt = expand ? expandAt : current.commitAt;
        const pressed = !typing && elapsed >= actionAt - 175 && elapsed < actionAt;
        const done = elapsed >= current.commitAt;
        const exiting = elapsed >= current.duration - 280;
        // The progress line moves continuously. Update text only at actual keystrokes or actions.
        const step = [length, expand, pressed, done, exiting, narrowLayout.matches].join('/');
        if (step === lastStep) return;
        lastStep = step;
        demo.dataset.exiting = String(exiting);
        composition.textContent = done ? '' : current.input.slice(0, length);
        committed.textContent = done ? current.result : '';
        candidates.hidden = typing || done;
        if (!candidates.hidden) renderCandidates(scene < 2 && !expand);
        showKeys(done ? [...current.input, current.key] : typing ? [...composition.textContent] : []);
        key.hidden = done || typing;
        key.classList.toggle('is-pressed', pressed);
        key.textContent = expand ? '↓' : current.key;
        if (done) keyHint.textContent = demo.dataset.resultHint;
        else if (typing) keyHint.textContent = '';
        else if (expand) keyHint.textContent = demo.dataset.expandHint;
        else keyHint.textContent = current.key === 'return' ? demo.dataset.literalHint : demo.dataset.keyHint;
    }

    function selectScene(index, announce = false) {
        scene = index;
        lastStep = '';
        keystrokes.replaceChildren();
        demo.dataset.scene = String(index);
        candidateGrid.replaceChildren(...choices[index]);
        buttons.forEach((button, i) => {
            button.setAttribute('aria-pressed', String(i === index));
            button.style.setProperty('--progress', '0');
        });
        if (announce) {
            const button = buttons[index];
            status.textContent = button.querySelector('[data-scene-title]').textContent + ' ' + button.querySelector('[data-scene-description]').textContent;
        }
        render();
    }

    function schedule() {
        if (frame !== null) cancelAnimationFrame(frame);
        lastTime = null;
        const running = playing && onScreen && !document.hidden;
        toggle.setAttribute('aria-label', playing ? demo.dataset.pauseLabel : demo.dataset.playLabel);
        demo.dataset.playing = String(playing);
        demo.dataset.paused = String(!running);
        frame = running ? requestAnimationFrame(tick) : null;
    }

    function tick(time) {
        if (lastTime !== null) elapsed += time - lastTime;
        lastTime = time;
        if (elapsed >= scenes[scene].duration) {
            elapsed = 0;
            selectScene((scene + 1) % scenes.length);
        } else {
            render();
        }
        frame = requestAnimationFrame(tick);
    }

    toggle.addEventListener('click', () => {
        playing = !playing;
        schedule();
    });
    demo.querySelector('[data-replay]').addEventListener('click', () => {
        elapsed = 0;
        playing = true;
        selectScene(0, true);
        schedule();
    });
    buttons.forEach((button, index) => {
        button.disabled = false;
        button.addEventListener('click', () => {
            playing = false;
            elapsed = expandAt;
            selectScene(index, true);
            schedule();
        });
    });
    reducedMotion.addEventListener('change', () => {
        playing = !reducedMotion.matches;
        elapsed = playing ? 0 : expandAt;
        render();
        schedule();
    });
    document.addEventListener('visibilitychange', schedule);
    narrowLayout.addEventListener('change', render);
    if ('IntersectionObserver' in window) {
        new IntersectionObserver(entries => {
            onScreen = entries[0].isIntersecting;
            schedule();
        }).observe(demo);
        const reveals = new IntersectionObserver(entries => {
            for (const entry of entries) {
                if (!entry.isIntersecting) continue;
                entry.target.classList.add('is-revealed');
                reveals.unobserve(entry.target);
            }
        });
        document.querySelectorAll('.features article, .privacy-points article, .release-option').forEach(element => reveals.observe(element));
    }
    demo.querySelector('[data-playback]').hidden = false;
    selectScene(0);
    schedule();
})();
