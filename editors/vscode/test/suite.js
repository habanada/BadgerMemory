// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
// Runs inside VS Code and uses the editor commands that the user interface uses.
'use strict';

const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vscode = require('vscode');

const results = [];
let folder;

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const execute = (command, ...args) => vscode.commands.executeCommand(command, ...args);
const uri = name => vscode.Uri.file(path.join(folder, name));

async function open(name) {
    const document = await vscode.workspace.openTextDocument(uri(name));
    await vscode.window.showTextDocument(document, { preview: false });
    return document;
}

// The position of a text in a document; "offset" moves behind the start of the match.
function at(document, text, offset = 0, occurrence = 1) {
    let index = -1;
    for (let i = 0; i < occurrence; i++) {
        index = document.getText().indexOf(text, index + 1);
        assert.ok(index >= 0, `"${text}" not found`);
    }
    return document.positionAt(index + offset);
}

async function until(what, probe, ms = 15000) {
    const end = Date.now() + ms;
    for (;;) {
        const value = await probe();
        if (value) {
            return value;
        }
        assert.ok(Date.now() < end, `timeout waiting for ${what}`);
        await sleep(100);
    }
}

async function test(name, body) {
    const start = Date.now();
    try {
        const detail = await body();
        results.push({ ok: true, line: `ok    ${name} (${Date.now() - start} ms)${detail ? '  ' + detail : ''}` });
    } catch (error) {
        results.push({ ok: false, line: `FAIL  ${name}: ${error.message}` });
    }
}

const label = item => typeof item.label === 'string' ? item.label : item.label.label;
const place = location => {
    const target = location.uri || location.targetUri;
    const range = location.range || location.targetSelectionRange;
    return `${path.basename(target.fsPath)}:${range.start.line + 1}`;
};
const lineOf = (document, text, occurrence = 1) => `${path.basename(document.fileName)}:${at(document, text, 0, occurrence).line + 1}`;

async function picture(name) {
    if (!process.env.BADGER_SHOTS) {
        return;
    }
    const wanted = path.join(process.env.BADGER_TEST_RUN, `${name}.wanted`);
    fs.writeFileSync(wanted, '');
    await until('picture', () => !fs.existsSync(wanted), 30000);
}

