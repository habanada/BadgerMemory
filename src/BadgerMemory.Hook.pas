{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// The hooks of a coding agent: the event arrives as JSON on standard input, the answer is JSON for the agent. A hook
// never fails and says nothing when it has nothing to say.
unit BadgerMemory.Hook;

interface

// Everything on standard input, read as UTF-8.
function ReadStandardInput: string;
// The answer to one event, empty if there is nothing to say.
function HookAnswer(const AInput: string): string;
procedure RunHook;

implementation

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.IOUtils, System.StrUtils, System.JSON,
  System.RegularExpressions, System.Generics.Collections, BadgerMemory.Workspace, BadgerMemory.Lint,
  BadgerMemory.Store, BadgerMemory.Knowledge, BadgerMemory.Tools;

const
  MaxLines = 15;
  // A goal that keeps the agent working holds it back at most this often in one session.
  MaxHolds = 100;

function ReadStandardInput: string;
var
  Buffer: array[0..4095] of Byte;
begin
  var Stream := TBytesStream.Create;
  var Input := THandleStream.Create(GetStdHandle(STD_INPUT_HANDLE));
  try
    var Count := Input.Read(Buffer, SizeOf(Buffer));
    while Count > 0 do
    begin
      Stream.Write(Buffer, Count);
      Count := Input.Read(Buffer, SizeOf(Buffer));
    end;
    Result := TEncoding.UTF8.GetString(Stream.Bytes, 0, Stream.Size);
  finally
    Input.Free;
    Stream.Free;
  end;
end;

function Context(const AEvent, AContext: string): string;
begin
  var Output := TJSONObject.Create;
  try
    var Specific := TJSONObject.Create;
    Specific.AddPair('hookEventName', AEvent);
    Specific.AddPair('additionalContext', AContext);
    Output.AddPair('hookSpecificOutput', Specific);
    Result := Output.ToJSON;
  finally
    Output.Free;
  end;
end;

function Hold(const AReason: string): string;
begin
  var Output := TJSONObject.Create;
  try
    Output.AddPair('decision', 'block');
    Output.AddPair('reason', AReason);
    Result := Output.ToJSON;
  finally
    Output.Free;
  end;
end;

// A folder with a Pascal project: it has project files at its top or, in a repository, one level below.
function PascalProject(const AFolder: string): Boolean;

  function Holds(const APath: string): Boolean;
  begin
    Result := (Length(TDirectory.GetFiles(APath, '*.dproj')) > 0) or (Length(TDirectory.GetFiles(APath, '*.lpi')) > 0);
  end;

begin
  if not TDirectory.Exists(AFolder) then
    Exit(False);
  if Holds(AFolder) then
    Exit(True);
  if not TDirectory.Exists(TPath.Combine(AFolder, '.git')) and
    not TDirectory.Exists(TPath.Combine(AFolder, '.badger')) then
    Exit(False);
  for var Folder in TDirectory.GetDirectories(AFolder) do
    if Holds(Folder) then
      Exit(True);
  Result := False;
end;

// The nearest folder at or above a path that holds an index or a repository, empty if there is none.
function RootOf(const APath: string): string;
begin
  Result := ExtractFileDir(APath);
  while (Result <> '') and not TFile.Exists(TPath.Combine(Result, '.badger\index.db')) and
    not TDirectory.Exists(TPath.Combine(Result, '.git')) and not TFile.Exists(TPath.Combine(Result, '.git')) do
  begin
    var Parent := ExtractFileDir(Result);
    if SameText(Parent, Result) then
      Exit('');
    Result := Parent;
  end;
end;

function HasMemory(const ARoot: string): Boolean;
begin
  Result := (ARoot <> '') and TFile.Exists(TPath.Combine(ARoot, '.badger\index.db'));
end;

// Rules are looked at in a project with a memory, and everywhere in a repository if the user has rules.
function Governed(const ARoot: string): Boolean;
begin
  Result := HasMemory(ARoot) or (ARoot <> '') and (GlobalRules <> nil);
end;

// The files a tool call writes: one for the editing tools, several for a patch.
function WrittenFiles(AInput: TJSONValue; const AFolder: string): TArray<string>;
begin
  Result := nil;
  var Name := AInput.GetValue<string>('tool_name', '');
  if MatchText(Name, ['Edit', 'Write', 'MultiEdit']) then
  begin
    var FileName := AInput.GetValue<string>('tool_input.file_path', '');
    if FileName <> '' then
      Result := [FileName];
  end
  else if SameText(Name, 'apply_patch') then
    for var Match in TRegEx.Matches(AInput.GetValue<string>('tool_input.command', ''),
      '^\*\*\* (?:Add File|Update File|Move to): (.+?)\s*$', [roMultiLine]) do
      Result := Result + [Match.Groups[1].Value];
  for var I := 0 to High(Result) do
  begin
    Result[I] := Result[I].Replace('/', '\');
    if not TPath.IsPathRooted(Result[I]) then
      Result[I] := TPath.Combine(AFolder, Result[I]);
    Result[I] := TPath.GetFullPath(Result[I]);
  end;
end;

type
  // The memory of one project, opened for the time of a hook.
  TOpened = record
    Workspace: TWorkspace;
    Store: TStore;
    Global: TStore;
    procedure Open(const ARoot: string);
    // Where the hooks keep their values: the project, without one the store of the user.
    function Values: TStore;
    procedure Close;
  end;

procedure TOpened.Open(const ARoot: string);
begin
  Store := nil;
  Global := nil;
  Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(ARoot));
  if HasMemory(ARoot) then
    Store := TStore.Create(Workspace, ARoot, '');
end;

function TOpened.Values: TStore;
begin
  if Store <> nil then
    Exit(Store);
  if Global = nil then
    Global := OpenGlobal(True);
  Result := Global;
end;

procedure TOpened.Close;
begin
  FreeAndNil(Global);
  FreeAndNil(Store);
  FreeAndNil(Workspace);
end;

function SessionStart(AInput: TJSONValue; const AFolder: string): string;
var
  Memory: TOpened;
begin
  Result := '';
  var Root := RootOf(TPath.Combine(AFolder, '_'));
  var Text := '';
  if PascalProject(AFolder) or (Root <> '') and PascalProject(Root) then
    Text := 'Pascal project: before reading whole files use badger context|find|api|references <name>; after ' +
      'editing badger changed|tests.'#10;
  // Only the paths: the documents are read when they are needed.
  var Guides := '';
  if (Text <> '') or HasMemory(Root) then
  begin
    var Base := Root;
    if Base = '' then
      Base := AFolder;
    Guides := string.Join(', ', GuidelineFiles(Base));
  end;
  if Guides <> '' then
    Text := Text + 'Instructions of this project, read what applies before changing code: ' + Guides + #10;
  if HasMemory(Root) or (GlobalRules <> nil) then
  begin
    var Base := Root;
    if Base = '' then
      Base := AFolder;
    Memory.Open(Base);
    try
      // The context was emptied: what was shown before has to be shown again.
      var Session := AInput.GetValue<string>('session_id', '');
      Memory.Values.SetState('rules:' + Session, '');
      if Memory.Store <> nil then
        Memory.Store.SetState('reminded:' + Session, Reminder(Memory.Store));
      var Briefed := Briefing(Memory.Store, True);
      if Memory.Store <> nil then
      begin
        var Count := 0;
        for var Entry in Memory.Store.Errors('', 200) do
          if (Entry.Fixed = '') and (Count < 5) then
          begin
            Inc(Count);
            Briefed := Briefed + Format('open build error #%d %s %s(%d): %s'#10, [Entry.Id, Entry.Code, Entry.FileName,
              Entry.Line, Entry.Message]);
          end;
      end;
      if Briefed <> '' then
      begin
        if MatchText(AInput.GetValue<string>('source', ''), ['compact', 'resume']) then
          Text := Text + 'The context was compacted or resumed. What follows still applies.'#10;
        Text := Text + Briefed + 'Keep it current: badger goal|task|handoff <text>, badger done <number>.'#10;
      end;
    finally
      Memory.Close;
    end;
  end;
  if Text <> '' then
    Result := Context('SessionStart', Text);
