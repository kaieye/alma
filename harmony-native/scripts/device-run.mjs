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

const DEVECO = '/Applications/DevEco-Studio.app/Contents';
const HDC = `${DEVECO}/sdk/default/openharmony/toolchains/hdc`;
const BUNDLE = 'me.yetone.alma.harmony';
const ABILITY = 'EntryAbility';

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

function logs() {
    const out = hdc('shell', `hilog -x | grep 'AlmaHarmony' | tail -40`);
    return out;
}

const onlyLogs = process.argv.includes('--logs');
const list = devices();
if (list.length === 0) {
    console.error('no device connected (hdc list targets is empty)');
    process.exit(1);
}

if (!onlyLogs) {
    console.log(`device: ${list[0]}`);

    console.log('building…');
    const env = {
        ...process.env,
        DEVECO_SDK_HOME: `${DEVECO}/sdk`,
        JAVA_HOME: `${DEVECO}/jbr/Contents/Home`,
        PATH: `${DEVECO}/jbr/Contents/Home/bin:${DEVECO}/tools/node/bin:${process.env.PATH}`
    };
    const build = run(`${DEVECO}/tools/hvigor/bin/hvigorw`,
        ['assembleHap', '--mode', 'module', '-p', 'product=default', '--no-daemon'],
        { env, cwd: process.cwd() });
    if (!build.includes('BUILD SUCCESSFUL')) {
        console.error(build.split('\n').filter(l => /error|Error/i.test(l)).join('\n'));
        process.exit(1);
    }

    const hap = `${process.cwd()}/entry/build/default/outputs/default/entry-default-signed.hap`;
    if (!existsSync(hap)) {
        console.error('no signed hap; run: node scripts/signing-config.mjs fix');
        process.exit(1);
    }

    console.log('installing…');
    const install = hdc('install', '-r', hap);
    if (!install.includes('successfully')) {
        console.error(install);
        process.exit(1);
    }

    console.log('launching…');
    hdc('shell', 'power-shell wakeup');
    hdc('shell', 'hilog -r');
    const start = hdc('shell', `aa start -a ${ABILITY} -b ${BUNDLE}`);
    if (!start.includes('successfully')) {
        console.error(start);
        process.exit(1);
    }
    console.log(start.trim());
}

console.log('--- logs ---');
console.log(logs());
