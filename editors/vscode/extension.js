// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
'use strict';

const fs = require('fs');
const path = require('path');
const vscode = require('vscode');
const { LanguageClient, TransportKind } = require('vscode-languageclient/node');

// Form files share the language id of some Pascal extensions; only sources go to the server.
const SOURCES = '**/*.{pas,dpr,dpk,pp,lpr,inc,PAS,DPR,DPK,PP,LPR,INC}';

let client;
let output;

function serverPath(context) {
    const configured = vscode.workspace.getConfiguration('badger').get('serverPath');
    if (configured) {
        return configured;
    }
    const shipped = context.asAbsolutePath(path.join('server', 'badger.exe'));
    return fs.existsSync(shipped) ? shipped : 'badger';
}

async function start(context) {
    const settings = vscode.workspace.getConfiguration('badger');
    const command = serverPath(context);
    const server = { command, args: ['lsp'], transport: TransportKind.stdio };
    const watcher = vscode.workspace.createFileSystemWatcher('**/*.{pas,dpr,dpk,pp,lpr,inc,dproj}');
    context.subscriptions.push(watcher);
    client = new LanguageClient('badger', 'BadgerMemory', { run: server, debug: server }, {
        documentSelector: ['pascal', 'objectpascal'].map(
            language => ({ scheme: 'file', language, pattern: SOURCES })),
        outputChannel: output,
        synchronize: { fileEvents: watcher },
        initializationOptions: {
            platform: settings.get('platform'),
            defines: settings.get('defines'),
            libraryPaths: settings.get('libraryPaths'),
            fpc: settings.get('freePascal')
        }
    });
    try {
        await client.start();
    } catch (error) {
        client = undefined;
        vscode.window.showErrorMessage(
            `BadgerMemory could not start "${command}": ${error.message}. Check the setting badger.serverPath.`);
    }
}

async function stop() {
    const running = client;
    client = undefined;
    if (running) {
        await running.stop();
    }
}

async function restart(context) {
    await stop();
    await start(context);
}

async function activate(context) {
    output = vscode.window.createOutputChannel('BadgerMemory');
    context.subscriptions.push(
        output,
        vscode.commands.registerCommand('badger.restart', () => restart(context)),
        vscode.workspace.onDidChangeConfiguration(event => {
            if (event.affectsConfiguration('badger')) {
                restart(context);
            }
        }));
    await start(context);
    return { client: () => client };
}

function deactivate() {
    return stop();
}

module.exports = { activate, deactivate };
