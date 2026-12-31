// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
// Starts VS Code with a profile of its own on a copy of the sample project and runs suite.js inside it.
//   node test/run.js <folder for profile and results> [<installed extension folder or ->] [<screenshot script>]
'use strict';

const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');

const run = path.resolve(process.argv[2] || 'test-run');
const code = process.env.VSCODE_EXE || 'C:\\Program Files\\Microsoft VS Code\\Code.exe';
const extension = process.argv[3] && process.argv[3] !== '-' ? path.resolve(process.argv[3])
    : path.resolve(__dirname, '..');
const shot = process.argv[4];
const workspace = path.join(run, 'workspace');

fs.rmSync(workspace, { recursive: true, force: true });
fs.cpSync(path.join(__dirname, 'fixture'), workspace, { recursive: true });
const profile = path.join(run, 'profile');
fs.mkdirSync(path.join(profile, 'User'), { recursive: true });
fs.writeFileSync(path.join(profile, 'User', 'settings.json'), JSON.stringify({
    'workbench.startupEditor': 'none',
    'telemetry.telemetryLevel': 'off',
    'update.mode': 'none',
    'extensions.autoCheckUpdates': false,
    'chat.commandCenter.enabled': false,
    'workbench.secondarySideBar.defaultVisibility': 'hidden',
    'window.newWindowDimensions': 'maximized',
    'editor.semanticHighlighting.enabled': true
}));

const environment = { ...process.env, BADGER_TEST_RUN: run };
delete environment.ELECTRON_RUN_AS_NODE;
if (shot) {
    environment.BADGER_SHOTS = '1';
}
const child = spawn(code, [
    workspace,
    `--user-data-dir=${profile}`,
    `--extensions-dir=${path.join(run, 'extensions')}`,
    `--extensionDevelopmentPath=${extension}`,
    `--extensionTestsPath=${path.join(__dirname, 'suite.js')}`,
    '--disable-workspace-trust', '--skip-welcome', '--skip-release-notes'
], { env: environment, stdio: 'ignore' });

// The suite asks for a picture by creating <name>.wanted and waits until it is gone.
let busy = false;
const watch = shot ? setInterval(() => {
    const wanted = fs.readdirSync(run).find(name => name.endsWith('.wanted'));
    if (!wanted || busy) {
        return;
    }
    busy = true;
    const picture = path.join(run, wanted.replace('.wanted', '.png'));
    spawn('pwsh', ['-NoProfile', '-File', shot, '-Profile', profile, '-Out', picture], { stdio: 'inherit' })
        .on('exit', () => {
            fs.rmSync(path.join(run, wanted), { force: true });
            busy = false;
        });
}, 300) : undefined;

const limit = setTimeout(() => {
    console.error('timeout');
    child.kill();
}, 240000);

child.on('exit', status => {
    clearTimeout(limit);
    clearInterval(watch);
    const log = path.join(run, 'suite.log');
    console.log(fs.existsSync(log) ? fs.readFileSync(log, 'utf8') : 'no log written');
    console.log('exit', status);
    process.exitCode = status === 0 ? 0 : 1;
});
