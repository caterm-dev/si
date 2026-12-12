#!/usr/bin/env node
// Exercise the real illustration script without a browser or third-party DOM library.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const script = await readFile(new URL('../website/assets/demo.js', import.meta.url), 'utf8');
function fixture(reduce = false, narrow = false) {
    class Element {
        dataset = {};
        attributes = {};
        listeners = {};
        textContent = '';
        hidden = false;
        disabled = true;
        style = { properties: {}, setProperty(key, value) { this.properties[key] = value; } };
        classList = { toggle() {}, add() {} };
        setAttribute(key, value) { this.attributes[key] = value; }
        addEventListener(event, handler) { this.listeners[event] = handler; }
        children = [];
        replaceChildren(...children) { this.children = children; }
        append(child) { this.children.push(child); }
        querySelector(selector) { return this.elements[selector]; }
        querySelectorAll(selector) { return this.elements[selector]; }
        click() { this.listeners.click(); }
    }
    const demo = new Element();
    const elements = Object.fromEntries(['[data-composition]', '[data-committed]', '[data-candidates]', '[data-candidate-grid]', '[data-toggle]', '[data-scene-status]', '[data-key-hint]', '[data-space-key]', '[data-replay]', '[data-playback]', '[data-keystrokes]'].map(key => [key, new Element()]));
    const buttons = Array.from({ length: 3 }, (_, index) => {
        const button = new Element();
        button.elements = { '[data-scene-title]': { textContent: `Scene ${index}` }, '[data-scene-description]': { textContent: 'Description' } };
        return button;
    });
    elements['[data-scene]'] = buttons;
    const choices = [12, 2, 1].map((length, scene) => Array.from({ length }, () => {
        const candidate = new Element();
        candidate.scene = scene;
        candidate.elements = { '[data-candidate-number]': new Element() };
        return candidate;
    }));
    elements['[data-candidate-grid]'].children = choices[0];
    elements['[data-scene-candidates]'] = choices.slice(1).map(children => ({ content: { children } }));
    demo.elements = elements;
    demo.dataset = { pauseLabel: 'Pause', playLabel: 'Play', keyHint: 'Space', literalHint: 'Return', resultHint: 'Committed', expandHint: 'Expand' };
    const documentListeners = {};
    const document = { hidden: false, createElement: () => new Element(), querySelector: () => demo, querySelectorAll: () => [], addEventListener: (event, handler) => { documentListeners[event] = handler; } };
    let motionListener;
    const motion = { matches: reduce, addEventListener: (_, handler) => { motionListener = handler; } };
    let layoutListener;
    const layout = { matches: narrow, addEventListener: (_, handler) => { layoutListener = handler; } };
    let frame;
    let clock = 0;
    const observers = [];
    class IntersectionObserver {
        constructor(callback) { this.callback = callback; observers.push(this); }
        observe(target) { this.target = target; }
        unobserve() {}
    }
    vm.runInNewContext(script, {
        window: { matchMedia: query => query.includes('reduced-motion') ? motion : layout, IntersectionObserver }, document, IntersectionObserver,
        requestAnimationFrame: handler => { frame = handler; return 1; }, cancelAnimationFrame: () => { frame = undefined; },
    });
    return {
        demo, elements, buttons, document,
        advance(milliseconds) { clock += milliseconds; const handler = frame; frame = undefined; handler?.(clock); },
        hasFrame: () => !!frame,
        setMotion(value) { motion.matches = value; motionListener(); },
        setNarrow(value) { layout.matches = value; layoutListener(); },
        setHidden(value) { document.hidden = value; documentListeners.visibilitychange(); },
        setVisible(value) { observers.find(observer => observer.target === demo).callback([{ isIntersecting: value }]); },
    };
}
const state = fixture();
assert.equal(state.hasFrame(), true);
for (const [index, input, result, key] of [[0, 'shi', '是', 'space'], [1, 'woxiangyaodeploy', '我想要deploy', 'space'], [2, 'SI_build42', 'SI_build42', 'return']]) {
    state.buttons[index].click();
    assert.equal(state.elements['[data-composition]'].textContent, input);
    assert.equal(state.elements['[data-candidates]'].hidden, false, 'Manual steps must show complete candidates');
    assert.equal(state.elements['[data-candidate-grid]'].children[0].scene, index);
    assert.equal(state.elements['[data-space-key]'].textContent, key);
    assert.equal(state.hasFrame(), false, 'Manual steps stay still');
    assert.equal(state.buttons[index].attributes['aria-pressed'], 'true');
    state.elements['[data-toggle]'].click();
    state.advance(0);
    state.advance(2400);
    assert.equal(state.elements['[data-committed]'].textContent, result);
    assert.equal(state.elements['[data-candidates]'].hidden, true);
    assert.deepEqual(state.elements['[data-keystrokes]'].children.map(cap => cap.textContent), [...input, key]);
}
state.setHidden(true);
assert.equal(state.hasFrame(), false);
state.setHidden(false);
assert.equal(state.hasFrame(), true);
state.setVisible(false);
assert.equal(state.hasFrame(), false);
state.setVisible(true);
state.elements['[data-replay]'].click();
assert.equal(state.demo.dataset.scene, '0');
assert.equal(state.elements['[data-committed]'].textContent, '');
state.setMotion(true);
assert.equal(state.hasFrame(), false);
assert.equal(state.elements['[data-composition]'].textContent, 'shi');
const reduced = fixture(true);
assert.equal(reduced.hasFrame(), false);
assert.equal(reduced.elements['[data-composition]'].textContent, 'shi');
assert.equal(reduced.elements['[data-candidates]'].hidden, false);
reduced.buttons[1].click();
assert.equal(reduced.elements['[data-composition]'].textContent, 'woxiangyaodeploy');
reduced.elements['[data-toggle]'].click();
assert.equal(reduced.hasFrame(), true, 'Explicit playback remains available with reduced motion');

