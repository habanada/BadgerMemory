{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Connects the program to the coding agents of the user: the hooks in their configuration and a skill that says how
// to use it. Entries of other tools are left as they are, and without AApply nothing is written.
unit BadgerMemory.Setup;

interface

// AAgent names one of the two supported agents or is empty for every one that has a configuration folder. AExe is
// the program the hooks call. The result says what was done or, without AApply, what would be.
function SetupAgents(const AExe, AAgent: string; AApply, ARemove: Boolean): string;

implementation

uses
  System.SysUtils, System.StrUtils, System.IOUtils, System.JSON, System.RegularExpressions, System.Generics.Collections;

type
  TEvent = record
    Name, Matcher: string;
  end;

  TAgent = record
    Name: string;
    Folder: string;
    Settings: string;   // the file with the hooks, below the folder
    Writing: string;    // matcher of the tools that write and run commands
    After: string;
  end;

const
  Marker = '<!-- written by badger setup -->';

  Skill: array[0..36] of string = (
    '---',
    'name: badgermemory',
    'description: Use when reading, searching or changing Delphi or FreePascal sources, and at the start of any task ' +
      'with several steps: find declarations, callers and the effect of a change without reading whole files, check ' +
      'changed files without a compiler, keep goals, tasks, rules and decisions of a project across sessions.',
    '---',
    Marker,
    '',
    '# BadgerMemory',
    '',
    '`{exe}` answers questions about a Pascal project. Run it in the project folder or pass `--root <folder>`.',
    '',
    '## Instead of reading whole files',
    '',
    '- `context <name>`: declaration and body of a type or method',
    '- `find <text>`: names that contain the text',
    '- `references <name>`, `callers <name>`, `impact <name>`: where it is used',
    '- `api <type>`: what a class offers',
    '- `changed`, `tests`: check what was changed and which tests reach it',
    '- `help`: every command',
    '',
    'A clean result does not prove that the project compiles.',
    '',
    '## Work that spans many steps',
    '',
    '- `status` shows goals, tasks, rules and the last handoff.',
    '- `goal <text>`, `task <text>`, `done <number>`: keep them current.',
    '- `handoff <text>`: where the work stands, before a session ends with open work.',
    '- `decision <text> --target <name>`: why something is the way it is.',
    '',
    '## Rules',
    '',
    '`rule <text>` records a rule of the project. Add `--forbid <regex>` (with `--in comments|code|strings`),',
    '`--require <regex>`, `--files <masks>`, `--protect <masks>`, `--command <regex>` or `--at done` so that it is',
    'checked and not only remembered. `--global` makes it hold in every project; record such a rule only when the',
    'user asks for it. `check` lists what breaks the rules.',
    '',
    'Never remove or switch off a rule to get past a refusal.',
    '');

function HomeFolder(const AVariable, AName: string): string;
begin
  Result := GetEnvironmentVariable(AVariable);
  if Result = '' then
    Result := TPath.Combine(GetEnvironmentVariable('USERPROFILE'), AName);
end;

function Agents: TArray<TAgent>;
begin
  SetLength(Result, 2);
  Result[0].Name := 'claude';   // hook-ignore
  Result[0].Folder := HomeFolder('CLAUDE_CONFIG_DIR', '.claude');   // hook-ignore
  Result[0].Settings := 'settings.json';
  Result[0].Writing := 'Edit|Write|MultiEdit|Bash|PowerShell';
  Result[0].After := 'Edit|Write|MultiEdit|Bash|PowerShell|mcp__badgerpilot__build';
  Result[1].Name := 'codex';   // hook-ignore
  Result[1].Folder := HomeFolder('CODEX_HOME', '.codex');   // hook-ignore
  Result[1].Settings := 'hooks.json';
  Result[1].Writing := 'apply_patch|Bash';
  Result[1].After := 'apply_patch|Bash';
end;

// A command of an earlier setup, whatever folder the program was in then.
function IsOwn(AHook: TJSONValue): Boolean;
begin
  var Command := AHook.GetValue<string>('command', '');
  Result := TRegEx.IsMatch(Command, '\bbadger(\.exe)?["'']?\s+hook\s*$', [roIgnoreCase]);
end;

function Member(AObject: TJSONObject; const AName: string): TJSONValue;
begin
  var Pair := AObject.Get(AName);
  if Pair = nil then
    Result := nil
  else
    Result := Pair.JsonValue;
end;

// Takes the hooks of this program out of the entries of one event; an entry without another hook goes with them.
procedure Strip(AEntries: TJSONArray);
begin
  for var I := AEntries.Count - 1 downto 0 do
  begin
    var Hooks: TJSONArray;
    if not AEntries.Items[I].TryGetValue<TJSONArray>('hooks', Hooks) then
      Continue;
    var Taken := False;
    for var J := Hooks.Count - 1 downto 0 do
      if IsOwn(Hooks.Items[J]) then
      begin
        Hooks.Remove(J).Free;
        Taken := True;
      end;
    if Taken and (Hooks.Count = 0) then
      AEntries.Remove(I).Free;
  end;
end;

// Brings the hooks of one configuration into the wanted state. False if the configuration cannot be understood.
function Configure(ARoot: TJSONObject; const AAgent: TAgent; const ACommand: string; ARemove: Boolean): Boolean;
var
  Events: array[0..4] of TEvent;
begin
  Events[0].Name := 'SessionStart';
  Events[1].Name := 'UserPromptSubmit';
  Events[2].Name := 'PreToolUse';
  Events[2].Matcher := AAgent.Writing;
  Events[3].Name := 'PostToolUse';
  Events[3].Matcher := AAgent.After;
  Events[4].Name := 'Stop';

  var Value := Member(ARoot, 'hooks');
  if (Value <> nil) and not (Value is TJSONObject) then
    Exit(False);
  var Hooks := TJSONObject(Value);
  if Hooks = nil then
  begin
    if ARemove then
      Exit(True);
    Hooks := TJSONObject.Create;
    ARoot.AddPair('hooks', Hooks);
  end;
  for var Event in Events do
  begin
    var Found := Member(Hooks, Event.Name);
    if (Found <> nil) and not (Found is TJSONArray) then
      Exit(False);
    var Entries := TJSONArray(Found);
    if Entries <> nil then
      Strip(Entries);
    if not ARemove then
    begin
      if Entries = nil then
      begin
        Entries := TJSONArray.Create;
        Hooks.AddPair(Event.Name, Entries);
      end;
      var Hook := TJSONObject.Create;
      Hook.AddPair('type', 'command');
      Hook.AddPair('command', ACommand);
      Hook.AddPair('timeout', TJSONNumber.Create(30));
      var List := TJSONArray.Create;
      List.AddElement(Hook);
      var Entry := TJSONObject.Create;
      if Event.Matcher <> '' then
        Entry.AddPair('matcher', Event.Matcher);
      Entry.AddPair('hooks', List);
      Entries.AddElement(Entry);
    end
    else if (Entries <> nil) and (Entries.Count = 0) then
      Hooks.RemovePair(Event.Name).Free;
  end;
  if ARemove and (Hooks.Count = 0) then
    ARoot.RemovePair('hooks').Free;
  Result := True;
end;

function SetupHooks(const AAgent: TAgent; const AExe: string; AApply, ARemove: Boolean): string;
begin
  var FileName := TPath.Combine(AAgent.Folder, AAgent.Settings);
  var Existed := TFile.Exists(FileName);
  if ARemove and not Existed then
    Exit(Format('%s: no hooks to remove'#10, [AAgent.Name]));
  var Text := '{}';
  if Existed then
    Text := TFile.ReadAllText(FileName, TEncoding.UTF8);
  var Parsed := TJSONObject.ParseJSONValue(Text.TrimLeft([#$FEFF]));
  try
    // A file that is not understood stays untouched.
    if not (Parsed is TJSONObject) then
      Exit(Format('%s: %s is no JSON object and was left as it is'#10, [AAgent.Name, FileName]));
    var Command := AExe.Replace('\', '/');
    // The first agent runs hooks in a shell; a path with spaces needs the quotes everywhere.
    if Command.Contains(' ') or (AAgent.Settings = 'settings.json') then
      Command := '"' + Command + '"';
    Command := Command + ' hook';
    var Before := Parsed.ToJSON;
    if not Configure(TJSONObject(Parsed), AAgent, Command, ARemove) then
      Exit(Format('%s: the hooks in %s have an unknown form and were left as they are'#10, [AAgent.Name, FileName]));
    if Parsed.ToJSON = Before then
      Exit(Format('%s: hooks in %s are up to date'#10, [AAgent.Name, FileName]));
    if not AApply then
      Exit(Format('%s: would %s the hooks in %s'#10, [AAgent.Name, IfThen(ARemove, 'remove', 'set'), FileName]));
    ForceDirectories(AAgent.Folder);
    // The state before the first change is kept.
    var Backup := FileName + '.before-badger';
    if Existed and not TFile.Exists(Backup) then
      TFile.Copy(FileName, Backup);
    TFile.WriteAllBytes(FileName, TEncoding.UTF8.GetBytes(Parsed.Format(2) + #10));
    Result := Format('%s: %s the hooks in %s'#10, [AAgent.Name, IfThen(ARemove, 'removed', 'set'), FileName]);
  finally
    Parsed.Free;
  end;
end;

function SetupSkill(const AAgent: TAgent; const AExe: string; AApply, ARemove: Boolean): string;
begin
  var Folder := TPath.Combine(AAgent.Folder, 'skills\badgermemory');
  var FileName := TPath.Combine(Folder, 'SKILL.md');
  var Existing := '';
  if TFile.Exists(FileName) then
  begin
    Existing := TFile.ReadAllText(FileName, TEncoding.UTF8);
    // Without the marker the file is somebody's own.
    if not Existing.Contains(Marker) then
      Exit(Format('%s: the skill %s was written by hand and stays'#10, [AAgent.Name, FileName]));
  end;
  if ARemove then
  begin
    if Existing = '' then
      Exit('');
    if AApply then
    begin
      TFile.Delete(FileName);
      if TDirectory.IsEmpty(Folder) then
        TDirectory.Delete(Folder);
    end;
    Exit(Format('%s: %s the skill %s'#10, [AAgent.Name, IfThen(AApply, 'removed', 'would remove'), FileName]));
  end;
  var Wanted := string.Join(#10, Skill).Replace('{exe}', AExe);
  if Existing.TrimLeft([#$FEFF]) = Wanted then
    Exit(Format('%s: the skill is up to date'#10, [AAgent.Name]));
  if AApply then
  begin
    ForceDirectories(Folder);
    TFile.WriteAllBytes(FileName, TEncoding.UTF8.GetBytes(Wanted));
  end;
  Result := Format('%s: %s the skill %s'#10, [AAgent.Name, IfThen(AApply, 'wrote', 'would write'), FileName]);
end;

function SetupAgents(const AExe, AAgent: string; AApply, ARemove: Boolean): string;
begin
  if (AAgent <> '') and not MatchText(AAgent, ['claude', 'codex']) then   // hook-ignore
    raise EArgumentException.Create('--agent knows "claude" and "codex"');   // hook-ignore
  Result := '';
  var Handled := 0;
  for var Agent in Agents do
  begin
    if (AAgent <> '') and not SameText(AAgent, Agent.Name) then
      Continue;
    // Without a name only agents that are there are connected.
    if (AAgent = '') and not TDirectory.Exists(Agent.Folder) then
      Continue;
    Inc(Handled);
    Result := Result + SetupHooks(Agent, AExe, AApply, ARemove) + SetupSkill(Agent, AExe, AApply, ARemove);
  end;
  if Handled = 0 then
    Exit('no coding agent found; name one with --agent claude or --agent codex'#10);   // hook-ignore
  if not AApply then
    Result := Result + 'Nothing was written. Run again with --apply.'#10
  else if not ARemove then
    Result := Result + 'Start a new session of the agent; one that asks for it has to trust the hooks first (/hooks).'#10 +
      'MCP tools are optional: register "' + AExe + '" with the argument "mcp".'#10;
end;

end.
