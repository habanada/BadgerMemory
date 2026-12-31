// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
// Puts badger.exe, dcu32int.exe if present and the licence next to the extension and builds the .vsix file.
'use strict';

const fs = require('fs');
const path = require('path');
const { execSync } = require('child_process');

const root = path.resolve(__dirname, '..', '..');
const program = path.join(root, 'bin', 'badger.exe');
if (!fs.existsSync(program)) {
    console.error(`Build badger.dproj first: ${program} is missing.`);
    process.exit(1);
}
fs.mkdirSync(path.join(__dirname, 'server'), { recursive: true });
fs.copyFileSync(program, path.join(__dirname, 'server', 'badger.exe'));
fs.copyFileSync(path.join(root, 'LICENSE'), path.join(__dirname, 'LICENSE'));
// badger.exe finds the reader of compiled units beside itself; its licence is DCU32INT-LICENSE.txt.
const reader = path.join(root, 'bin', 'dcu32int.exe');
if (fs.existsSync(reader)) {
    fs.copyFileSync(reader, path.join(__dirname, 'server', 'dcu32int.exe'));
} else {
    fs.rmSync(path.join(__dirname, 'server', 'dcu32int.exe'), { force: true });
    console.warn(`${reader} is missing: the package cannot read units without sources.`);
}
execSync('npx --yes @vscode/vsce@3 package --target win32-x64 --allow-missing-repository', { cwd: __dirname, stdio: 'inherit' });
