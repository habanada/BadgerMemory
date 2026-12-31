# BadgerMemory for VS Code

Delphi and FreePascal support through the language server `badger lsp`: definition, declaration,
implementation, references, completion, signature help, hover, rename, outline, workspace symbols, semantic
colouring, call and type hierarchy, syntax errors while typing and rule findings on open and save.

Identifiers are coloured by what they stand for; keywords, strings, comments and directives by the grammar of
the extension. Another installed Pascal grammar can take its place.

## Install

Build `badger.dproj`, then in this folder:

```
npm install
npm run package
code --install-extension badgermemory-win32-x64-1.0.0.vsix
```

The package contains `badger.exe`; the setting `badger.serverPath` selects another one.

## Settings

`badger.platform`, `badger.defines`, `badger.libraryPaths`, `badger.freePascal`, `badger.serverPath`.
The command "BadgerMemory: Restart Language Server" reads the project again.

## Test

`test\run.js` starts VS Code with a separate profile, opens a folder and calls the editor functions:

```
node test\run.js <folder for profile and results>
```
