# BadgerMemory for VS Code

Delphi and FreePascal support through the language server `badger lsp`: definition, declaration,
implementation, references, completion, signature help, hover, rename, outline, workspace symbols, semantic
colouring, call and type hierarchy, syntax errors while typing and rule findings on open and save. On a name without a declaration, the quick fix
(`Ctrl+.`) adds the unit that declares it to the uses clause. Unknown names, wrong numbers of arguments and
incompatible assignments are reported while typing; the compiler remains the authority. Quick fixes also declare
a missing variable, write missing implementations and turn the selected statements into a method.

Form files (`.dfm`, `.fmx`, `.lfm`) take part: definition, hover, references and rename work from a form and reach
into it, and missing event handlers are reported.

Identifiers are coloured by what they stand for; keywords, strings, comments and directives by the grammar of
the extension. Another installed Pascal grammar can take its place.

## Install

The [release archive](https://github.com/habanada/BadgerMemory/releases) installs the program and this extension with
`install.ps1`. To build it from the sources instead, build `badger.dproj`, then in this folder:

```
npm install
npm run package
code --install-extension badgermemory-win32-x64-1.0.0.vsix
```

The package contains `badger.exe`; the setting `badger.serverPath` selects another one. If `bin\dcu32int.exe` exists
when the package is built, it is included (DCU32INT by Alexei Hmelnov, `DCU32INT-LICENSE.txt`), and units without
sources are read without any setting.

## Compiler messages

With the Delphi IDE running and BadgerPilot installed, the
extension shows the errors, warnings and hints of the compiler. It compiles the project that contains a file after
saving it, or only on the command "BadgerMemory: Compile Project in Delphi IDE". The command offers to add the
project to the project group of the IDE if it is not open there.

## Settings

`badger.platform`, `badger.configuration`, `badger.project`, `badger.defines`, `badger.libraryPaths`,
`badger.freePascal`, `badger.serverPath`, `badger.dcuTool` (only for another reader of compiled units), `badger.compile` (`onSave` or
`manual`), `badger.badgerPilotPath`.
The command "BadgerMemory: Restart Language Server" reads the project again.

## Test

`test\run.js` starts VS Code with a separate profile, opens a folder and calls the editor functions:

```
node test\run.js <folder for profile and results>
```

With the environment variable `BADGER_COMPILE_FOLDER` set to a folder that holds a project `Broken.dproj` with a
unit `Shapes.pas` containing compile errors, open in the IDE, the compiler messages are tested too.
