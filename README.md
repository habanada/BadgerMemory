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

[Video: the VS Code extension](https://github.com/habanada/BadgerMemory/releases/download/v1.0.0/badgermemory-vscode.mp4) (94 s, no sound)

## Install

The [releases](https://github.com/habanada/BadgerMemory/releases) hold an archive with the program, the VS Code extension and
`install.ps1`; Delphi is not needed for it. Some security programs report single files (false positives): [VIRUSTOTAL.md](VIRUSTOTAL.md).
The archive is installed with:

```
powershell -ExecutionPolicy Bypass -File install.ps1
```

[INSTALL.md](INSTALL.md) describes this way, the build, the connection to coding agents with `badger setup` and the removal.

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
badger settings                         project settings that are applied
badger missing <file>                   unknown names and the units to add to the uses clause
badger errors [path]                    compile errors found without the compiler
badger api <type>                       what a class offers, inherited members included
badger changed                          check the files changed in git and the units that use them
badger tests [name]                     test units reached by the changed files or by a name
badger uses <file> <unit>               add a unit (--implementation for the implementation section)
badger patch <file> <patch>             exact replacements, encoding and line breaks kept
badger build <file.dproj>               build in the IDE, record errors, name earlier solutions
badger test <file.dproj>                build and run DUnitX tests, print totals and failures
badger signature <name> "<parameters>"  change a parameter list in overrides and calls (--value, --apply)
badger unused <file>                    units from which nothing is taken (--apply removes them)
badger complete <file> [type]           implementations, property accessors, interface methods
badger add <file> <type> "<decl>"       a member with its implementation (--target <body file>)
badger replace <file> <routine> <file>  one implementation by name
badger declare <file> <name> <line>     a local variable with its type (--target <type>)
badger extract <file> <from-to> <name>  statements into a method of their own
badger empty <file>                     methods that do nothing
badger forward <file>                   missing forward declarations of classes
badger dcu <file or folder>             interface of compiled units

badger index [<folder>]
badger rule "No exceptions across the DLL boundary"
badger decision "Sections are cached" --target TPEParser
badger notes [<name or file>]
badger forget <number>
badger history-import build.log         record the compiler errors of a build
badger history E2003
badger solved <number> "Added the unit to the uses clause"
```

For a virtual or interface method, `references`, `callers` and `impact` also list the other methods of the same
slot: the overridden declaration and every override or implementation. A rename changes all of them and is refused
if the method overrides one that is declared outside of the project.

Options: `--root <folder>`, `--db <file>`, `--max <lines per block>`, `--depth <n>`, `--fpc`,
`--platform <Win32|Win64>`, `--config <name>`, `--project <file.dproj>`.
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
| Quick fix | add the unit that declares an unknown name to the uses clause |
| Diagnostics | syntax errors while typing; rule findings on open and save; form findings |

Optional `initializationOptions`: `defines`, `libraryPaths`, `platform` (`Win32` or `Win64`), `configuration`,
`project`, `dcuTool`, `fpc`. The settings are read again when a project file changes.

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
`at`, `lint`, `missing`, `change_signature`, `unused_units`, `complete_code`, `add_member`, `replace_routine`,
`declare_variable`, `extract_method`, `remove_empty_methods`, `add_forwards`, `api`, `changed`, `tests`, `add_unit`, `patch`, `build_project`, `test_project`, `note_add`, `notes`, `note_remove`, `error_history`, `error_solved`, `error_import`.

## How a project is read

- Sources: all `.pas`, `.dpr`, `.dpk` (with `--fpc` or an `.lpi`/`.lpr`/`.lpk` in the folder also `.pp`, `.lpr`)
  below the project folder. Folders starting with a dot, `__history`, `__recovery` and `_dev` are skipped.
- Defines, search paths, include paths, unit scope names and unit aliases come from the `.dproj` files of the
  project (or from `.lpi` and `.lpk`), evaluated for one configuration and platform including option sets and
  `$(...)` variables. Without a choice, the configuration and platform that the projects have active apply.
  `badger settings` shows the result.
- The library path of the installed Delphi IDE and the sources of the installed Delphi (or of an installed
  FreePascal) resolve the run-time library and installed components.
- The index in `<project>\.badger\index.db` follows changed, new and deleted files.

## Compiled units without sources

A unit that is only present as `.dcu`, such as FireDAC or DUnitX in the Community Edition, is read through
`dcu32int.exe`, a build of DCU32INT (Alexei Hmelnov, zlib license) that handles the DCU format of the installed
compiler. The release archive contains it. It is not part of this repository: to make it, build `parser\dcu32int.dproj` of
[NativeLens-KBDCU](https://github.com/habanada/NativeLens-KBDCU) in the configuration `Experimental` (Win32) and copy
`bin\experimental\dcu32int.exe` to `bin\`. The VS Code package takes it from there. BadgerMemory looks for it beside `badger.exe`, in the environment
variable `BADGER_DCU_TOOL` and in the option `dcuTool`. The interface is reconstructed from the decompiler output
and cached in `%LOCALAPPDATA%\BadgerMemory\dcu`. Source files always take precedence.

This path is experimental: of the 1717 units of the Delphi 13 Win64 library, 1714 are converted and 1670 of those
parse without a message. Declarations can be missing, and there is no documentation and no implementation.

## Forms

The form files of a unit (`.dfm`, `.fmx`, `.lfm`, as text or binary) are read together with it:

- Component names, class names, properties, component references and event handlers in a form lead to their
  declarations.
- References of a method, field or class include the places in forms, and a rename changes them.
- A handler that a form names and its class does not declare is reported as an error at the form and at the class;
  a handler that is not published is reported as a warning.

A binary form is checked, but names that occur in one cannot be renamed until it is saved as text.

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
mostly members of variants, compiler constructs without a declaration and declarations that compiled units do
not reveal.

## Rules of `badger lint`

`leak-without-finally`, `create-inside-try`, `update-without-finally`, `swallowed-exception`, `empty-finally`,
`pointer-truncation`, `unknown-rtl-name`, `nested-loop-variable`, `destructor-without-override`,
`destructor-without-inherited`, `directive-in-comment`, `mixed-line-endings`, `with-statement`, `exception-not-raised`, `format-args`, `setter-recursion`, `self-assignment`,
`ifthen-side-effect`, `sizeof-pointer`, `except-handler-order`, `constructor-on-instance`,
`pos-arguments-swapped`, `raise-in-finally`, and syntax errors.
An `except` block that holds a comment counts as intended.

## Limits

- BadgerMemory is not a compiler: type errors in computed expressions and in generic code are not reported. The VS Code extension can show the messages of
  the Delphi compiler instead.
- Overloads are chosen by the number and the basic types of the arguments, not by every rule of the compiler.
- A library without sources needs `dcu32int.exe`; without it, names that lead into it stay unresolved.
- Names in inline assembler are not resolved.
- References to a common name search every file that contains it and take a few seconds in a large project.

## License

MIT, see [LICENSE](LICENSE).

## Errors without the compiler

Reported in the editor while typing, by `badger errors` and by `badger lint`:

- names without a declaration, including unknown values of an enumeration and unknown names behind `inherited`,
- calls with a number of arguments that no declaration accepts,
- literals and variables of a type that does not fit an assignment, an operator, a parameter or a `case`,
- conditions that are not Boolean, assignments to a routine, constants passed to `var` parameters and `raise` of
  something that is no object,
- `override` without a virtual method in an ancestor, and interface methods that a class lacks.

A finding is made only where everything that could declare a name is known, so some errors of the compiler stay
unreported: files with syntax errors or with unknown units, FreePascal files and most computed expressions are not
judged. Types are not checked inside `with` statements, and classes with an ancestor read from a compiled unit are not
checked for `override` and interface methods.

The syntax tree of a single file shows further errors, which need no other unit: a method without an implementation or
without a declaration, a heading that differs from its declaration, names declared twice, a missing `overload`,
`Break` and `Continue` outside of a loop, `Exit` with a value in a procedure, assignments to a loop variable or an
untyped constant and repeated case labels. These are not judged while the file has syntax errors.

A block that lacks its `end` is reported at the heading of the next routine, together with the name of the routine
that is not closed; the routines behind it are read as usual. An unclosed comment or conditional block hides the rest
of the file.

## Refactorings

Both show their changes first and write only with `--apply`. Compile afterwards.

`badger signature TFoo.Bar "A: Integer; B: string = ''" --value B=Name` rewrites the declaration, the implementation,
the overrides and every call; parameters are matched by name. It refuses overloaded routines, event handlers named in
a form, uses of the routine as a value, a new parameter without a value and the removal of a parameter that the body
uses.

`badger unused <file>` keeps units that can act without being named: compiled units, units with an initialization
section, helpers, operators, linked objects or resources, FireDAC units and units of components on the form. Files with
syntax errors, unresolved names or conditional directives are refused.

## Writing code

These commands show the changes and write them with `--apply`; in the editor, declaring a variable, writing missing
implementations and extracting the selected lines are quick fixes (`Ctrl+.`).

`extract` takes complete statements of one block. It refuses statements with `Exit`, `Break`, `Continue`, `Result`,
`inherited` or `with`, and variables declared inside the lines that are used behind them. `empty` keeps published,
virtual, overriding and overloaded methods, methods with a comment, methods of classes that implement interfaces and
everything that something refers to.

## Goals, tasks and rules

What has to survive a long session is kept in `.badger/index.db` of the project. The folder ignores itself, so it
stays out of git without a change to the repository.

```
badger goal "Importer reads every file" --keep-going
badger task "Cover broken input"
badger rule "No with statements" --forbid "\bwith\b.+\bdo\b"
badger rule "Licence header" --require "SPDX-License-Identifier" --files "src\*.pas"
badger rule "No comments in new code" --forbid "\S" --in comments
badger rule "The reference sources are read only" --protect "reference\*;!reference\notes\*"
badger rule "Run the tests" --at done
badger handoff "Reader done and tested, writer open"
badger status
badger check
badger done 2
```

| Option | Effect |
|---|---|
| `--forbid <regex>` | no line may match |
| `--in comments\|code\|strings` | restricts `--forbid` to that part of a Pascal source |
| `--require <regex>` | the file has to match |
| `--files <masks>` | the files of the rule, `;` separated, `!` takes files out again; default: Pascal sources |
| `--protect <masks>` | files that must not be written |
| `--at done` | no check; asked for before the work counts as finished |
| `--command <regex>` | shell commands that match are refused before they run, case ignored |

A rule without a pattern or mask is a reminder only. Files that git ignores and protected files are not checked for
content. `badger check` reports
everything that breaks a rule, including changed files that are protected, and exits with 1. `badger changed` and the
hooks report only what is new since the last commit, so an old violation is not handed to an unrelated change. A
`handoff` says where the work stands; only the newest one is shown at the start of a session.

With `--global` a rule holds in every repository and every project with a memory. These rules are kept in
`%APPDATA%\BadgerMemory` (environment variable `BADGER_HOME` names another folder). A project switches one off with
`badger rule --off <n>` and on again with `--on`. A comment that carries a licence header at the top of a file does not
count for `--in comments`.

```
badger rule "Every source file names its licence" --require "SPDX-License-Identifier" --global
badger rule "No forced push" --command "git push\b.*(--force|-f)\b" --global
badger notes --global
badger forget 2 --global
```

A command rule sees the text of the command only; a script that the command runs is not looked into.

## Hooks of a coding agent

`badger hook` reads the JSON of a hook event on standard input and answers in the form that coding agents
read:

| Event | Answer |
|---|---|
| `SessionStart` | the commands, instruction files of the project (paths), goals, open tasks, the last handoff, rules, decisions and open build errors; also after a compaction |
| `UserPromptSubmit` | the open goals and the next tasks, when they changed |
| `PreToolUse` of an editing tool | refusal of a protected file; otherwise the rules for the file, once per session |
| `PreToolUse` of a shell tool | refusal of a command that a rule forbids |
| `PostToolUse` of an editing tool | errors in the written Pascal file, found without a compiler, and newly broken rules |
| `PostToolUse` of a command | earlier solutions of compiler errors in its output |
| `Stop` | with a `--keep-going` goal and open tasks, the request to go on; after edits, the `--at done` checks |

`Stop` never loops: a second attempt without a finished or a new task in between is let through. The hooks stay silent
where there is nothing to report, and long entries are shortened to keep the context small. Protection covers editing
tools; a file written by a shell command shows up in `badger check` and `badger changed`. A configuration entry for one event:

```json
{ "hooks": { "SessionStart": [ { "hooks": [ { "type": "command", "command": "C:/tools/badger.exe hook" } ] } ] } }
```

A patch for `badger patch` consists of blocks of `<<<<`, the old lines, `====`, the new lines and `>>>>`; every old
text has to occur exactly once. Only whole lines match. The encoding and the line break of each line are kept; a text
that the encoding of the file cannot hold is refused.
