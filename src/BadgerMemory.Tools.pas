{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Work around the sources: running programs, changed files, exact text patches, builds and tests through the IDE
// bridge and the answers to the hooks of a coding agent.
unit BadgerMemory.Tools;

interface

uses
  System.SysUtils, System.Classes;

// Runs a program without a window and returns its exit code; the output of both streams is in ALines.
function RunProgram(const ACommandLine, AFolder: string; ATimeoutMs: Cardinal; out ALines: TArray<string>): Integer;
// Sources and forms that git reports as changed or new; EArgumentException outside a repository.
function ChangedSources(const AFolder: string): TArray<string>;
// Replaces each old text of a patch by its new text. A block is "<<<<", old lines, "====", new lines, ">>>>".
// Every old text must occur exactly once, else nothing is written. Encoding and line breaks are kept.
function PatchFile(const AFile, APatch: string; out AText: string): Boolean;
// Builds a project in the running IDE; ALines holds the messages.
function BuildProject(const AProject, APlatform, AConfig: string; AIde: Integer; out ALines: TArray<string>): Integer;
// Builds a DUnitX project, runs it and reports the totals and the failures.
function TestProject(const AProject, APlatform, AConfig: string; AIde: Integer; out AText: string): Boolean;

implementation

uses
  Winapi.Windows, System.IOUtils, System.StrUtils, System.Win.Registry, System.JSON;

const
  PowerShell = 'powershell -NoProfile -ExecutionPolicy Bypass -File ';

// git writes UTF-8, PowerShell the code page of the console.
function Decoded(const ABytes: TBytes): string;
begin
  if ABytes = nil then
    Exit('');
  var Page: Cardinal := CP_UTF8;
  var Flags: Cardinal := MB_ERR_INVALID_CHARS;
  var Count := MultiByteToWideChar(Page, Flags, @ABytes[0], Length(ABytes), nil, 0);
  if Count = 0 then
  begin
    Page := GetOEMCP;
    Flags := 0;
    Count := MultiByteToWideChar(Page, Flags, @ABytes[0], Length(ABytes), nil, 0);
  end;
  SetLength(Result, Count);
  MultiByteToWideChar(Page, Flags, @ABytes[0], Length(ABytes), PChar(Result), Count);
end;

function RunProgram(const ACommandLine, AFolder: string; ATimeoutMs: Cardinal; out ALines: TArray<string>): Integer;
var
  Startup: TStartupInfo;
  Process: TProcessInformation;
  Security: TSecurityAttributes;
  Code: DWORD;
begin
  ALines := nil;
  var FileName := TPath.GetTempFileName;
  try
    Security := Default(TSecurityAttributes);
    Security.nLength := SizeOf(Security);
    Security.bInheritHandle := True;
    var Target := CreateFile(PChar(FileName), GENERIC_WRITE, FILE_SHARE_READ, @Security, CREATE_ALWAYS, 0, 0);
    try
      Startup := Default(TStartupInfo);
      Startup.cb := SizeOf(Startup);
      Startup.dwFlags := STARTF_USESTDHANDLES;
      Startup.hStdOutput := Target;
      Startup.hStdError := Target;
      var Line := ACommandLine;
      UniqueString(Line);
      if not CreateProcess(nil, PChar(Line), nil, nil, True, CREATE_NO_WINDOW, nil, PChar(AFolder), Startup,
        Process) then
        raise EArgumentException.Create('cannot start: ' + ACommandLine);
      try
        if WaitForSingleObject(Process.hProcess, ATimeoutMs) <> WAIT_OBJECT_0 then
        begin
          // Only the process started here.
          TerminateProcess(Process.hProcess, 2);
          Code := 2;
        end
        else if not GetExitCodeProcess(Process.hProcess, Code) then
          Code := 2;
      finally
        CloseHandle(Process.hThread);
        CloseHandle(Process.hProcess);
      end;
    finally
      CloseHandle(Target);
    end;
    ALines := Decoded(TFile.ReadAllBytes(FileName)).Replace(#13#10, #10).Split([#10]);
    // The line break at the end does not start another line.
    if (ALines <> nil) and (ALines[High(ALines)] = '') then
      SetLength(ALines, Length(ALines) - 1);
    Result := Integer(Code);
  finally
    System.SysUtils.DeleteFile(FileName);
  end;
end;

function ChangedSources(const AFolder: string): TArray<string>;
var
  Top, Status: TArray<string>;
begin
  Result := nil;
  if (RunProgram('git rev-parse --show-toplevel', AFolder, 30000, Top) <> 0) or (Top = nil) then
    raise EArgumentException.Create('the folder is in no git repository');
  var Folder := TPath.GetFullPath(Top[0].Replace('/', '\'));
  RunProgram('git -c core.quotepath=false status --porcelain -uall', AFolder, 30000, Status);
  for var Line in Status do
  begin
    var Name := Line.Substring(3).DeQuotedString('"');
    // "old -> new" of a renamed file.
    if Name.Contains(' -> ') then
      Name := Name.Substring(Name.IndexOf(' -> ') + 4);
    var Path := TPath.Combine(Folder, Name.Replace('/', '\'));
    if TFile.Exists(Path) and MatchText(ExtractFileExt(Path), ['.pas', '.pp', '.dpr', '.dpk', '.lpr', '.dfm',
      '.lfm']) then
      Result := Result + [Path];
  end;
end;

function PatchFile(const AFile, APatch: string; out AText: string): Boolean;
var
  Encoding: TEncoding;
  Olds, News: TArray<string>;
begin
  Result := True;
  var Bytes := TFile.ReadAllBytes(AFile);
  var Bom := (Length(Bytes) >= 3) and (Bytes[0] = $EF) and (Bytes[1] = $BB) and (Bytes[2] = $BF);
  var Skip := 0;
  if Bom then
    Skip := 3;
  Encoding := TEncoding.UTF8;
  var Source := '';
  try
    Source := Encoding.GetString(Bytes, Skip, Length(Bytes) - Skip);
  except
    on EEncodingError do
      Source := '';
  end;
  if (Source = '') and (Length(Bytes) > Skip) then
  begin
    Encoding := TEncoding.ANSI;
    Source := Encoding.GetString(Bytes);
  end;
  var Windows_ := Source.Contains(#13#10);
  Source := Source.Replace(#13#10, #10);

  // The blocks of the patch.
  var State := 0;
  var Old := '';
  var New_ := '';
  for var Line in APatch.Replace(#13#10, #10).Split([#10]) do
    if (State = 0) and (Line = '<<<<') then
    begin
      State := 1;
      Old := '';
      New_ := '';
    end
    else if (State = 1) and (Line = '====') then
      State := 2
    else if (State = 2) and (Line = '>>>>') then
    begin
      State := 0;
      Olds := Olds + [Old];
      News := News + [New_];
    end
    else if State = 1 then
      Old := Old + Line + #10
    else if State = 2 then
      New_ := New_ + Line + #10;
  if (State <> 0) or (Olds = nil) then
    raise EArgumentException.Create('a patch is made of "<<<<", old lines, "====", new lines and ">>>>"');

  for var I := 0 to High(Olds) do
  begin
    var First := Pos(Olds[I], Source);
    if (Olds[I] = '') or (First = 0) or (PosEx(Olds[I], Source, First + 1) > 0) then
    begin
      AText := Format('block %d: the old text occurs %s; nothing written'#10,
        [I + 1, IfThen(First = 0, 'nowhere', 'more than once')]);
      Exit(False);
    end;
    Source := Copy(Source, 1, First - 1) + News[I] + Copy(Source, First + Length(Olds[I]), MaxInt);
  end;
  if Windows_ then
    Source := Source.Replace(#10, #13#10);
  var Output := Encoding.GetBytes(Source);
  if Bom then
    Output := TEncoding.UTF8.GetPreamble + Output;
  TFile.WriteAllBytes(AFile, Output);
  AText := Format('%d blocks replaced in %s'#10, [Length(Olds), ExtractFileName(AFile)]);
end;

function BridgeScript(const AName: string): string;
begin
  var Registry := TRegistry.Create(KEY_READ);
  try
    Result := '';
    if Registry.OpenKeyReadOnly('Software\BadgerPilot') then
      Result := Registry.ReadString('Home');
  finally
    Registry.Free;
  end;
  if Result <> '' then
    Result := TPath.Combine(Result, 'tools\' + AName);
  if not TFile.Exists(Result) then
    raise EArgumentException.Create('BadgerPilot is not installed');
end;

function BuildProject(const AProject, APlatform, AConfig: string; AIde: Integer; out ALines: TArray<string>): Integer;
begin
  var Line := PowerShell + '"' + BridgeScript('Invoke-IdeBuild.ps1') + '" -Project "' +
    TPath.GetFullPath(AProject) + '" -Mode build';
  if APlatform <> '' then
    Line := Line + ' -Platform ' + APlatform;
  if AConfig <> '' then
    Line := Line + ' -Config "' + AConfig + '"';
  if AIde > 0 then
    Line := Line + ' -IdePid ' + AIde.ToString;
  Result := RunProgram(Line, ExtractFileDir(TPath.GetFullPath(AProject)), 660000, ALines);
end;

function TestProject(const AProject, APlatform, AConfig: string; AIde: Integer; out AText: string): Boolean;
var
  Lines: TArray<string>;
begin
  if BuildProject(AProject, APlatform, AConfig, AIde, Lines) <> 0 then
  begin
    AText := string.Join(#10, Lines) + #10;
    Exit(False);
  end;
  var Line := PowerShell + '"' + BridgeScript('Invoke-IdeCommand.ps1') + '" test.run "project=' +
    TPath.GetFullPath(AProject).Replace('\', '/') + '" timeoutMs=600000';
  if AIde > 0 then
    Line := Line + ' -IdePid ' + AIde.ToString;
  RunProgram(Line, ExtractFileDir(TPath.GetFullPath(AProject)), 660000, Lines);

  var Answer: TJSONValue := nil;
  for var Item in Lines do
    if (Answer = nil) and Item.StartsWith('{') then
      Answer := TJSONObject.ParseJSONValue(Item);
  try
    var Run: TJSONObject;
    if (Answer = nil) or not Answer.TryGetValue<TJSONObject>('result', Run) then
    begin
      AText := 'the tests were not run: ' + string.Join(#10, Lines) + #10;
      Exit(False);
    end;
    var Failed := Run.GetValue<Integer>('failed', -1);
    var Code := Run.GetValue<Integer>('exitCode', -1);
    AText := Format('%d tests, %d passed, %d failed, exit code %d'#10, [Run.GetValue<Integer>('total', 0),
      Run.GetValue<Integer>('passed', 0), Failed, Code]);
    var Problems: TJSONArray;
    if Run.TryGetValue<TJSONArray>('problems', Problems) then
      for var Problem in Problems do
        AText := AText + Format('%s.%s: %s'#10, [Problem.GetValue<string>('fixture', ''),
          Problem.GetValue<string>('test', ''), Problem.GetValue<string>('message', '')]);
    var Leaks: TJSONValue;
    if Run.TryGetValue<TJSONValue>('memoryLeaks', Leaks) and not (Leaks is TJSONNull) and
      not MatchText(Leaks.ToJSON, ['false', '[]', '""', '0']) then
      AText := AText + 'memory leaks: ' + Leaks.ToJSON + #10;
    Result := (Failed = 0) and (Code = 0);
  finally
    Answer.Free;
  end;
end;

end.
