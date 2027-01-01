{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// What a coding agent has to keep in mind in a project: goals, open tasks, rules and decisions. Rules that carry a
// pattern or a path are checked against the files, so they do not depend on being remembered. Which files count
// follows git: what a repository ignores is left alone, and only what is new since the last commit is held against
// a change.
unit BadgerMemory.Knowledge;

interface

uses
  System.SysUtils, System.Generics.Collections, BadgerMemory.Store;

type
  TViolation = record
    FileName: string;
    Line: Integer;      // 0 if something is missing in the file
    Rule: Int64;
    Global: Boolean;
    Text: string;
  end;

  // The rules of a project, read once, with what git says about its files.
  TRuleCheck = class
  private
    FRoot: string;
    FRules: TArray<TNote>;
    FIgnored: TList<string>;    // relative paths; a folder ends with "\"
    FRead: Boolean;
    function Violations(const ARule: TNote; const AFile, AText: string): TArray<Integer>;
  public
    // AStore is the memory of the project, nil if it has none; ARoot is its folder then.
    constructor Create(AStore: TStore; const ARoot: string = '');
    function Relative(const AFile: string): string;
    destructor Destroy; override;
    // Whether git leaves a file alone. AFile is a full path.
    function Ignored(const AFile: string): Boolean;
    // What a file breaks; with ANewOnly only what its last commit did not break already.
    function Check(const AFile: string; ANewOnly: Boolean): TArray<TViolation>;
    // The rules that forbid to write a file.
    function Protecting(const AFile: string): TArray<TNote>;
    // Changed files of the repository that a rule protects.
    function ProtectedChanges: TArray<TViolation>;
    property Rules: TArray<TNote> read FRules;
  end;

// Where the rules of the user lie: BADGER_HOME, else a folder in the application data.
function GlobalFolder: string;
// The store of those rules; nil if there is none yet and ACreate is not set.
function OpenGlobal(ACreate: Boolean): TStore;
function GlobalRules: TArray<TNote>;
// The rules that hold in a project: those of the user that it did not switch off, then its own.
function AllRules(AStore: TStore): TArray<TNote>;
// Switches a rule of the user off or on for one project.
procedure SwitchGlobal(AStore: TStore; ARule: Int64; AOff: Boolean);
function RuleName(const ARule: TNote): string;
// The rule that refuses a shell command; False if none does.
function Refusing(const ARules: TArray<TNote>; const ACommand: string; out ARule: TNote): Boolean;
// Everything that is open or binding, goals first. AStore may be nil. AStale compares notes about symbols with the sources.
function Briefing(AStore: TStore; AStale: Boolean): string;
// The open goals and the next tasks only, empty if there is nothing open.
function Reminder(AStore: TStore): string;
// Documents of a project that say how to work in it, relative to the project.
function GuidelineFiles(const ARoot: string): TArray<string>;
// Masks separated by ";" with "*" across folders; "!mask" takes files out again, the last match counts.
function InMasks(const AMasks, AFile: string): Boolean;
// Whether a rule is meant for a file, given relative to the project.
function RuleApplies(const ARule: TNote; const AFile: string): Boolean;
// The rules of the project that a file breaks. AFile is a full path.
function CheckRules(AStore: TStore; const AFile: string): TArray<TViolation>;
function Describe(AStore: TStore; const AViolation: TViolation): string;

implementation

uses
  System.Classes, System.IOUtils, System.StrUtils, System.Masks, System.RegularExpressions, BadgerMemory.Lexer,
  BadgerMemory.Tools;

const
  MaxPerRule = 5;
  MaxTasks = 12;
  MaxNotes = 8;
  MaxGuidelines = 8;
  MaxEntry = 160;
  MaxHandoff = 500;
  MaxBriefing = 2400;
  MaxCheckedSize = 4 * 1024 * 1024;

// One line of at most ALimit characters.
function Clip(const AText: string; ALimit: Integer = MaxEntry): string;
begin
  Result := AText.Replace(#13, '').Replace(#10, ' ');
  if Length(Result) > ALimit then
    Result := Result.Substring(0, ALimit) + '...';
end;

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
    Result := Result + Format('goal #%d: %s%s'#10, [Note.Id, Clip(Note.Text),
      IfThen(Note.KeepGoing, ' (keep working until it is done)')]);
end;

function Tasks(AStore: TStore; ALimit: Integer): string;
begin
  Result := '';
  var Items := Open(AStore, 'task');
  for var I := 0 to High(Items) do
    if I < ALimit then
      Result := Result + Format('open task #%d: %s'#10, [Items[I].Id, Clip(Items[I].Text)]);
  if Length(Items) > ALimit then
    Result := Result + Format('%d further open tasks: badger status'#10, [Length(Items) - ALimit]);
end;

function GlobalFolder: string;
begin
  Result := GetEnvironmentVariable('BADGER_HOME');
  if Result = '' then
  begin
    var Base := GetEnvironmentVariable('APPDATA');
    if Base = '' then
      Base := TPath.GetHomePath;
    Result := TPath.Combine(Base, 'BadgerMemory');
  end;
end;

function OpenGlobal(ACreate: Boolean): TStore;
begin
  var Folder := GlobalFolder;
  var Database := TPath.Combine(Folder, 'global.db');
  if ACreate or TFile.Exists(Database) then
    Result := TStore.Create(nil, Folder, Database)
  else
    Result := nil;
end;

function GlobalRules: TArray<TNote>;
begin
  Result := nil;
  var Store := OpenGlobal(False);
  if Store = nil then
    Exit;
  try
    Result := Store.Notes('', 'rule', False);
    for var I := 0 to High(Result) do
      Result[I].Global := True;
  finally
    Store.Free;
  end;
end;

function AllRules(AStore: TStore): TArray<TNote>;
begin
  Result := nil;
  var Off := '';
  if AStore <> nil then
    Off := AStore.State('globaloff');
  for var Rule in GlobalRules do
    if not Off.Contains(Format(';%d;', [Rule.Id])) then
      Result := Result + [Rule];
  if AStore <> nil then
    Result := Result + AStore.Notes('', 'rule', False);
end;

procedure SwitchGlobal(AStore: TStore; ARule: Int64; AOff: Boolean);
begin
  var Mark := Format(';%d;', [ARule]);
  var Off := AStore.State('globaloff').Replace(Mark, '');
  if AOff then
    Off := Off + Mark;
  AStore.SetState('globaloff', Off);
end;

function RuleName(const ARule: TNote): string;
begin
  Result := Format('rule #%d', [ARule.Id]);
  if ARule.Global then
    Result := 'global ' + Result;
end;

function Refusing(const ARules: TArray<TNote>; const ACommand: string; out ARule: TNote): Boolean;
begin
  for var Rule in ARules do
    if (Rule.Command <> '') and TRegEx.IsMatch(ACommand, Rule.Command, [roIgnoreCase, roMultiLine]) then
    begin
      ARule := Rule;
      Exit(True);
    end;
  Result := False;
end;

function Marks(const ARule: TNote): string;
begin
  if ARule.Command <> '' then
    Result := ' (commands are refused)'
  else if ARule.Protect <> '' then
    Result := ' (must not be written: ' + ARule.Protect + ')'
  else if ARule.AtDone then
    Result := ' (before finishing)'
  else if (ARule.Forbid <> '') or (ARule.Require <> '') then
    Result := ' (checked)'
  else
    Result := '';
end;

function Briefing(AStore: TStore; AStale: Boolean): string;
begin
  Result := '';
  if AStore <> nil then
  begin
    Result := Goals(AStore) + Tasks(AStore, MaxTasks);
    // Only the newest handoff counts; older ones stay in "badger notes".
    var Handoffs := AStore.Notes('', 'handoff', False);
    if Handoffs <> nil then
      Result := Result + Format('last handoff #%d (%s): %s'#10, [Handoffs[High(Handoffs)].Id,
        Handoffs[High(Handoffs)].Created, Clip(Handoffs[High(Handoffs)].Text, MaxHandoff)]);
  end;
  for var Rule in AllRules(AStore) do
    Result := Result + Format('%s: %s%s'#10, [RuleName(Rule), Clip(Rule.Text), Marks(Rule)]);
  if AStore <> nil then
  begin
    // Decisions and notes: the newest ones.
    var Items: TArray<TNote> := nil;
    for var Note in AStore.Notes('', '', AStale) do
      if (Note.Kind = 'decision') or (Note.Kind = 'note') then
        Items := Items + [Note];
    for var I := 0 to High(Items) do
      if I >= Length(Items) - MaxNotes then
        Result := Result + Format('%s #%d %s: %s%s'#10, [Items[I].Kind, Items[I].Id, Items[I].Target,
          Clip(Items[I].Text), IfThen(Items[I].Stale <> '', ' (stale: ' + Items[I].Stale + ')')]);
    if Length(Items) > MaxNotes then
      Result := Result + Format('%d older notes and decisions: badger notes'#10, [Length(Items) - MaxNotes]);
  end;
  if Length(Result) > MaxBriefing then
    Result := Result.Substring(0, Result.LastIndexOf(#10, MaxBriefing) + 1) + 'more: badger status'#10;
end;

function Reminder(AStore: TStore): string;
begin
  Result := Goals(AStore) + Tasks(AStore, 3);
end;

function GuidelineFiles(const ARoot: string): TArray<string>;
const
  // Folders that tools and people use for instructions.
  Folders: array[0..6] of string = ('.agents', '.claude', '.codex', '.cursor', '.github', '_dev', 'docs');
var
  Found: TList<string>;

  procedure Look(const AFolder: string; ADepth: Integer);
  begin
    if not TDirectory.Exists(AFolder) then
      Exit;
    for var FileName in TDirectory.GetFiles(AFolder, '*.md') do
    begin
      var Name := UpperCase(TPath.GetFileNameWithoutExtension(FileName));
      if MatchStr(Name, ['AGENTS', 'CLAUDE', 'GEMINI', 'CONTRIBUTING', 'SESSION', 'STATUS']) or
        Name.Contains('RULES') or Name.Contains('GUIDELINES') or Name.Contains('CONVENTIONS') or
        Name.Contains('INSTRUCTIONS') then
        Found.Add(FileName.Substring(Length(ARoot) + 1));
    end;
    if ADepth > 0 then
      for var Folder in TDirectory.GetDirectories(AFolder) do
        Look(Folder, ADepth - 1);
  end;

begin
  Found := TList<string>.Create;
  try
    var Root := ExcludeTrailingPathDelimiter(ARoot);
    Look(Root, 0);
    for var Name in Folders do
      Look(TPath.Combine(Root, Name), 1);
    // A folder below the root can carry instructions of its own.
    if TDirectory.Exists(Root) then
      for var Folder in TDirectory.GetDirectories(Root) do
        if not MatchText(ExtractFileName(Folder), Folders) then
          for var Name in ['AGENTS.md', 'CLAUDE.md'] do
            if TFile.Exists(TPath.Combine(Folder, Name)) then
              Found.Add(TPath.Combine(Folder, Name).Substring(Length(Root) + 1));
    Result := Found.ToArray;
    if Length(Result) > MaxGuidelines then
      SetLength(Result, MaxGuidelines);
  finally
    Found.Free;
  end;
end;

function InMasks(const AMasks, AFile: string): Boolean;
begin
  Result := False;
  for var Part in AMasks.Split([';']) do
  begin
    var Mask := Part.Trim.Replace('/', '\');
    var Out_ := Mask.StartsWith('!');
    if Out_ then
      Mask := Mask.Substring(1);
    if (Mask <> '') and (MatchesMask(AFile, Mask) or MatchesMask(ExtractFileName(AFile), Mask)) then
      Result := not Out_;
  end;
end;

function IsPascal(const AFile: string): Boolean;
begin
  Result := MatchText(ExtractFileExt(AFile), ['.pas', '.pp', '.dpr', '.dpk', '.lpr', '.inc']);
end;

function RuleApplies(const ARule: TNote; const AFile: string): Boolean;
begin
  if ARule.Files = '' then
    Result := IsPascal(AFile)
  else
    Result := InMasks(ARule.Files, AFile);
end;

// The part of a Pascal source that a rule looks at, the rest blanked so that the lines stay where they are.
function Narrowed(const AText, AArea: string): string;
begin
  var Comments := SameText(AArea, 'comments');
  var Strings := SameText(AArea, 'strings');
  var Code := SameText(AArea, 'code');
  if not (Comments or Strings or Code) then
    Exit(AText);
  Result := AText;
  // Everything is blank for comments and strings, and is filled with them; code keeps all but them.
  if not Code then
    for var I := 1 to Length(Result) do
      if (Result[I] <> #13) and (Result[I] <> #10) then
        Result[I] := ' ';
  var Lexer := TLexer.Create(AText);
  try
    var Token := Lexer.Next;
    var Head := True;
    while Token.Kind <> tkEof do
    begin
      // The licence header at the top of a file is not what a rule about comments means.
      Head := Head and (Token.Kind = tkComment);
      var Licence := Head and (ContainsText(Token.Text, 'SPDX-') or ContainsText(Token.Text, 'copyright'));
      var Wanted := Comments and (Token.Kind = tkComment) and not Licence or Strings and (Token.Kind = tkString);
      if Wanted or Code and (Token.Kind in [tkComment, tkString]) then
        for var I := 0 to Length(Token.Text) - 1 do
          if (Token.Offset + I <= Length(Result)) and (Token.Text.Chars[I] <> #13) and (Token.Text.Chars[I] <> #10) then
            if Wanted then
              Result[Token.Offset + I] := Token.Text.Chars[I]
            else
              Result[Token.Offset + I] := ' ';
      Token := Lexer.Next;
    end;
  finally
    Lexer.Free;
  end;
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

// The text of a file as of the last commit; False if there is none.
function CommittedText(const AFile: string; out AText: string): Boolean;
var
  Lines: TArray<string>;
begin
  AText := '';
  Result := RunProgram(Format('git show "HEAD:./%s"', [ExtractFileName(AFile)]), ExtractFileDir(AFile), 30000,
    Lines) = 0;
  if Result then
    AText := string.Join(#10, Lines).TrimLeft([#$FEFF]);
end;

// A line as it is compared between two versions: the two may have been read with different code pages.
function Plain(const ALine: string): string;
begin
  Result := ALine.Trim;
  for var I := 1 to Length(Result) do
    if Ord(Result[I]) > 126 then
      Result[I] := '?';
end;

constructor TRuleCheck.Create(AStore: TStore; const ARoot: string);
begin
  inherited Create;
  if AStore <> nil then
    FRoot := AStore.Root
  else
    FRoot := ExcludeTrailingPathDelimiter(TPath.GetFullPath(ARoot));
  FRules := AllRules(AStore);
  FIgnored := TList<string>.Create;
end;

function TRuleCheck.Relative(const AFile: string): string;
begin
  if AFile.StartsWith(FRoot + '\', True) then
    Result := AFile.Substring(Length(FRoot) + 1)
  else
    Result := AFile;
end;

destructor TRuleCheck.Destroy;
begin
  FIgnored.Free;
  inherited;
end;

function TRuleCheck.Ignored(const AFile: string): Boolean;
var
  Lines: TArray<string>;
begin
  if not FRead then
  begin
    FRead := True;
    if RunProgram('git -c core.quotepath=false ls-files --others --ignored --exclude-standard --directory',
      FRoot, 60000, Lines) = 0 then
      for var Line in Lines do
        if Line <> '' then
          FIgnored.Add(LowerCase(Line.DeQuotedString('"').Replace('/', '\')));
  end;
  var Name := LowerCase(Relative(AFile));
  for var Item in FIgnored do
    if (Name = Item) or Item.EndsWith('\') and Name.StartsWith(Item) then
      Exit(True);
  Result := False;
end;

// The numbers of the lines that break a rule; 0 stands for something that is missing.
function TRuleCheck.Violations(const ARule: TNote; const AFile, AText: string): TArray<Integer>;
begin
  Result := nil;
  if ARule.Forbid <> '' then
  begin
    var Lines := TStringList.Create;
    try
      if IsPascal(AFile) then
        Lines.Text := Narrowed(AText, ARule.Area)
      else
        Lines.Text := AText;
      var Expression := TRegEx.Create(ARule.Forbid);
      for var I := 0 to Lines.Count - 1 do
        // A blanked line holds nothing of the part that is looked at.
        if ((ARule.Area = '') or (Lines[I].Trim <> '')) and Expression.IsMatch(Lines[I]) then
          Result := Result + [I + 1];
    finally
      Lines.Free;
    end;
  end;
  if (ARule.Require <> '') and not TRegEx.IsMatch(AText, ARule.Require) then
    Result := Result + [0];
end;

function TRuleCheck.Check(const AFile: string; ANewOnly: Boolean): TArray<TViolation>;
var
  Text, Before: string;
begin
  Result := nil;
  var Name := Relative(AFile);
  var Wanted: TArray<TNote> := nil;
  for var Rule in FRules do
    if ((Rule.Forbid <> '') or (Rule.Require <> '')) and RuleApplies(Rule, Name) then
      Wanted := Wanted + [Rule];
  // A file that must not be written has nothing to correct.
  if (Wanted = nil) or (Protecting(AFile) <> nil) or Ignored(AFile) or not TextOfFile(AFile, Text) then
    Exit;
  var Committed := ANewOnly and CommittedText(AFile, Before);
  var Lines := TStringList.Create;
  var Earlier := TStringList.Create;
  var Known := TDictionary<string, Integer>.Create;
  try
    Lines.Text := Text;
    Earlier.Text := Before;
    for var Rule in Wanted do
    begin
      // How often each broken line was there before.
      Known.Clear;
      if Committed then
        for var Line in Violations(Rule, AFile, Before) do
        begin
          var Key := '';
          if Line > 0 then
            Key := Plain(Earlier[Line - 1]);
          var Count := 0;
          Known.TryGetValue(Key, Count);
          Known.AddOrSetValue(Key, Count + 1);
        end;
      var Reported := 0;
      for var Line in Violations(Rule, AFile, Text) do
      begin
        var Key := '';
        if Line > 0 then
          Key := Plain(Lines[Line - 1]);
        var Count := 0;
        if Known.TryGetValue(Key, Count) and (Count > 0) then
        begin
          Known[Key] := Count - 1;
          Continue;
        end;
        if Reported = MaxPerRule then
          Break;
        Inc(Reported);
        var Violation: TViolation;
        Violation.FileName := Name;
        Violation.Line := Line;
        Violation.Rule := Rule.Id;
        Violation.Global := Rule.Global;
        Violation.Text := Rule.Text;
        Result := Result + [Violation];
      end;
    end;
  finally
    Known.Free;
    Earlier.Free;
    Lines.Free;
  end;
end;

function TRuleCheck.Protecting(const AFile: string): TArray<TNote>;
begin
  Result := nil;
  var Name := Relative(AFile);
  for var Rule in FRules do
    if (Rule.Protect <> '') and InMasks(Rule.Protect, Name) then
      Result := Result + [Rule];
end;

function TRuleCheck.ProtectedChanges: TArray<TViolation>;
var
  Lines, Untracked: TArray<string>;
begin
  Result := nil;
  var Any := False;
  for var Rule in FRules do
    Any := Any or (Rule.Protect <> '');
  if not Any then
    Exit;
  // A repository without a commit has untracked files only.
  if RunProgram('git -c core.quotepath=false diff --name-only --relative HEAD', FRoot, 60000, Lines) <> 0 then
    Lines := nil;
  if RunProgram('git -c core.quotepath=false ls-files --others --exclude-standard', FRoot, 60000,
    Untracked) = 0 then
    Lines := Lines + Untracked;
  for var Line in Lines do
    if Line <> '' then
    begin
      var FileName := TPath.Combine(FRoot, Line.DeQuotedString('"').Replace('/', '\'));
      for var Rule in Protecting(FileName) do
      begin
        var Violation: TViolation;
        Violation.FileName := Relative(FileName);
        Violation.Line := -1;
        Violation.Rule := Rule.Id;
        Violation.Global := Rule.Global;
        Violation.Text := Rule.Text;
        Result := Result + [Violation];
      end;
    end;
end;

function CheckRules(AStore: TStore; const AFile: string): TArray<TViolation>;
begin
  var Check := TRuleCheck.Create(AStore);
  try
    Result := Check.Check(AFile, False);
  finally
    Check.Free;
  end;
end;

function Describe(AStore: TStore; const AViolation: TViolation): string;
begin
  var Name := Format('rule #%d', [AViolation.Rule]);
  if AViolation.Global then
    Name := 'global ' + Name;
  if AViolation.Line < 0 then
    Result := Format('%s: changed although %s protects it: %s', [AViolation.FileName, Name, AViolation.Text])
  else if AViolation.Line = 0 then
    Result := Format('%s: %s is not met: %s', [AViolation.FileName, Name, AViolation.Text])
  else
    Result := Format('%s(%d): %s: %s', [AViolation.FileName, AViolation.Line, Name, AViolation.Text]);
end;

end.
