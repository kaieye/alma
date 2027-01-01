#!/usr/bin/env node
/**
 * Drive the Alma HarmonyOS build on a connected device or emulator, by the
 * text a control shows rather than by a guessed coordinate.
 *
 * A fixed tap lands on whatever is at that pixel on the *current* screen; the
 * app restores whichever page it was left on, so a scripted walkthrough that
 * taps coordinates drifts onto the wrong page and proves nothing. This finds
 * the control's own bounds from the accessibility tree first, then taps its
 * centre.
 *
 * Usage (run from harmony-native/):
 *   node scripts/ui-drive.mjs shot out.jpeg          screenshot to a local file
 *   node scripts/ui-drive.mjs tap 'Terminal'         tap the centre of that text
 *   node scripts/ui-drive.mjs tap 'Terminal' 2       tap the 2nd match
 *   node scripts/ui-drive.mjs wait 'Terminal'        wait until it is on screen
 *   node scripts/ui-drive.mjs text                   print every visible text
 *   node scripts/ui-drive.mjs raw '<text>'           tap by accessibility id
 *   node scripts/ui-drive.mjs keys 'KEYCODE_BACK'    send a key event
 *
 * A device is picked the same way `device-run.mjs` picks one: the first listed
 * target that answers, preferring a phone over a stale emulator port.
 */
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';

const DEVECO = '/Applications/DevEco-Studio.app/Contents';
const HDC = `${DEVECO}/sdk/default/openharmony/toolchains/hdc`;

function hdc(...args) {
    return execFileSync(HDC, args, { encoding: 'utf8', timeout: 30000 });
}

function target() {
    const pinned = process.env.ALMA_HDC_TARGET;
    if (pinned) {
        return pinned;
    }
    let list = [];
    try {
        list = hdc('list', 'targets').split('\n').map(l => l.trim())
            .filter(l => l.length > 0 && !l.startsWith('['));
    } catch {
        return '';
    }
    const usb = list.filter(t => !/^127\.0\.0\.1:/.test(t));
    for (const t of usb.concat(list)) {
        try {
            if (hdc('-t', t, 'shell', 'echo ok').includes('ok')) {
                return t;
            }
        } catch {
            // Not answering.
        }
    }
    return '';
}

const device = target();
if (device.length === 0) {
    console.error('no reachable device (set ALMA_HDC_TARGET to pin one)');
    process.exit(1);
}

/** The accessibility tree, parsed. */
function snapshot() {
    const path = `${tmpdir()}/alma-ui.json`;
    hdc('-t', device, 'shell', `uitest dumpLayout -p /data/local/tmp/alma-ui.json`);
        hdc('-t', device, 'file', 'recv', '/data/local/tmp/alma-ui.json', path);
    return JSON.parse(readFileSync(path, 'utf8'));
}

/** Every node with text, in tree order: { text, bounds, centre }. */
function texts(tree) {
    const out = [];
    const walk = (n) => {
        const a = n.attributes || {};
        const t = (a.text || '').trim();
        const b = a.bounds || '';
        if (t.length > 0 && b.length > 0) {
            const m = b.match(/\[(\d+),(\d+)\]\[(\d+),(\d+)\]/);
            if (m) {
                const x1 = Number(m[1]), y1 = Number(m[2]), x2 = Number(m[3]), y2 = Number(m[4]);
                out.push({ text: t, bounds: b, x: Math.round((x1 + x2) / 2), y: Math.round((y1 + y2) / 2) });
            }
        }
        for (const c of n.children || []) {
            walk(c);
        }
    };
    walk(tree);
    return out;
}

const command = process.argv[2];

if (command === 'text') {
    for (const t of texts(snapshot())) {
        console.log(`${t.x},${t.y}  ${JSON.stringify(t.text.slice(0, 60))}`);
    }
    process.exit(0);
}

if (command === 'shot') {
    const out = process.argv[3] || `${tmpdir()}/alma-shot.jpeg`;
    hdc('-t', device, 'shell', 'snapshot_display -f /data/local/tmp/alma-shot.jpeg');
    hdc('-t', device, 'file', 'recv', '/data/local/tmp/alma-shot.jpeg', out);
    console.log(out);
    process.exit(0);
}

if (command === 'tap' || command === 'wait') {
    const wanted = process.argv[3];
    const which = Number(process.argv[4] || '1');
    if (!wanted) {
        console.error('usage: ui-drive.mjs tap|wait <text> [nth]');
        process.exit(2);
    }
    const deadline = Date.now() + (command === 'wait' ? 20000 : 2000);
    const tryOnce = () => {
        const matches = texts(snapshot()).filter(t => t.text.includes(wanted));
        return matches.length >= which ? matches[which - 1] : undefined;
    };
    let hit;
    while (Date.now() < deadline) {
        hit = tryOnce();
        if (hit !== undefined) {
            break;
        }
        execFileSync('/bin/sleep', ['0.4']);
    }
    if (hit === undefined) {
        console.error(`not found on screen: ${JSON.stringify(wanted)} (match ${which})`);
        process.exit(1);
    }
    if (command === 'tap') {
        hdc('-t', device, 'shell', `uitest uiInput click ${hit.x} ${hit.y}`);
        console.log(`tapped ${JSON.stringify(hit.text.slice(0, 40))} at ${hit.x},${hit.y}`);
    } else {
        console.log(`found ${JSON.stringify(hit.text.slice(0, 40))}`);
    }
    process.exit(0);
}

if (command === 'keys') {
    const key = process.argv[3];
    if (!key) {
        console.error('usage: ui-drive.mjs keys <KEYCODE>');
        process.exit(2);
    }
    hdc('-t', device, 'shell', `uitest uiInput keyEvent ${key}`);
    process.exit(0);
}

console.error('usage: ui-drive.mjs shot|tap|wait|text|keys ...');
process.exit(2);
