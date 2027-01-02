import { mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';

import { afterEach, describe, expect, it } from 'vitest';

import { windowsNodeDirs } from './windows-spawn-utils';

// GitHub: #1847
describe('windowsNodeDirs', () => {
    const root = mkdtempSync(path.join(tmpdir(), 'node-dirs-'));
    afterEach(() => rmSync(root, { recursive: true, force: true }));

    it('names the folders that are there, and none off Windows', () => {
        const files = path.join(root, 'Program Files');
        const roaming = path.join(root, 'Roaming');
        mkdirSync(path.join(files, 'nodejs'), { recursive: true });
        mkdirSync(path.join(roaming, 'npm'), { recursive: true });
        const env = { ProgramFiles: files, LOCALAPPDATA: path.join(root, 'Local'), APPDATA: roaming };
        expect(windowsNodeDirs(env, true)).toEqual([path.join(files, 'nodejs'), path.join(roaming, 'npm')]);
        expect(windowsNodeDirs({}, true)).toEqual([]);
        expect(windowsNodeDirs(env, false)).toEqual([]);
    });
});
