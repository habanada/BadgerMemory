# BadgerMemory

Code intelligence and project memory for Delphi and FreePascal sources. One program, `badger.exe`, with its own
parser and resolver:

- **Command line:** shows the relevant part of a project instead of whole files: the declaration and
  implementation of a method, its callers, the effect of a change, the dependencies of a unit.
- **Language server (LSP):** definition, references, completion, rename and more for any editor with LSP support.
- **MCP server:** the same answers as tools for coding agents.
- **Memory:** notes, architecture decisions, project rules and compiler errors with their solutions, stored in
  SQLite next to the sources. An entry about a symbol is marked as stale when that code changes.

No compiler is needed to read a project.

## Build

Open `badger.dproj` in Delphi 13 and build for Win64 (other Delphi versions are untested). The program is written to `bin\badger.exe`. SQLite is
linked in through FireDAC; no DLL is required.

The tests are in `tests\MemoryRunner.dproj` (DUnitX).

## Command line

Commands work on the project of the current folder: the nearest folder that holds `.badger` or `.git`, or the
folder given with `--root`.

```
badger context TNativePEParser          declaration and implementation
badger context TNativePEParser.Parse
badger find Import                      names and signatures that contain the text
badger references TFoo.Bar              every use, resolved by type
badger callers ParseImports
badger callees ParseImports
badger impact TPESection --depth 3      users, their users and derived types
badger hierarchy TPEParser
badger dependencies NativePE.Loader
badger outline NativePE.Loader
badger at src\Main.pas:120:14           what the name at a position stands for
badger lint [<file or folder>]

badger index [<folder>]
badger rule "No exceptions across the DLL boundary"
badger decision "Sections are cached" --target TPEParser
badger notes [<name or file>]
badger forget <number>
badger history-import build.log         record the compiler errors of a build
badger history E2003
badger solved <number> "Added the unit to the uses clause"
```

Options: `--root <folder>`, `--db <file>`, `--max <lines per block>`, `--depth <n>`, `--fpc`.
Exit code: 0 ok, 1 nothing found, 2 wrong call or error.

## Language server

```
badger lsp
```

The server speaks LSP on standard input and output. The workspace folder of the client is the project. For VS Code
there is an extension in [editors/vscode](editors/vscode/README.md); other editors need only their LSP client.

| Area | Requests |
|---|---|
| Navigation | definition, declaration, type definition, implementation, references, document highlight |
| Editing | completion, signature help, hover with XML documentation, rename with prepare |
| Structure | document symbols, workspace symbols, folding ranges, semantic tokens |
| Hierarchies | call hierarchy, type hierarchy |
| Diagnostics | syntax errors while typing; rule findings on open and save |

Optional `initializationOptions`: `defines`, `libraryPaths`, `platform` (`Win32` or `Win64`), `fpc`.

## MCP server

```json
{
  "mcpServers": {
    "badgermemory": {
      "command": "C:\\path\\to\\badger.exe",
      "args": ["mcp", "--root", "C:\\path\\to\\project"]
    }
  }
}
```

Tools: `context`, `find`, `references`, `callers`, `callees`, `impact`, `hierarchy`, `dependencies`, `outline`,
`at`, `lint`, `note_add`, `notes`, `note_remove`, `error_history`, `error_solved`, `error_import`.

## How a project is read

- Sources: all `.pas`, `.dpr`, `.dpk` (with `--fpc` or an `.lpi`/`.lpr`/`.lpk` in the folder also `.pp`, `.lpr`)
  below the project folder. Folders starting with a dot, `__history`, `__recovery` and `_dev` are skipped.
- Defines, search paths and unit scope names come from the `.dproj` files of the project.
- The sources of the installed Delphi (or of an installed FreePascal) resolve the run-time library.
- Conditional compilation is evaluated for one platform, Win64 unless chosen otherwise.
- The index in `<project>\.badger\index.db` follows changed, new and deleted files.

## Language coverage

Delphi up to version 13, including multiline string literals, the conditional operator `if .. then .. else`,
`is not` and `not in`, inline variables, generics, attributes, anonymous methods, class and record helpers and
inline assembler. FreePascal in its `fpc`, `objfpc`, `delphi`, `tp` and `macpas` modes.

Measured with `badger parse`:

| Tree | Files | Lines | Files with messages | Time |
|---|---|---|---|---|
| Delphi 13 sources | 1749 | 2.8 million | 5, missing include files and platform code | 7 s |
| FreePascal 3.2.2 sources | 4511 | 3.7 million | 118, mostly missing include files and other platforms | 20 s |

`badger coverage <folder>` reports the share of identifiers that lead to a declaration. It counts every identifier
of the active source. On application projects of some hundred files it is 99.8 to 99.9 percent. What remains is
mostly members of variants, compiler constructs without a declaration and libraries whose sources are not
installed (the Community Edition has none of FireDAC and DUnitX).

## Rules of `badger lint`

`leak-without-finally`, `create-inside-try`, `update-without-finally`, `swallowed-exception`, `empty-finally`,
`pointer-truncation`, `unknown-rtl-name`, `nested-loop-variable`, `destructor-without-override`,
`destructor-without-inherited`, `directive-in-comment`, `mixed-line-endings`, `with-statement`, and syntax errors.
An `except` block that holds a comment counts as intended.

## Limits

- BadgerMemory is not a compiler: type errors and undeclared identifiers are not reported as diagnostics.
- Overloads are chosen by the number and the basic types of the arguments, not by every rule of the compiler.
- A library without sources cannot be read; names that lead into it stay unresolved.
- Names in inline assembler and in form files (`.dfm`, `.lfm`) are not resolved; a rename does not change form
  files.
- References to a common name search every file that contains it and take a few seconds in a large project.

## License

MIT, see [LICENSE](LICENSE).