async function run() {
    folder = vscode.workspace.workspaceFolders[0].uri.fsPath;
    const extension = vscode.extensions.getExtension('selahattinerkoc.badgermemory');
    let shapes;
    let report;

    await test('extension activates and starts the server', async () => {
        report = await open('Report.dpr');
        shapes = await vscode.workspace.openTextDocument(uri('Shapes.pas'));
        const api = await extension.activate();
        await until('running client', () => api.client() && api.client().state === 2);
        return extension.extensionPath;
    });

    await test('hover shows the declaration', async () => {
        const hovers = await execute('vscode.executeHoverProvider', report.uri, at(report, 'TotalArea(Items)', 2));
        const text = hovers.map(h => h.contents.map(c => c.value || c).join('\n')).join('\n');
        assert.match(text, /function TotalArea\(AShapes: TList<TShape>\): Double/);
    });

    await test('definition goes to the implementation', async () => {
        const found = await execute('vscode.executeDefinitionProvider', report.uri, at(report, 'TotalArea(Items)', 2));
        assert.strictEqual(place(found[0]), lineOf(shapes, 'function TotalArea', 2));
    });

    await test('declaration goes to the interface section', async () => {
        const found = await execute('vscode.executeDeclarationProvider', report.uri, at(report, 'TotalArea(Items)', 2));
        assert.strictEqual(place(found[0]), lineOf(shapes, 'function TotalArea'));
    });

    await test('implementations of a virtual method', async () => {
        const found = await execute('vscode.executeImplementationProvider', shapes.uri,
            at(shapes, 'Area: Double; virtual', 1));
        assert.ok(found.length >= 2, `${found.length} found`);
        return found.map(place).join(' ');
    });

    await test('type definition of an inline variable', async () => {
        const found = await execute('vscode.executeTypeDefinitionProvider', report.uri, at(report, 'Items.Add', 1));
        assert.ok(found.length > 0);
        return found.map(place).join(' ');
    });

    await test('references across files', async () => {
        const found = await execute('vscode.executeReferenceProvider', shapes.uri, at(shapes, 'function TotalArea', 10));
        const places = found.map(place);
        assert.ok(places.some(p => p.startsWith('Report.dpr')), places.join(' '));
        assert.ok(places.length >= 3, places.join(' '));
        return places.join(' ');
    });

    await test('highlight of a variable', async () => {
        const found = await execute('vscode.executeDocumentHighlights', report.uri, at(report, 'Items.Add', 1));
        assert.ok(found.length >= 5, `${found.length} found`);
    });

    await test('completion lists members of the element type', async () => {
        const list = await execute('vscode.executeCompletionItemProvider', report.uri,
            at(report, 'Items[0].Describe', 'Items[0].'.length), '.');
        const names = list.items.map(label);
        for (const name of ['Describe', 'Area', 'Name', 'ClassName']) {
            assert.ok(names.includes(name), `${name} missing in ${names.slice(0, 20)}`);
        }
        assert.ok(!names.includes('FName'), 'a private field is offered');
        // VS Code shows the list in the order of sortText.
        const ordered = [...list.items].sort((x, y) => (x.sortText < y.sortText ? -1 : 1)).map(label);
        for (const own of ['Area', 'Describe', 'Name']) {
            assert.ok(ordered.indexOf(own) < ordered.indexOf('AfterConstruction'), `${own} behind ${ordered}`);
        }
        return `${names.length} items`;
    });

    await test('signature help', async () => {
        const help = await execute('vscode.executeSignatureHelpProvider', report.uri,
            at(report, 'Describe(3)', 'Describe('.length), '(');
        assert.match(help.signatures[help.activeSignature].label, /Describe\(APrecision: Integer = 2\)/);
    });

    await test('outline', async () => {
        const symbols = await execute('vscode.executeDocumentSymbolProvider', shapes.uri);
        const names = [];
        const walk = list => list.forEach(s => { names.push(s.name); walk(s.children || []); });
        walk(symbols);
        for (const name of ['IShape', 'TShape', 'TCircle', 'TotalArea', 'Describe']) {
            assert.ok(names.some(n => n.includes(name)), `${name} missing in ${names}`);
        }
        return `${names.length} symbols`;
    });

    await test('workspace symbols', async () => {
        const symbols = await execute('vscode.executeWorkspaceSymbolProvider', 'TCircle');
        assert.ok(symbols.some(s => s.name.includes('TCircle')));
    });

    await test('folding', async () => {
        const ranges = await execute('vscode.executeFoldingRangeProvider', shapes.uri);
        assert.ok(ranges.length >= 8, `${ranges.length} ranges`);
    });

    await test('semantic colouring', async () => {
        const tokens = await execute('vscode.provideDocumentSemanticTokens', report.uri);
        assert.ok(tokens && tokens.data.length > 100, 'no tokens');
        return `${tokens.data.length / 5} tokens`;
    });

    await test('call hierarchy', async () => {
        const items = await execute('vscode.prepareCallHierarchy', shapes.uri, at(shapes, 'function TotalArea', 10));
        const calls = await execute('vscode.provideIncomingCalls', items[0]);
        assert.ok(calls.some(c => c.from.name.includes('Run')), calls.map(c => c.from.name).join());
    });

    await test('type hierarchy', async () => {
        const items = await execute('vscode.prepareTypeHierarchy', shapes.uri, at(shapes, 'TShape = class', 1));
        const subtypes = await execute('vscode.provideSubtypes', items[0]);
        const names = subtypes.map(s => s.name);
        assert.ok(names.includes('TCircle') && names.includes('TSquare'), names.join());
    });

    await test('rename edits both files', async () => {
        const edit = await execute('vscode.executeDocumentRenameProvider', report.uri,
            at(report, 'TotalArea(Items)', 2), 'SumOfAreas');
        const files = edit.entries().map(([file, edits]) => `${path.basename(file.fsPath)}:${edits.length}`);
        assert.deepStrictEqual([...files].sort(), ['Report.dpr:1', 'Shapes.pas:2']);
        assert.ok(await vscode.workspace.applyEdit(edit));
        assert.match(report.getText(), /SumOfAreas\(Items\)/);
        await sleep(500);
        const found = await execute('vscode.executeDefinitionProvider', report.uri, at(report, 'SumOfAreas(Items)', 2));
        assert.ok(found.length > 0, 'the renamed function is not found in the unsaved files');
        for (const document of [report, shapes]) {
            await vscode.window.showTextDocument(document, { preview: false });
            await execute('workbench.action.files.revert');
        }
        await until('reverted text', () => /TotalArea\(Items\)/.test(report.getText()));
    });

    await test('rename of a library name is refused', async () => {
        await assert.rejects(async () => {
            const edit = await execute('vscode.executeDocumentRenameProvider', report.uri,
                at(report, 'Writeln(Big', 2), 'Print');
            assert.ok(edit && edit.size > 0, 'refused');
        });
    });

    const badger = document => vscode.languages.getDiagnostics(document.uri).filter(d => d.source === 'badger');

    await test('a syntax error appears while typing and goes away', async () => {
        await vscode.window.showTextDocument(report, { preview: false });
        assert.strictEqual(badger(report).length, 0, badger(report).map(d => d.message).join());
        const position = at(report, 'Items.Add(TCircle');
        const insert = new vscode.WorkspaceEdit();
        insert.insert(report.uri, position, 'var Broken := (1 + ;\r\n    ');
        await vscode.workspace.applyEdit(insert);
        const found = await until('diagnostic', () => badger(report).length && badger(report));
        await picture('diagnostic');
        await execute('workbench.action.files.revert');
        await until('cleared diagnostics', () => badger(report).length === 0);
        return `line ${found[0].range.start.line + 1}: ${found[0].message}`;
    });

    await test('a rule finding appears', async () => {
        const insert = new vscode.WorkspaceEdit();
        insert.insert(report.uri, at(report, '  var Items'),
            '  var Loose := TStringList.Create;\r\n  Loose.Add(\'x\');\r\n  Loose.Free;\r\n');
        await vscode.workspace.applyEdit(insert);
        await report.save();
        const found = await until('finding', () => badger(report).length && badger(report));
        const codes = found.map(d => d.code);
        const remove = new vscode.WorkspaceEdit();
        remove.delete(report.uri, new vscode.Range(at(report, '  var Loose'), at(report, '  var Items')));
        await vscode.workspace.applyEdit(remove);
        await report.save();
        await until('cleared findings', () => badger(report).length === 0);
        assert.ok(codes.includes('leak-without-finally'), codes.join());
    });

    await test('a unit added on disk is found', async () => {
        fs.writeFileSync(path.join(folder, 'Extra.pas'),
            'unit Extra;\r\n\r\ninterface\r\n\r\ntype\r\n  TLateArrival = class\r\n  end;\r\n\r\nimplementation\r\n\r\nend.\r\n');
        await until('the new class', async () =>
            (await execute('vscode.executeWorkspaceSymbolProvider', 'TLateArrival')).length > 0);
    });

    await test('form and include files get no false diagnostics', async () => {
        const form = await open('Form1.dfm');
        const include = await open('Limits.inc');
        await sleep(1500);
        for (const document of [form, include]) {
            const found = badger(document);
            assert.strictEqual(found.length, 0,
                `${path.basename(document.fileName)}: ${found.map(d => d.message).join()}`);
        }
    });

    await test('a form leads to the code and is renamed with it', async () => {
        const form = await open('Panel.dfm');
        const panel = await open('Panel.pas');
        const found = await execute('vscode.executeDefinitionProvider', form.uri, at(form, 'ApplyClick', 2));
        assert.strictEqual(place(found[0]), lineOf(panel, 'procedure TPanelForm.ApplyClick'));
        const type = await execute('vscode.executeDefinitionProvider', form.uri, at(form, 'TButton', 1));
        assert.match(place(type[0]), /^Vcl\.StdCtrls\.pas:/);
        const edit = await execute('vscode.executeDocumentRenameProvider', panel.uri,
            at(panel, 'ApplyClick', 2), 'AcceptClick');
        const files = edit.entries().map(([file, edits]) => `${path.basename(file.fsPath)}:${edits.length}`);
        assert.deepStrictEqual([...files].sort(), ['Panel.dfm:1', 'Panel.pas:2']);
    });

    await test('a handler missing in the code is reported at the form', async () => {
        const form = await open('Panel.dfm');
        const panel = await open('Panel.pas');
        assert.strictEqual(badger(form).length + badger(panel).length, 0);
        const edit = new vscode.WorkspaceEdit();
        const start = at(form, 'ApplyClick');
        edit.replace(form.uri, new vscode.Range(start, start.translate(0, 'ApplyClick'.length)), 'GoneClick');
        assert.ok(await vscode.workspace.applyEdit(edit));
        const found = await until('finding in the form', () => badger(form).length && badger(form));
        await until('finding at the class', () => badger(panel).some(d => d.code === 'form'));
        await picture('form');
        await vscode.window.showTextDocument(form, { preview: false });
        await execute('workbench.action.files.revert');
        await until('cleared findings', () => badger(form).length + badger(panel).length === 0);
        return found[0].message;
    });

    await test('a quick fix adds the missing unit', async () => {
        await vscode.window.showTextDocument(report, { preview: false });
        const remove = new vscode.WorkspaceEdit();
        const listed = at(report, 'System.Generics.Collections,');
        remove.delete(report.uri, new vscode.Range(listed, at(report, 'Shapes in')));
        assert.ok(await vscode.workspace.applyEdit(remove));
        const place = at(report, 'TObjectList<TShape>', 1);
        const actions = await until('quick fix', async () => {
            const found = await execute('vscode.executeCodeActionProvider', report.uri,
                new vscode.Range(place, place));
            return found.length && found;
        });
        const titles = actions.map(action => action.title);
        const wanted = actions.find(action => action.title.startsWith('Add System.Generics.Collections'));
        assert.ok(wanted, titles.join());
        assert.ok(await vscode.workspace.applyEdit(wanted.edit));
        assert.match(report.getText(), /System\.Generics\.Collections;/);
        await execute('workbench.action.files.revert');
        return titles.join('; ');
    });

    await test('an unknown name is reported while typing', async () => {
        await vscode.window.showTextDocument(report, { preview: false });
        const edit = new vscode.WorkspaceEdit();
        const place = at(report, 'TObjectList<TShape>');
        edit.insert(report.uri, new vscode.Position(place.line, 0), '  NoSuchName: TNoSuchType;\n');
        assert.ok(await vscode.workspace.applyEdit(edit));
        const found = await until('unknown name', () => {
            const list = vscode.languages.getDiagnostics(report.uri).filter(d => d.code === 'undeclared-identifier');
            return list.length && list;
        });
        await execute('workbench.action.files.revert');
        return found.map(d => d.message).join('; ');
    });

    await test('a quick fix declares the variable', async () => {
        await vscode.window.showTextDocument(report, { preview: false });
        const edit = new vscode.WorkspaceEdit();
        const line = at(report, 'Items.Add(TCircle').line;
        edit.insert(report.uri, new vscode.Position(line, 0), '    Counter := 1;\n');
        assert.ok(await vscode.workspace.applyEdit(edit));
        const place = at(report, 'Counter := 1', 1);
        const actions = await until('quick fix', async () => {
            const found = await execute('vscode.executeCodeActionProvider', report.uri,
                new vscode.Range(place, place));
            return found.length && found;
        });
        const wanted = actions.find(action => action.title === 'Declare variable Counter');
        assert.ok(wanted, actions.map(action => action.title).join());
        assert.ok(await vscode.workspace.applyEdit(wanted.edit));
        assert.match(report.getText(), /Counter: Integer;/);
        await execute('workbench.action.files.revert');
    });

    await test('compiler messages are placed at the name they quote', async () => {
        const { toDiagnostics, chooseProject } = require('../compiler');
        const found = toDiagnostics({ projects: [{ diagnostics: [
            { severity: 'error', tool: 'dcc64', file: 'C:\\x\\U.pas', line: 2, code: 'E2003', text: "Undeclared: 'Missing'" },
            { severity: 'fatal', tool: 'dcc64', file: 'C:\\x\\P.dpr', line: 1, code: 'F2063', text: "Unit 'U.pas'" },
            { severity: 'warning', tool: 'dcc64', file: 'C:\\x\\U.pas', line: 1, code: 'W1', text: 'no name' }
        ] }] }, () => ['  begin  ', '  X := Missing + 1;']);
        assert.strictEqual(found.size, 1, 'the repeated unit error is left out');
        const [error, warning] = [...found.values()][0];
        assert.deepStrictEqual([error.range.start.character, error.range.end.character], [7, 14]);
        assert.deepStrictEqual([warning.range.start.character, warning.range.end.character], [2, 7]);
        const file = path.join(folder, 'sub', 'U.pas');
        const target = chooseProject([{ projects: [path.join(folder, '..', 'A.dproj'), path.join(folder, 'B.dproj')] }], file);
        assert.strictEqual(path.basename(target.project), 'B.dproj', 'the nearest project folder wins');
    });

    // Needs a Delphi IDE with BadgerPilot that has Broken.dproj of this folder open.
    const broken = process.env.BADGER_COMPILE_FOLDER;
    if (broken) {
        const file = vscode.Uri.file(path.join(broken, 'Shapes.pas'));
        const original = fs.readFileSync(file.fsPath);
        const compiled = () => vscode.languages.getDiagnostics(file).filter(item => /^dcc/.test(item.source));
        const replace = async (document, text, other) => {
            const edit = new vscode.WorkspaceEdit();
            const start = document.positionAt(document.getText().indexOf(text));
            edit.replace(file, new vscode.Range(start, start.translate(0, text.length)), other);
            assert.ok(await vscode.workspace.applyEdit(edit));
        };
        try {
            const document = await vscode.workspace.openTextDocument(file);
            await vscode.window.showTextDocument(document, { preview: false });
            await test('errors of the compiler are shown', async () => {
                await execute('badger.compile');
                const errors = await until('compiler errors', () => compiled().length >= 2 && compiled(), 60000);
                const codes = errors.map(item => item.code).sort();
                assert.ok(codes.includes('E2003') && codes.includes('E2010'), codes.join());
                const unknown = errors.find(item => item.code === 'E2003');
                assert.strictEqual(document.getText(unknown.range), 'NoSuchName');
                return codes.join(' ');
            });
            await picture('compiler');
            await test('saving compiles again and fixed errors disappear', async () => {
                await replace(document, 'Text := ASide;', 'Text := \'x\';');
                await replace(document, 'NoSuchName', 'ASide');
                await document.save();
                await until('errors gone', () => compiled().every(item => item.severity !== vscode.DiagnosticSeverity.Error)
                    && compiled().length > 0, 60000);
                return compiled().map(item => item.code).join(' ');
            });
        } finally {
            fs.writeFileSync(file.fsPath, original);
        }
    }

    await test('the server restarts on command', async () => {
        await execute('badger.restart');
        const api = await extension.activate();
        await until('running client', () => api.client() && api.client().state === 2);
        const found = await execute('vscode.executeDefinitionProvider', report.uri, at(report, 'TotalArea(Items)', 2));
        assert.ok(found.length > 0);
    });

    if (process.env.BADGER_SHOTS) {
        await execute('workbench.action.closeAllEditors');
        await execute('workbench.action.closeAuxiliaryBar');
        const editor = await vscode.window.showTextDocument(await open('Report.dpr'));
        const show = position => {
            editor.selection = new vscode.Selection(position, position);
            editor.revealRange(new vscode.Range(position, position), vscode.TextEditorRevealType.InCenter);
        };
        await sleep(2500);
        show(at(report, 'TotalArea(Items)', 2));
        await execute('editor.action.showHover');
        await sleep(1500);
        await picture('hover');
        show(at(report, 'Items[0].Describe', 'Items[0].'.length));
        await execute('editor.action.triggerSuggest');
        await sleep(1500);
        await picture('completion');
    }

    const failed = results.filter(r => !r.ok).length;
    const summary = results.map(r => r.line).join('\n') + `\n${results.length - failed} of ${results.length} passed\n`;
    fs.writeFileSync(path.join(process.env.BADGER_TEST_RUN, 'suite.log'), summary);
    if (failed) {
        throw new Error(`${failed} failed`);
    }
}

module.exports = { run };
