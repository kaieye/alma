#!/usr/bin/env node
/**
 * Build, sign, install and launch the app on a connected HarmonyOS device, then
 * print the log lines that say whether the tunnel came up.
 *
 * Usage:
 *   node scripts/device-run.mjs            build + install + launch + logs
 *   node scripts/device-run.mjs --logs     only re-print the last log lines
 *
 * Requires: a connected device (`hdc list targets`), DevEco Studio installed at
 * the default path, and signing configured (`signing-config.mjs fix`).
 */
import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const DEVECO = '/Applications/DevEco-Studio.app/Contents';
const HDC = `${DEVECO}/sdk/default/openharmony/toolchains/hdc`;
const BUNDLE = 'me.yetone.alma.harmony';
const ABILITY = 'EntryAbility';
const PROJECT_ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');

function run(bin, args, opts = {}) {
    return execFileSync(bin, args, { encoding: 'utf8', ...opts });
}

function hdc(...args) {
    return run(HDC, args);
}

function devices() {
    try {
        return hdc('list', 'targets')
            .split('\n')
            .map(l => l.trim())
            .filter(l => l.length > 0 && !l.startsWith('['));
    } catch {
        return [];
    }
}

/**
 * Targets `hdc list targets` prints but cannot talk to. A stale emulator
 * entry (`127.0.0.1:5555` with nothing listening) stays in that list, and
 * picking it makes every later command fail with "need connect-key" —
 * which reads like a signing problem but is not one. A real phone on USB
 * answers, so it wins over the emulator whenever both are listed.
 *
 * `--target <id>` pins one explicitly.
 */
function usable(list) {
    const pinned = pinnedTarget();
    if (pinned.length > 0) {
        return pinned;
    }
    const usb = list.filter(t => !/^127\.0\.0\.1:/.test(t));
    const candidates = usb.length > 0 ? usb : list;
    for (const target of candidates) {
        try {
            const answer = run(HDC, ['-t', target, 'shell', 'echo ok'], { timeout: 8000 });
            if (answer.includes('ok')) {
                return target;
            }
        } catch {
            // Not answering: try the next one.
        }
    }
    return '';
}

function pinnedTarget() {
    const index = process.argv.indexOf('--target');
    return index >= 0 && index + 1 < process.argv.length ? process.argv[index + 1] : '';
}

function logs(target) {
    const out = hdc('-t', target, 'shell', `hilog -x | grep 'AlmaHarmony' | tail -40`);
    return out;
}

const onlyLogs = process.argv.includes('--logs');
const list = devices();
if (list.length === 0) {
    console.error('no device connected (hdc list targets is empty)');
    process.exit(1);
}
const target = usable(list);
if (target.length === 0) {
    console.error(`no reachable device among: ${list.join(', ')}`);
    console.error('A stale emulator entry (127.0.0.1:5555) is usually the cause; unplug nothing and pass --target <id>, or start the emulator.');
    process.exit(1);
}

if (!onlyLogs) {
    console.log(`device: ${target}`);

    console.log('building…');
    const env = {
        ...process.env,
        DEVECO_SDK_HOME: `${DEVECO}/sdk`,
        JAVA_HOME: `${DEVECO}/jbr/Contents/Home`,
        PATH: `${DEVECO}/jbr/Contents/Home/bin:${DEVECO}/tools/node/bin:${process.env.PATH}`
    };
    const build = run(`${DEVECO}/tools/hvigor/bin/hvigorw`,
        ['assembleHap', '--mode', 'module', '-p', 'product=default', '--no-daemon'],
        { env, cwd: PROJECT_ROOT });
    if (!build.includes('BUILD SUCCESSFUL')) {
        console.error(build.split('\n').filter(l => /error|Error/i.test(l)).join('\n'));
        process.exit(1);
    }
    // A HAP packed without a signingConfig is unsigned, and the device refuses
    // it. hvigor only warns, so check the artefact rather than the log.
    const hap = `${PROJECT_ROOT}/entry/build/default/outputs/default/entry-default-signed.hap`;
    if (!existsSync(hap)) {
        console.error('no signed hap; run: node scripts/signing-config.mjs fix');
        process.exit(1);
    }
    if (build.includes('No signingConfig found for product')) {
        console.error('hvigor packed without a signingConfig; run: node scripts/signing-config.mjs fix');
        process.exit(1);
    }

    console.log('installing…');
    const install = hdc('-t', target, 'install', '-r', hap);
    if (!install.includes('successfully')) {
        console.error(install);
        process.exit(1);
    }

    console.log('launching…');
    // A locked screen rejects `aa start` with 10106102, which reads like a
    // signing failure. Keep the screen awake and wake it before launching.
    hdc('-t', target, 'shell', 'power-shell timeout -o 600000');
    hdc('-t', target, 'shell', 'power-shell wakeup');
    hdc('-t', target, 'shell', 'hilog -r');
    let start = hdc('-t', target, 'shell', `aa start -a ${ABILITY} -b ${BUNDLE}`);
    if (!start.includes('successfully') && start.includes('10106102')) {
        // The screen went back to sleep between the wake and the start.
        hdc('-t', target, 'shell', 'power-shell wakeup');
        start = hdc('-t', target, 'shell', `aa start -a ${ABILITY} -b ${BUNDLE}`);
    }
    if (!start.includes('successfully')) {
        console.error(start);
        process.exit(1);
    }
    console.log(start.trim());
}

console.log('--- logs ---');
console.log(logs(target));
