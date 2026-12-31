// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
'use strict';

// Errors of the real compiler: a running Delphi IDE with the package BadgerPilot builds the project, and its
// messages become diagnostics. Nothing is started and no project is opened without a command of the user.

const childProcess = require('child_process');
const fs = require('fs');
const net = require('net');
const path = require('path');
const vscode = require('vscode');

const SOURCES = ['.pas', '.dpr', '.dpk', '.inc', '.dfm', '.fmx'];

function readJson(file) {
    try {
        return JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
    } catch {
        return undefined;
    }
}

function same(left, right) {
    return !!left && !!right && path.resolve(left).toLowerCase() === path.resolve(right).toLowerCase();
}

// The folder BadgerPilot is installed in, empty if it is not.
function pilotHome(configured) {
    if (configured) {
        return configured;
    }
    try {
        const answer = childProcess.execFileSync('reg', ['query', 'HKCU\\Software\\BadgerPilot', '/v', 'Home'],
            { encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'ignore'] });
        const found = /Home\s+REG_SZ\s+(.+?)\s*$/m.exec(answer);
        return found ? found[1] : '';
    } catch {
        return '';
    }
}

function exchangeFolder(home) {
    if (process.env.BADGERPILOT_DIR) {
        return process.env.BADGERPILOT_DIR;
    }
    for (const name of ['config.local.json', 'config.json']) {
        const settings = readJson(path.join(home, name));
        if (settings && settings.exchangeDir) {
            return settings.exchangeDir;
        }
    }
    return path.join(process.env.LOCALAPPDATA || '', 'BadgerPilot', 'bridge');
}

function isRunning(pid) {
    try {
        process.kill(pid, 0);
        return true;
    } catch (error) {
        return error.code === 'EPERM';
    }
}

// Every running IDE with its open projects.
function runningIdes(home) {
    const folder = path.join(exchangeFolder(home), 'ides');
    let names = [];
    try {
        names = fs.readdirSync(folder);
    } catch {
        return [];
    }
    const ides = [];
    for (const name of names) {
        const info = readJson(path.join(folder, name, 'info.json'));
        if (info && info.pipe && isRunning(info.pid)) {
            ides.push(info);
        }
    }
    return ides;
}

// True if the project file names the source.
function lists(project, file) {
    let text;
    try {
        text = fs.readFileSync(project, 'utf8');
    } catch {
        return false;
    }
    const folder = path.dirname(project);
    if (same(project.replace(/\.dproj$/i, '.dpr'), file) || same(project.replace(/\.dproj$/i, '.dpk'), file)) {
        return true;
    }
    // A form file belongs to the unit beside it.
    const unit = file.replace(/\.(dfm|fmx)$/i, '.pas');
    for (const found of text.matchAll(/<DCCReference\s+Include="([^"]+)"/g)) {
        if (same(path.resolve(folder, found[1]), unit)) {
            return true;
        }
    }
    return false;
}

// The open project a source belongs to: one that lists it, else one whose folder holds it. The active project
// of an IDE wins among equals.
function chooseProject(ides, file) {
    let best;
    for (const ide of ides) {
        for (const project of ide.projects || []) {
            let rank = 0;
            if (lists(project, file)) {
                rank = 4;
            } else if (!path.relative(path.dirname(project), file).startsWith('..') &&
                path.parse(project).root.toLowerCase() === path.parse(file).root.toLowerCase()) {
                // The nearest folder first.
                rank = 2 + path.dirname(project).length / 100000;
            }
            if (rank === 0) {
                continue;
            }
            if (same(ide.active, project)) {
                rank += 0.5;
            }
            if (!best || rank > best.rank) {
                best = { ide, project, rank };
            }
        }
    }
    return best;
}

function request(ide, command, params, timeoutMs) {
    return new Promise((resolve, reject) => {
        const socket = net.connect(ide.pipe);
        let answer = '';
        const timer = setTimeout(() => {
            socket.destroy();
            reject(new Error('the IDE does not answer'));
        }, timeoutMs + 5000);
        socket.setEncoding('utf8');
        socket.on('connect', () => socket.write(JSON.stringify({ id: 1, command, params: { timeoutMs, ...params } }) + '\n'));
        socket.on('data', chunk => {
            answer += chunk;
            const end = answer.indexOf('\n');
            if (end < 0) {
                return;
            }
            clearTimeout(timer);
            socket.end();
            try {
                const value = JSON.parse(answer.slice(0, end));
                if (value.ok) {
                    resolve(value.result);
                } else {
                    reject(Object.assign(new Error(value.error.message), { code: value.error.code }));
                }
            } catch (error) {
                reject(error);
            }
        });
        socket.on('error', error => {
            clearTimeout(timer);
            reject(error);
        });
    });
}