end;

function PromptSubmit(AInput: TJSONValue; const AFolder: string): string;
var
  Memory: TOpened;
begin
  Result := '';
  var Root := RootOf(TPath.Combine(AFolder, '_'));
  if not HasMemory(Root) then
    Exit;
  Memory.Open(Root);
  try
    var Text := Reminder(Memory.Store);
    var Key := 'reminded:' + AInput.GetValue<string>('session_id', '');
    if (Text <> '') and (Memory.Store.State(Key) <> Text) then
    begin
      Memory.Store.SetState(Key, Text);
      Result := Context('UserPromptSubmit', Text);
    end;
  finally
    Memory.Close;
  end;
end;

function Deny(const AReason: string): string;
begin
  var Output := TJSONObject.Create;
  try
    var Specific := TJSONObject.Create;
    Specific.AddPair('hookEventName', 'PreToolUse');
    Specific.AddPair('permissionDecision', 'deny');
    Specific.AddPair('permissionDecisionReason', AReason);
    Output.AddPair('hookSpecificOutput', Specific);
    Result := Output.ToJSON;
  finally
    Output.Free;
  end;
end;

// Before a file is written: a protected one is refused, and the rules for it are named once in a session.
function BeforeEdit(AInput: TJSONValue; const AFolder: string): string;
var
  Memory: TOpened;
