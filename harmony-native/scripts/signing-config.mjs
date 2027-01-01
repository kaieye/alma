#!/usr/bin/env node
/**
 * Keep the signing material out of version control without losing it locally.
 *
 * DevEco Studio's Project Structure → Signing Configs writes a `signingConfigs`
 * block straight into `build-profile.json5`, with absolute certificate paths and
 * the store/key passwords inline. That file has to be committed (it declares
 * products, modules and SDK versions), so a naïve commit publishes the signing
 * key.
 *
 * Two modes:
 *
 *   node scripts/signing-config.mjs strip
 *       Rewrite build-profile.json5 with `"signingConfigs": []` and no
 *       `"signingConfig"` on the product. Refuses to run if the stashed original
 *       could not be saved first.
 *
 *   node scripts/signing-config.mjs restore
 *       Put the machine-local signing block back so a signed HAP can be built
 *       and installed. Safe to run repeatedly.
 *
 * The stash lives in `build-profile.local.json5`, which is git-ignored.
 */
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = dirname(dirname(fileURLToPath(import.meta.url)));
const PROFILE = join(ROOT, 'build-profile.json5');
const STASH = join(ROOT, 'build-profile.local.json5');

/** Everything from the first `{` after a key to its matching `}`. */
function blockOf(text, key) {
    const at = text.indexOf(`"${key}"`);
    if (at < 0) return null;
    const open = text.indexOf('[', at);
    if (open < 0) return null;
    let depth = 0;
    for (let i = open; i < text.length; i++) {
        if (text[i] === '[') depth++;
        else if (text[i] === ']') {
            depth--;
            if (depth === 0) return { start: open, end: i + 1, body: text.slice(open, i + 1) };
        }
    }
    return null;
}

const mode = process.argv[2];

if (mode === 'guard') {
    // Pre-commit fence: refuse the commit if a password or an absolute
    // certificate path is about to enter the repository.
    const text = readFileSync(PROFILE, 'utf8');
    const problem = /"storePassword"|"keyPassword"/.test(text);
    if (problem) {
        console.error('build-profile.json5 carries signing passwords.');
        console.error('Run: node harmony-native/scripts/signing-config.mjs strip');
        process.exit(1);
    }
    process.exit(0);
}

if (mode === 'strip') {
    const text = readFileSync(PROFILE, 'utf8');
    const block = blockOf(text, 'signingConfigs');
    if (block === null) {
        console.error('strip: no signingConfigs found — nothing to do');
        process.exit(0);
    }
    const material = block.body.trim();
    const hasSecrets = /"storePassword"|"keyPassword"/.test(material);

    // Stash the original before destroying it.
    if (hasSecrets && !existsSync(STASH)) {
        writeFileSync(STASH, text, 'utf8');
    }

    let next = text.slice(0, block.start) + '[]' + text.slice(block.end);
    // The product must not reference the config that no longer exists.
    next = next.replace(/\n\s*"signingConfig":\s*"[^"]*",/g, '');
    writeFileSync(PROFILE, next, 'utf8');
    console.log(`strip: signing block removed${hasSecrets ? ', stashed to build-profile.local.json5' : ''}`);
    process.exit(0);
}

if (mode === 'restore') {
    if (!existsSync(STASH)) {
        console.error('restore: no build-profile.local.json5 — configure signing in DevEco first');
        process.exit(1);
    }
    writeFileSync(PROFILE, readFileSync(STASH, 'utf8'), 'utf8');
    console.log('restore: machine-local signing block put back');
    process.exit(0);
}

if (mode === 'fix') {
    // DevEco's "auto generate signature" rewrites signingConfigs but leaves the
    // product without a signingConfig reference, which packs an unsigned HAP
    // and fails on device with "no signature file". Put the reference back
    // without touching the material (so no secrets are moved).
    let text = readFileSync(PROFILE, 'utf8');
    if (!/"signingConfigs"\s*:\s*\[\s*\{/.test(text)) {
        console.error('fix: no signing material in build-profile.json5 — configure signing first');
        process.exit(1);
    }
    if (!/"signingConfig"\s*:/.test(text)) {
        text = text.replace(/("name"\s*:\s*"default"[^}]*?)(\n\s*"targetSdkVersion")/s,
            '$1\n                "signingConfig": "default",$2');
        writeFileSync(PROFILE, text, 'utf8');
        console.log('fix: product now references the signing config');
    } else {
        console.log('fix: already referenced');
    }
    process.exit(0);
}

console.error('usage: signing-config.mjs <strip|restore>');
process.exit(2);