// The scripts of BadgerPilot that close the windows a build leaves open.
function watchDialogs(home) {
    return [path.join(home, 'tools', 'Close-IdeWindow.ps1'), path.join(home, '_dev', 'job-helper.ps1')]
        .filter(script => fs.existsSync(script))
        .map(script => childProcess.spawn('powershell',
            ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, '-Watch'],
            { windowsHide: true, stdio: 'ignore' }));
}

// The result of one build of a project; throws if the IDE refuses or waits for an answer.
async function build(home, ide, project, mode) {
    const watchers = watchDialogs(home);
    try {
        const { job } = await request(ide, 'build', { project, mode }, 30000);
        for (let round = 0; round < 40; round++) {
            const state = await request(ide, 'job.wait', { job }, 30000);
            if (state.done) {
                // The result window of a failed build opens with the end of the job.
                for (let wait = 0; wait < 20; wait++) {
                    const open = await request(ide, 'prompt.list', {}, 10000);
                    if (!open.some(dialog => dialog.class === 'TProgressForm')) {
                        break;
                    }
                    await new Promise(resolve => setTimeout(resolve, 250));
                }
                return state.result;
            }
            const waiting = (state.dialogs || []).filter(dialog => dialog.class !== 'TProgressForm' && !dialog.decision);
            if (waiting.length > 0 && round > 2) {
                throw new Error(`the IDE waits for an answer to "${waiting[0].title}"`);
            }
            await new Promise(resolve => setTimeout(resolve, 500));
        }
        throw new Error('the build does not end');
    } finally {
        watchers.forEach(child => child.kill());
    }
}

// The compiler names no column: the name the message quotes is looked for in the line.
function rangeOf(lineText, line, message) {
    const start = lineText.length - lineText.trimStart().length;
    for (const quoted of message.matchAll(/'([A-Za-z_\u0080-\uFFFF][\w.\u0080-\uFFFF]*)'/g)) {
        const name = quoted[1].split('.').pop();
        const found = new RegExp(`(?<![\\w])${name}(?![\\w])`, 'i').exec(lineText);
        if (found) {
            return new vscode.Range(line, found.index, line, found.index + name.length);
        }
    }
    return new vscode.Range(line, start, line, Math.max(lineText.trimEnd().length, start + 1));
}

// Messages of one build grouped by file.
function toDiagnostics(result, readLines) {
    const byFile = new Map();
    for (const project of result.projects || []) {
        const items = project.diagnostics || [];
        const errors = items.filter(item => /error|fatal/.test(item.severity) && item.code !== 'F2063');
        for (const item of items) {
            // "Used unit could not be compiled" only repeats the errors of that unit.
            if (!item.file || (item.code === 'F2063' && errors.length > 0)) {
                continue;
            }
            const line = Math.max(0, (item.line || 1) - 1);
            const lines = readLines(item.file);
            const severity = /error|fatal/.test(item.severity) ? vscode.DiagnosticSeverity.Error
                : item.severity === 'warning' ? vscode.DiagnosticSeverity.Warning
                    : vscode.DiagnosticSeverity.Information;
            const diagnostic = new vscode.Diagnostic(rangeOf(lines[line] || '', line, item.text), item.text, severity);
            diagnostic.code = item.code;
            diagnostic.source = item.tool;
            const key = path.resolve(item.file);
            if (!byFile.has(key)) {
                byFile.set(key, []);
            }
            byFile.get(key).push(diagnostic);
        }
    }
    return byFile;
}

function linesOf(file) {
    const open = vscode.workspace.textDocuments.find(document => same(document.uri.fsPath, file));
    try {
        return (open ? open.getText() : fs.readFileSync(file, 'utf8')).split(/\r?\n/);
    } catch {
        return [];
    }
}

class Compiler {
    constructor(context, output) {
        this.output = output;
        this.diagnostics = vscode.languages.createDiagnosticCollection('badger-compiler');
        this.status = vscode.window.createStatusBarItem('badger.compiler', vscode.StatusBarAlignment.Left, 0);
        this.status.name = 'Delphi compiler';
        this.status.command = 'badger.compile';
        this.running = undefined;
        this.pending = undefined;
        context.subscriptions.push(this.diagnostics, this.status,
            vscode.commands.registerCommand('badger.compile', () => this.compileActive()),
            vscode.workspace.onDidSaveTextDocument(document => this.saved(document)));
    }