begin
  Result := '';
  var Files := WrittenFiles(AInput, AFolder);
  if Files = nil then
    Exit;
  var Root := RootOf(Files[0]);
  if not Governed(Root) then
    Exit;
  Memory.Open(Root);
  var Check := TRuleCheck.Create(Memory.Store, Root);
  try
    for var FileName in Files do
      for var Rule in Check.Protecting(FileName) do
        Exit(Deny(Format('%s is protected by %s: %s', [Check.Relative(FileName), RuleName(Rule), Rule.Text])));
    var Key := 'rules:' + AInput.GetValue<string>('session_id', '');
    var Shown := Memory.Values.State(Key);
    var Text := '';
    for var Rule in Check.Rules do
      for var FileName in Files do
        if (Rule.Protect = '') and (Rule.Command = '') and not Rule.AtDone and
          RuleApplies(Rule, Check.Relative(FileName)) and not Shown.Contains(';' + RuleName(Rule) + ';') then
        begin
          Shown := Shown + ';' + RuleName(Rule) + ';';
          Text := Text + Format('%s: %s'#10, [RuleName(Rule), Rule.Text]);
        end;
    if Text <> '' then
    begin
      Memory.Values.SetState(Key, Shown);
      Result := Context('PreToolUse', 'Rules for this file:'#10 + Text);
    end;
  finally
    Check.Free;
    Memory.Close;
  end;
end;

// Before a shell command runs: a rule may refuse it.
function BeforeCommand(AInput: TJSONValue; const AFolder: string): string;
var
  Memory: TOpened;
  Rule: TNote;
begin
  Result := '';
  var Command := '';
  var Value: TJSONValue;
  if not AInput.TryGetValue<TJSONValue>('tool_input.command', Value) then
    Exit;
  // One text, or the program and its arguments.
  if Value is TJSONArray then
    for var Part in TJSONArray(Value) do
      Command := Command + Part.Value + ' '
  else
    Command := Value.Value;
  var Root := RootOf(TPath.Combine(AFolder, '_'));
  var Rules: TArray<TNote>;
  if HasMemory(Root) then
  begin
    Memory.Open(Root);
    try
      Rules := AllRules(Memory.Store);
    finally
      Memory.Close;
    end;
  end
  else
    Rules := GlobalRules;
  if Refusing(Rules, Command.Trim, Rule) then
    Result := Deny(Format('This command is refused by %s: %s', [RuleName(Rule), Rule.Text]));
end;

// Errors and broken rules of the files that were just written.
function AfterEdit(AInput: TJSONValue; const AFolder: string): string;
var
  Memory: TOpened;
begin
  Result := '';
  var Errors := '';
  var Broken := '';
  var Count := 0;
  for var Path in WrittenFiles(AInput, AFolder) do
  begin
    if not TFile.Exists(Path) then
      Continue;
    var Root := RootOf(Path);
    var Pascal := MatchText(ExtractFileExt(Path), ['.pas', '.pp', '.dpr', '.dpk', '.lpr']) and (Root <> '') and
      PascalProject(Root);
    var Ruled := Governed(Root);
    if not Pascal and not Ruled then
      Continue;
    Memory.Open(Root);
    try
      if Pascal then
        for var Finding in LintFile(Memory.Workspace, Path) do
          if (Finding.Severity = svError) and (Count < MaxLines) then
          begin
            Inc(Count);
            Errors := Errors + Format('%s(%d,%d): %s [%s]'#10, [ExtractFileName(Path), Finding.Line, Finding.Col,
              Finding.Message, Finding.Rule]);
          end;
      if Ruled then
      begin
        // The checks before finishing are due again.
        Memory.Values.SetState('edited:' + AInput.GetValue<string>('session_id', ''), '1');
        var Check := TRuleCheck.Create(Memory.Store, Root);
        try
          // What the last commit broke already is not the business of this change.
          for var Violation in Check.Check(Path, True) do
            if Count < MaxLines then
            begin
              Inc(Count);
              Broken := Broken + Describe(Memory.Store, Violation) + #10;
            end;
        finally
          Check.Free;
        end;
      end;
    finally
      Memory.Close;
    end;
  end;
  var Text := '';
  if Errors <> '' then
    Text := 'badger found errors in the written file (no compiler run):'#10 + Errors;
  if Broken <> '' then
    Text := Text + 'This change breaks rules of the project; correct it:'#10 + Broken;
  if Text <> '' then
    Result := Context('PostToolUse', Text);
end;

// Earlier solutions of the compiler errors in the output of a command.
function AfterCommand(const AFolder, AOutput: string): string;
var
  Memory: TOpened;
begin
  Result := '';
  var Root := RootOf(TPath.Combine(AFolder, '_'));
  if not HasMemory(Root) then
    Exit;
  var Text := '';
  var Seen: TArray<string> := nil;
  Memory.Open(Root);
  try
    for var Match in TRegEx.Matches(AOutput, '\.(?:pas|dpr|dpk|inc)\(\d+[^\r\n]{0,80}?\b([EF]\d{4})\b') do
    begin
      var Code := Match.Groups[1].Value;
      if MatchText(Code, Seen) then
        Continue;
      Seen := Seen + [Code];
      for var Entry in Memory.Store.Errors(Code, 20) do
        if Entry.Solution <> '' then
        begin
          Text := Text + Format('%s was solved before in %s (#%d): %s'#10, [Code, Entry.FileName, Entry.Id,
            Entry.Solution]);
          Break;
        end;
    end;
  finally
    Memory.Close;
  end;
  if Text <> '' then
    Result := Context('PostToolUse', Text);