const strip = fixture();
strip.advance(0);
strip.advance(510);
assert.equal(strip.elements['[data-composition]'].textContent, 'sh');
assert.deepEqual(strip.elements['[data-keystrokes]'].children.map(cap => cap.textContent), ['s', 'h']);
strip.elements['[data-toggle]'].click();
strip.advance(3000);
assert.equal(strip.elements['[data-composition]'].textContent, 'sh');
strip.elements['[data-toggle]'].click();
strip.advance(0);
strip.advance(490);
assert.equal(strip.elements['[data-keystrokes]'].hidden, true);
const card = strip.elements['[data-candidates]'];
const choices = () => strip.elements['[data-candidate-grid]'].children;
assert.equal(card.dataset.expanded, 'false');
assert.equal(choices().filter(choice => !choice.hidden).length, 6);
assert.equal(strip.elements['[data-space-key]'].textContent, '↓');
strip.advance(1900);
assert.equal(card.dataset.expanded, 'true');
assert.equal(choices().filter(choice => !choice.hidden).length, 12);
assert.deepEqual(choices().map(choice => choice.querySelector('[data-candidate-number]').textContent), ['1', '2', '3', '4', '5', '6', '1', '2', '3', '4', '5', '6']);
assert.equal(choices()[6].dataset.keyboardRow, 'false');
strip.setNarrow(true);
assert.equal(card.style.properties['--candidate-columns'], 3);
assert.deepEqual(choices().slice(0, 6).map(choice => choice.querySelector('[data-candidate-number]').textContent), ['1', '2', '3', '1', '2', '3']);
strip.buttons[1].click();
assert.equal(card.style.properties['--candidate-columns'], 1);
assert.deepEqual(choices().map(choice => choice.querySelector('[data-candidate-number]').textContent), ['1', '1']);
strip.buttons[2].click();
assert.equal(strip.elements['[data-space-key]'].textContent, 'return');
assert.equal(card.dataset.expanded, 'false');
const staticDemo = fixture(true, true);
assert.equal(staticDemo.elements['[data-candidates]'].dataset.expanded, 'true');
assert.equal(staticDemo.hasFrame(), false);
console.log('Verified compact/expanded candidate grids, responsive row numbering, three manual scenes, exact commits, pause/replay, reduced motion, and visibility suspension.');
