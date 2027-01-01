# Installation

## From a release

Download `BadgerMemory-<version>-win64.zip` from the [releases](https://github.com/habanada/BadgerMemory/releases), extract it and run in that folder:

```
powershell -ExecutionPolicy Bypass -File install.ps1
```

It copies the program to `%LOCALAPPDATA%\Programs\BadgerMemory`, adds that folder to the search path of the user and installs the VS Code extension. `-Agents` also connects the coding agents (section 2), `-Uninstall` removes everything again, `-WhatIf` only shows the steps. Delphi is not needed for this way.

## Requirements

| Need | Used for |
|---|---|
| Windows, 64 bit | the program |
| Delphi 13 (the Community Edition is enough) | building it; other versions are untested |
| Git | getting the sources; rules use it to skip ignored files and to report only new violations |
| [BadgerPilot](https://github.com/habanada/BadgerPilot), optional | `badger build` and `badger test` |
| `dcu32int.exe`, optional | units without sources, see "Compiled units without sources" in the README |

## 1. Build

```
git clone https://github.com/habanada/BadgerMemory.git
```

Open `badger.dproj` in the IDE, choose the platform Windows 64-bit and build the project. The result is
`bin\badger.exe`. It needs no further files.

The program can stay where it is. To call it as `badger` from any folder, add its folder to the search path of the
user (PowerShell, in the folder of the sources) and open a new terminal:

```
[Environment]::SetEnvironmentVariable('Path', [Environment]::GetEnvironmentVariable('Path', 'User') + ";$PWD\bin", 'User')
```

## 2. Connect the coding agents

```
bin\badger.exe setup            shows what would change
bin\badger.exe setup --apply    writes it
```

Without `--agent`, every agent with a configuration folder is connected.

| Agent | Option | Folder (variable that names another one) |
|---|---|---|
| Claude Code | `--agent claude` | `%USERPROFILE%\.claude` (`CLAUDE_CONFIG_DIR`) | <!-- hook-ignore -->
| Codex | `--agent codex` | `%USERPROFILE%\.codex` (`CODEX_HOME`) | <!-- hook-ignore -->

`setup` does two things for each:

- It adds the hooks to `settings.json` or `hooks.json`. Other entries stay. The file as it was before the first
  change is kept beside it with the ending `.before-badger`.
- It writes the skill `skills\badgermemory\SKILL.md`. A skill of that name that was written by hand stays.

Then start a new session of the agent. An agent that asks to trust new hooks does so with `/hooks`.

MCP tools are optional, because the command line covers the same. To register them, add a server with the command
`bin\badger.exe` (full path) and the argument `mcp`.

## 3. First steps in a project

Run these in the folder of the project:

```
badger status
badger rule "No with statements" --forbid "\bwith\b" --in code
badger check
```

`.badger` holds the memory of the project and ignores itself in git. Rules for all projects are recorded with
`--global`; see "Goals, tasks and rules" in the README.

## Editor support

The folder `editors\vscode` holds an extension for VS Code; its README describes how to package and install it.

## Update

Pull the sources, build `badger.dproj` again and run `badger setup --apply`. Close the editor or agent that runs the
program if the build cannot replace `bin\badger.exe`.

## Removal

```
badger setup --remove --apply
```

This takes the hooks and the skill written by `setup` out again. The memories stay: delete `.badger` in a project and
`%APPDATA%\BadgerMemory` to remove them too.

## Problems

| Symptom | Cause and remedy |
|---|---|
| Nothing happens in the agent | The session is older than the setup: start a new one, or trust the hooks with `/hooks` |
| The hooks report that the program is missing | It was moved: run `setup --apply` from the new place |
| `no coding agent found` | The configuration folder does not exist yet: name the agent with `--agent` |
| A settings file "was left as it is" | It is no valid JSON: repair it and run `setup --apply` again |
| A command is refused | A rule with `--command` matches it; `badger notes --global` and `badger status` show the rules |