end;

// The checks to make before finishing, once after files were written; empty if there are none or nothing was.
function FinishingChecks(AStore: TStore; const ARules: TArray<TNote>; const ASession: string): string;
begin
  Result := '';
  if AStore.State('edited:' + ASession) <> '1' then
    Exit;
  for var Rule in ARules do
    if Rule.AtDone then
      Result := Result + Format('%s: %s'#10, [RuleName(Rule), Rule.Text]);
  if Result <> '' then
  begin
    AStore.SetState('edited:' + ASession, '');
    Result := 'Before finishing, make sure of the following and say what was not done:'#10 + Result;
  end;
end;

// A goal that asks for it holds the agent while tasks are open. A second attempt to stop without a finished or a
// new task in between is let through, so that a question to the user cannot turn into a loop.
function Stopping(AInput: TJSONValue; const AFolder: string): string;
var
  Memory: TOpened;
begin
  Result := '';
  var Root := RootOf(TPath.Combine(AFolder, '_'));
  if not Governed(Root) then
    Exit;
  Memory.Open(Root);
  try
    var Session := AInput.GetValue<string>('session_id', '');
    var Wanted := '';
    var Open := '';
    var Signature := '';
    var Tasks := 0;
    var Notes: TArray<TNote> := nil;
    if Memory.Store <> nil then
      Notes := Memory.Store.Notes('', '', False);
    for var Note in Notes do
      if (Note.Done = '') and (Note.Kind = 'goal') and Note.KeepGoing then
      begin
        Wanted := Wanted + Format('goal #%d: %s'#10, [Note.Id, Note.Text]);
        Signature := Signature + Format('g%d;', [Note.Id]);
      end
      else if (Note.Done = '') and (Note.Kind = 'task') then
      begin
        Inc(Tasks);
        if Tasks <= 3 then
          Open := Open + Format('open task #%d: %s'#10, [Note.Id, Note.Text]);
        Signature := Signature + Format('t%d;', [Note.Id]);
      end;
    if Wanted <> '' then
    begin
      var Key := 'stop:' + Session;
      var Parts := Memory.Store.State(Key).Split(['|']);
      var Holds := 0;
      var Last := '';
      if Length(Parts) = 2 then
      begin
        Holds := StrToIntDef(Parts[0], 0);
        Last := Parts[1];
      end;
      if not (AInput.GetValue<Boolean>('stop_hook_active', False) and (Last = Signature)) and (Holds < MaxHolds) then
      begin
        Memory.Store.SetState(Key, Format('%d|%s', [Holds + 1, Signature]));
        Exit(Hold('A goal of this project asks to keep working.'#10 + Wanted + Open +
          'Go on; "badger done <number>" closes a task or the goal, "badger task <text>" adds one. If only a ' +
          'decision of the user is missing, say which one and stop.'));
      end;
    end;
    var Checks := FinishingChecks(Memory.Values, AllRules(Memory.Store), Session);
    if Checks <> '' then
      Result := Hold(Checks);
  finally
    Memory.Close;
  end;
end;

function HookAnswer(const AInput: string): string;
begin
  Result := '';
  try
    var Input := TJSONObject.ParseJSONValue(AInput);
    try
      if Input = nil then
        Exit;
      var Event := Input.GetValue<string>('hook_event_name', '');
      var Folder := Input.GetValue<string>('cwd', '').Replace('/', '\');
      var Tool := Input.GetValue<string>('tool_name', '');
      var Editing := MatchText(Tool, ['Edit', 'Write', 'MultiEdit', 'apply_patch']);
      if Event = 'SessionStart' then
        Result := SessionStart(Input, Folder)
      else if Event = 'UserPromptSubmit' then
        Result := PromptSubmit(Input, Folder)
      else if Event = 'Stop' then
        Result := Stopping(Input, Folder)
      else if (Event = 'PreToolUse') and Editing then
        Result := BeforeEdit(Input, Folder)
      else if Event = 'PreToolUse' then
        Result := BeforeCommand(Input, Folder)
      else if (Event = 'PostToolUse') and Editing then
        Result := AfterEdit(Input, Folder)
      else if Event = 'PostToolUse' then
      begin
        var Response: TJSONValue;
        if Input.TryGetValue<TJSONValue>('tool_response', Response) then
          Result := AfterCommand(Folder, Response.ToJSON.Replace('\\', '\'));
      end;
    finally
      Input.Free;
    end;
  except
    // A hook must not disturb the work it watches.
    Result := '';
  end;
end;

procedure RunHook;
begin
  var Text := HookAnswer(ReadStandardInput);
  if Text <> '' then
    Write(Text);
end;

end.