    settings() {
        return vscode.workspace.getConfiguration('badger');
    }

    show(text, tooltip) {
        this.status.text = text;
        this.status.tooltip = tooltip;
        this.status.show();
    }

    saved(document) {
        const file = document.uri.fsPath;
        if (this.settings().get('compile') !== 'onSave' || document.uri.scheme !== 'file' ||
            !SOURCES.includes(path.extname(file).toLowerCase())) {
            return undefined;
        }
        return this.compile(file, 'make', false);
    }

    compileActive() {
        const editor = vscode.window.activeTextEditor;
        if (!editor) {
            return undefined;
        }
        return this.compile(editor.document.uri.fsPath, 'build', true);
    }

    // One build at a time; saves made meanwhile are served by one further build.
    compile(file, mode, asked) {
        if (this.running) {
            this.pending = { file, mode, asked };
            return this.running;
        }
        this.running = this.run(file, mode, asked).finally(() => {
            this.running = undefined;
            const next = this.pending;
            this.pending = undefined;
            if (next) {
                this.compile(next.file, next.mode, next.asked);
            }
        });
        return this.running;
    }

    async run(file, mode, asked) {
        const home = pilotHome(this.settings().get('badgerPilotPath'));
        if (!home) {
            if (asked) {
                vscode.window.showWarningMessage('Compiling needs BadgerPilot, which is not installed.');
            }
            return;
        }
        const ides = runningIdes(home);
        let target = chooseProject(ides, file);
        if (!target && asked) {
            target = await this.openInIde(ides, file);
        }
        if (!target) {
            this.show('$(circle-slash) Delphi', ides.length
                ? 'The project of this file is not open in the Delphi IDE.' : 'No Delphi IDE is running.');
            return;
        }
        const name = path.basename(target.project);
        this.show('$(sync~spin) Delphi', `Compiling ${name}`);
        try {
            const result = await build(home, target.ide, target.project, mode);
            this.publish(file, mode, toDiagnostics(result, linesOf));
            const failed = (result.projects || []).some(project => project.result !== 'ok');
            this.show(failed ? '$(error) Delphi' : '$(check) Delphi',
                `${name}: ${failed ? 'failed' : 'compiled'} (${mode})`);
            this.output.appendLine(`compile ${name}: ${failed ? 'failed' : 'ok'}`);
        } catch (error) {
            this.show('$(warning) Delphi', `${name}: ${error.message}`);
            this.output.appendLine(`compile ${name}: ${error.message}`);
            if (asked) {
                vscode.window.showWarningMessage(`${name} was not compiled: ${error.message}`);
            }
        }
    }

    // "make" compiles changed units only, so warnings of the other files are still true.
    publish(file, mode, found) {
        if (mode === 'build') {
            this.diagnostics.clear();
        } else {
            const stale = [];
            this.diagnostics.forEach((uri, items) => {
                const kept = same(uri.fsPath, file) ? []
                    : items.filter(item => item.severity !== vscode.DiagnosticSeverity.Error);
                if (kept.length !== items.length) {
                    stale.push([uri, kept]);
                }
            });
            stale.forEach(([uri, items]) => this.diagnostics.set(uri, items));
        }
        for (const [name, items] of found) {
            this.diagnostics.set(vscode.Uri.file(name), items);
        }
    }

    async openInIde(ides, file) {
        const projects = await vscode.workspace.findFiles('**/*.dproj', '**/{__history,__recovery}/**', 100);
        const listing = projects.map(uri => uri.fsPath).filter(project => lists(project, file));
        const project = listing[0] || (projects.length === 1 ? projects[0].fsPath : undefined);
        if (!project || ides.length === 0) {
            vscode.window.showWarningMessage(ides.length === 0
                ? 'No Delphi IDE is running.' : 'No project file lists this source.');
            return undefined;
        }
        const ide = ides.find(item => !item.busy) || ides[0];
        const answer = await vscode.window.showInformationMessage(
            `Add ${path.basename(project)} to the project group open in the Delphi IDE?`, 'Add');
        if (answer !== 'Add') {
            return undefined;
        }
        await request(ide, 'open', { project, add: true }, 60000);
        return { ide, project };
    }
}

module.exports = { Compiler, chooseProject, lists, toDiagnostics, rangeOf, runningIdes, pilotHome };
