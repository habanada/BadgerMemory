# Reading a Delphi project with BadgerMemory

For agents and scripts. `badger.exe` answers questions about Pascal sources without loading whole units; see
`README.md` for all commands and the MCP configuration.

## Before reading code

| Question | Command |
|---|---|
| What is in this type, method or unit? | `badger context <name>` |
| Where is something that is named like this? | `badger find <text>` |
| Who uses it? | `badger references <name>`, `badger callers <routine>` |
| What breaks if it changes? | `badger impact <name>` |
| Which units are connected? | `badger dependencies <unit>` |
| What was decided or learned before? | `badger notes [<name>]`, `badger history [<code or text>]` |
| Which defines and paths apply? | `badger settings` |

Names are written as in the source, `TFoo` or `TFoo.Bar`.

## While working

- After changing a file, `badger lint <file>` reports syntax errors, common mistakes and event handlers that a
  form names but the class lacks, without a compiler. A clean result does not prove that the project compiles.
- After a failed build, `badger history-import <log>` records the errors; after the fix,
  `badger solved <number> "<what solved it>"`. Before fixing, `badger history <code>` shows earlier solutions.
- A decision or rule that is not visible in the code is recorded with `badger decision` or `badger rule`, with
  `--target <name>` if it concerns one declaration. An entry marked `stale` has to be checked against the code
  before it is relied on.

## Building and testing this repository

The projects are `badger.dproj` and `tests\MemoryRunner.dproj` (DUnitX, NUnit XML report), platform Win64.
Sources are UTF-8 with CRLF line ends and carry the SPDX header.

```
src\lang     lexer, preprocessor, syntax tree, parser
src\index    model of a unit, workspace, resolver, editor features, rules, store
src\server   language server and MCP server
src          the text commands
```
