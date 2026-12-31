{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// The hooks of a coding agent: the event arrives as JSON on standard input, the answer is context for the agent.
// A hook never fails and says nothing when it has nothing to say.
unit BadgerMemory.Hook;

interface

// Everything on standard input, read as UTF-8.
function ReadStandardInput: string;
procedure RunHook;

implementation

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.IOUtils, System.StrUtils, System.JSON,
  System.RegularExpressions, System.Generics.Collections, BadgerMemory.Workspace, BadgerMemory.Lint,
  BadgerMemory.Store, BadgerMemory.Tools;

const
  MaxLines = 15;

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

procedure Answer(const AEvent, AContext: string);
begin
  var Output := TJSONObject.Create;
  try
    var Specific := TJSONObject.Create;
    Specific.AddPair('hookEventName', AEvent);
    Specific.AddPair('additionalContext', AContext);
    Output.AddPair('hookSpecificOutput', Specific);
    Write(Output.ToJSON);
  finally
    Output.Free;
  end;
end;

// A folder with a Pascal project: it has an index, or project files at its top or one level below.
function PascalProject(const AFolder: string): Boolean;

  function Holds(const APath: string): Boolean;
  begin
    Result := (Length(TDirectory.GetFiles(APath, '*.dproj')) > 0) or (Length(TDirectory.GetFiles(APath, '*.lpi')) > 0);
  end;

begin
  if not TDirectory.Exists(AFolder) then
    Exit(False);
  if TDirectory.Exists(TPath.Combine(AFolder, '.badger')) or Holds(AFolder) then
    Exit(True);
  if not TDirectory.Exists(TPath.Combine(AFolder, '.git')) then
    Exit(False);
  for var Folder in TDirectory.GetDirectories(AFolder) do
    if Holds(Folder) then
      Exit(True);
  Result := False;
end;

// The nearest folder at or above a file that holds an index or a repository, empty if there is none.
function RootOf(const AFile: string): string;
begin
  Result := ExtractFileDir(AFile);
  while (Result <> '') and not TDirectory.Exists(TPath.Combine(Result, '.badger')) and
    not TDirectory.Exists(TPath.Combine(Result, '.git')) do
  begin
    var Parent := ExtractFileDir(Result);
    if SameText(Parent, Result) then
      Exit('');
    Result := Parent;
  end;
end;

procedure SessionStart(const AFolder: string);
begin
  if not PascalProject(AFolder) then
    Exit;
  var Text := 'Pascal project. Use badger before reading whole files: context <name>, find <text>, api <type>, ' +
    'references <name>; after editing: badger changed; badger tests; badger build <dproj>; badger test <dproj>.'#10;
  if TFile.Exists(TPath.Combine(AFolder, '.badger\index.db')) then
  begin
    var Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(AFolder));
    var Store := TStore.Create(Workspace, AFolder, '');
    try
      var Count := 0;
      for var Note in Store.Notes('', '') do
        if Count < MaxLines then
        begin
          Inc(Count);
          Text := Text + Format('%s #%d %s: %s%s'#10, [Note.Kind, Note.Id, Note.Target, Note.Text,
            IfThen(Note.Stale <> '', ' (stale: ' + Note.Stale + ')')]);
        end;
      Count := 0;
      for var Entry in Store.Errors('', 200) do
        if (Entry.Fixed = '') and (Count < 5) then
        begin
          Inc(Count);
          Text := Text + Format('open build error #%d %s %s(%d): %s'#10, [Entry.Id, Entry.Code, Entry.FileName,
            Entry.Line, Entry.Message]);
        end;
    finally
      Store.Free;
      Workspace.Free;
    end;
  end;
  Answer('SessionStart', Text);
end;

// Errors of a Pascal file that was just written.
procedure AfterEdit(const AFile: string);
begin
  var Path := AFile.Replace('/', '\');
  if not MatchText(ExtractFileExt(Path), ['.pas', '.pp', '.dpr', '.dpk', '.lpr']) or not TFile.Exists(Path) then
    Exit;
  var Root := RootOf(TPath.GetFullPath(Path));
  if not PascalProject(Root) then
    Exit;
  var Text := '';
  var Count := 0;
  var Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(Root));
  try
    for var Finding in LintFile(Workspace, TPath.GetFullPath(Path)) do
      if (Finding.Severity = svError) and (Count < MaxLines) then
      begin
        Inc(Count);
        Text := Text + Format('%s(%d,%d): %s [%s]'#10, [ExtractFileName(Path), Finding.Line, Finding.Col,
          Finding.Message, Finding.Rule]);
      end;
  finally
    Workspace.Free;
  end;
  if Count > 0 then
    Answer('PostToolUse', 'badger found errors in the written file (no compiler run):'#10 + Text);
end;

// Earlier solutions of the compiler errors in the output of a command.
procedure AfterCommand(const AFolder, AOutput: string);
begin
  if not TFile.Exists(TPath.Combine(AFolder, '.badger\index.db')) then
    Exit;
  var Text := '';
  var Seen: TArray<string> := nil;
  var Workspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(AFolder));
  var Store := TStore.Create(Workspace, AFolder, '');
  try
    for var Match in TRegEx.Matches(AOutput, '\.(?:pas|dpr|dpk|inc)\(\d+[^\r\n]{0,80}?\b([EF]\d{4})\b') do
    begin
      var Code := Match.Groups[1].Value;
      if MatchText(Code, Seen) then
        Continue;
      Seen := Seen + [Code];
      for var Entry in Store.Errors(Code, 20) do
        if Entry.Solution <> '' then
        begin
          Text := Text + Format('%s was solved before in %s (#%d): %s'#10, [Code, Entry.FileName, Entry.Id,
            Entry.Solution]);
          Break;
        end;
    end;
  finally
    Store.Free;
    Workspace.Free;
  end;
  if Text <> '' then
    Answer('PostToolUse', Text);
end;

procedure RunHook;
begin
  try
    var Input := TJSONObject.ParseJSONValue(ReadStandardInput);
    try
      if Input = nil then
        Exit;
      var Event := Input.GetValue<string>('hook_event_name', '');
      var Folder := Input.GetValue<string>('cwd', '').Replace('/', '\');
      if Event = 'SessionStart' then
        SessionStart(Folder)
      else if Event = 'PostToolUse' then
      begin
        var Name := Input.GetValue<string>('tool_name', '');
        if MatchText(Name, ['Edit', 'Write', 'MultiEdit']) then
          AfterEdit(Input.GetValue<string>('tool_input.file_path', ''))
        else
        begin
          var Response: TJSONValue;
          if Input.TryGetValue<TJSONValue>('tool_response', Response) then
            AfterCommand(RootOf(TPath.Combine(Folder, '_')), Response.ToJSON.Replace('\\', '\'));
        end;
      end;
    finally
      Input.Free;
    end;
  except
    // A hook must not disturb the work it watches.
  end;
end;

end.
