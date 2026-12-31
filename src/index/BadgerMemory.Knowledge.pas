{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// What a coding agent has to keep in mind in a project: goals, open tasks, rules and decisions. Rules that carry a
// pattern are checked against the files, so they do not depend on being remembered.
unit BadgerMemory.Knowledge;

interface

uses
  System.SysUtils, BadgerMemory.Store;

type
  TViolation = record
    FileName: string;
    Line: Integer;      // 0 if something is missing in the file
    Rule: Int64;
    Text: string;
  end;

// Everything that is open or binding, goals first. AStale compares notes about symbols with the sources.
function Briefing(AStore: TStore; AStale: Boolean): string;
// The open goals and the next tasks only, empty if there is nothing open.
function Reminder(AStore: TStore): string;
// Whether a rule is meant for a file, given relative to the project.
function RuleApplies(const ARule: TNote; const AFile: string): Boolean;
// The rules of the project that a file breaks. AFile is a full path.
function CheckRules(AStore: TStore; const AFile: string): TArray<TViolation>;
function Describe(AStore: TStore; const AViolation: TViolation): string;

implementation

uses
  System.Classes, System.IOUtils, System.StrUtils, System.Masks, System.RegularExpressions;

const
  MaxPerRule = 5;
  MaxTasks = 12;
  MaxNotes = 8;
  MaxCheckedSize = 4 * 1024 * 1024;

function Open(AStore: TStore; const AKind: string): TArray<TNote>;
begin
  Result := nil;
  for var Note in AStore.Notes('', AKind, False) do
    if Note.Done = '' then
      Result := Result + [Note];
end;

function Goals(AStore: TStore): string;
begin
  Result := '';
  for var Note in Open(AStore, 'goal') do
    Result := Result + Format('goal #%d: %s%s'#10, [Note.Id, Note.Text,
      IfThen(Note.KeepGoing, ' (keep working until it is done)')]);
end;

function Tasks(AStore: TStore; ALimit: Integer): string;
begin
  Result := '';
  var Items := Open(AStore, 'task');
  for var I := 0 to High(Items) do
    if I < ALimit then
      Result := Result + Format('open task #%d: %s'#10, [Items[I].Id, Items[I].Text]);
  if Length(Items) > ALimit then
    Result := Result + Format('%d further open tasks: badger status'#10, [Length(Items) - ALimit]);
end;

function Briefing(AStore: TStore; AStale: Boolean): string;
begin
  Result := Goals(AStore) + Tasks(AStore, MaxTasks);
  for var Note in AStore.Notes('', 'rule', False) do
    Result := Result + Format('rule #%d: %s%s'#10, [Note.Id, Note.Text,
      IfThen((Note.Forbid <> '') or (Note.Require <> ''), ' (checked)')]);
  // Decisions and notes: the newest ones.
  var Items: TArray<TNote> := nil;
  for var Note in AStore.Notes('', '', AStale) do
    if (Note.Kind = 'decision') or (Note.Kind = 'note') then
      Items := Items + [Note];
  for var I := 0 to High(Items) do
    if I >= Length(Items) - MaxNotes then
      Result := Result + Format('%s #%d %s: %s%s'#10, [Items[I].Kind, Items[I].Id, Items[I].Target, Items[I].Text,
        IfThen(Items[I].Stale <> '', ' (stale: ' + Items[I].Stale + ')')]);
  if Length(Items) > MaxNotes then
    Result := Result + Format('%d older notes and decisions: badger notes'#10, [Length(Items) - MaxNotes]);
end;

function Reminder(AStore: TStore): string;
begin
  Result := Goals(AStore) + Tasks(AStore, 3);
end;

function RuleApplies(const ARule: TNote; const AFile: string): Boolean;
begin
  if ARule.Files = '' then
    Exit(MatchText(ExtractFileExt(AFile), ['.pas', '.pp', '.dpr', '.dpk', '.lpr', '.inc']));
  for var Mask in ARule.Files.Split([';']) do
    if (Mask.Trim <> '') and (MatchesMask(AFile, Mask.Trim.Replace('/', '\')) or
      MatchesMask(ExtractFileName(AFile), Mask.Trim)) then
      Exit(True);
  Result := False;
end;

// The text of a file, empty for a binary or very large one.
function TextOfFile(const AFile: string; out AText: string): Boolean;
begin
  AText := '';
  if not TFile.Exists(AFile) or (TFile.GetSize(AFile) > MaxCheckedSize) then
    Exit(False);
  var Bytes := TFile.ReadAllBytes(AFile);
  var Encoding: TEncoding := nil;
  var Skip := TEncoding.GetBufferEncoding(Bytes, Encoding, TEncoding.UTF8);
  try
    AText := Encoding.GetString(Bytes, Skip, Length(Bytes) - Skip);
  except
    // Not UTF-8: a file in the code page of the system.
    on E: EEncodingError do
      AText := TEncoding.ANSI.GetString(Bytes, Skip, Length(Bytes) - Skip);
  end;
  Result := AText.IndexOf(#0) < 0;
end;

function CheckRules(AStore: TStore; const AFile: string): TArray<TViolation>;
var
  Text: string;
begin
  Result := nil;
  var Rules: TArray<TNote> := nil;
  for var Note in AStore.Notes('', 'rule', False) do
    if ((Note.Forbid <> '') or (Note.Require <> '')) and RuleApplies(Note, AStore.Relative(AFile)) then
      Rules := Rules + [Note];
  if (Rules = nil) or not TextOfFile(AFile, Text) then
    Exit;
  var Lines := TStringList.Create;
  try
    Lines.Text := Text;
    for var Rule in Rules do
    begin
      var Violation: TViolation;
      Violation.FileName := AStore.Relative(AFile);
      Violation.Rule := Rule.Id;
      Violation.Text := Rule.Text;
      if Rule.Forbid <> '' then
      begin
        var Expression := TRegEx.Create(Rule.Forbid);
        var Count := 0;
        for var I := 0 to Lines.Count - 1 do
          if (Count < MaxPerRule) and Expression.IsMatch(Lines[I]) then
          begin
            Inc(Count);
            Violation.Line := I + 1;
            Result := Result + [Violation];
          end;
      end;
      if (Rule.Require <> '') and not TRegEx.IsMatch(Text, Rule.Require) then
      begin
        Violation.Line := 0;
        Result := Result + [Violation];
      end;
    end;
  finally
    Lines.Free;
  end;
end;

function Describe(AStore: TStore; const AViolation: TViolation): string;
begin
  if AViolation.Line = 0 then
    Result := Format('%s: rule #%d is not met: %s', [AViolation.FileName, AViolation.Rule, AViolation.Text])
  else
    Result := Format('%s(%d): rule #%d: %s', [AViolation.FileName, AViolation.Line, AViolation.Rule, AViolation.Text]);
end;

end.
