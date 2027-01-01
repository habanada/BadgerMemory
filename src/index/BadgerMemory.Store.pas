{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// The memory of a project in SQLite: an index of the declarations that follows the files, and what cannot be read
// from them: notes, decisions, rules and compiler errors with their solutions.
unit BadgerMemory.Store;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, FireDAC.Comp.Client, BadgerMemory.Workspace,
  BadgerMemory.Model;

type
  TUpdate = record
    Files: Integer;
    Changed: Integer;
    Removed: Integer;
    Failed: TArray<string>;
  end;

  TFound = record
    Kind, Qualified, Signature, FileName, UnitName: string;
    Line: Integer;
  end;

  TNote = record
    Id: Int64;
    Kind: string;       // "goal", "task", "handoff", "note", "decision" or "rule"
    Target: string;     // qualified symbol or file name, empty for the whole project
    Text, Created: string;
    Stale: string;      // why the note may no longer hold, empty if it does
    Done: string;       // when a goal or task was finished, empty while it is open
    KeepGoing: Boolean; // a goal that asks the agent not to stop while it is open
    // What a rule looks for: a line must not match "Forbid", a file must match "Require".
    Forbid, Require, Files: string;
    Area: string;       // where "Forbid" looks: "comments", "code", "strings" or empty for everything
    Protect: string;    // masks of files that must not be written
    AtDone: Boolean;    // a check to make before the work counts as finished
    Command: string;    // shell commands that are refused
    Global: Boolean;    // a rule of the user, not of the project
  end;

  // The parts of a rule beside its text; all of them are optional.
  TRuleSpec = record
    Forbid, Require, Files, Area, Protect, Command: string;
    AtDone: Boolean;
  end;

  TErrorEntry = record
    Id: Int64;
    Code, Message, FileName, Solution, Created, Fixed: string;
    Line: Integer;
  end;

  TStore = class
  private
    FDb: TFDConnection;
    FRoot: string;
    FWorkspace: TWorkspace;
    procedure CreateSchema;
    procedure Forget(AFile: Int64);
    procedure IndexFile(const AFile, AHash: string; ASize, ATime: Int64);
    function Query(const ASql: string; const AParams: array of Variant): TFDQuery;
    function TargetHash(const ATarget: string; out AHash: string): Boolean;
  public
    // The database lies in <ARoot>\.badger unless ADatabase names another file.
    constructor Create(AWorkspace: TWorkspace; const ARoot, ADatabase: string);
    destructor Destroy; override;
    // Brings the index up to the state on disk: new and changed files are read, deleted ones dropped.
    function Update: TUpdate;
    // Declarations whose qualified name or signature holds the text; at least three characters.
    function Find(const AText: string; ALimit: Integer): TArray<TFound>;
    // Units used by a unit and units using it. False if the name is unknown.
    function Dependencies(const AUnit: string; out AUses, AUsedBy: TArray<string>): Boolean;
    function Relative(const AFile: string): string;

    function AddNote(const AKind, ATarget, AText: string): Int64;
    // A rule that can be checked. AFiles holds file masks separated by ";", empty for Pascal sources.
    function AddRule(const AText, AForbid, ARequire, AFiles: string): Int64; overload;
    function AddRule(const AText: string; const ASpec: TRuleSpec): Int64; overload;
    function AddGoal(const AText: string; AKeepGoing: Boolean): Int64;
    // Marks a goal or task as finished.
    function Finish(AId: Int64): Boolean;
    // Notes of one target, or all; with AKind only of that kind. Without AStale the sources are not compared.
    function Notes(const ATarget, AKind: string; AStale: Boolean = True): TArray<TNote>;
    // Values that the hooks keep between two calls.
    function State(const AKey: string): string;
    procedure SetState(const AKey, AValue: string);
    function RemoveNote(AId: Int64): Boolean;

    function AddError(const ACode, AMessage, AFile: string; ALine: Integer; const ASolution: string): Int64;
    function SolveError(AId: Int64; const ASolution: string): Boolean;
    // Errors with that code or with the text in the message, newest first.
    function Errors(const AFilter: string; ALimit: Integer): TArray<TErrorEntry>;
    // Reads the messages of a build log. Open errors that are no longer in it are marked as fixed.
    function ImportLog(const ALog: string; out AAdded, AFixed: Integer): Boolean;
    property Root: string read FRoot;
  end;

implementation

uses
  System.IOUtils, System.Hash, System.Variants, System.DateUtils, System.StrUtils, System.RegularExpressions,
  System.RegularExpressionsCore,
  FireDAC.Stan.Def, FireDAC.Stan.Async, FireDAC.Stan.Param, FireDAC.DApt, FireDAC.Phys.SQLite,
  FireDAC.Phys.SQLiteWrapper.Stat, Data.DB, BadgerMemory.Files, BadgerMemory.Features;

const
  // The index tables are rebuilt when this changes; notes and errors are kept.
  SchemaVersion = 3;

// The memory of a project is private: its folder ignores itself, so no file of the repository has to change.
procedure HideFromGit(const AFolder: string);
begin
  var Ignore := TPath.Combine(AFolder, '.gitignore');
  if not TFile.Exists(Ignore) then
    TFile.WriteAllText(Ignore, '*'#10, TEncoding.ANSI);
end;

constructor TStore.Create(AWorkspace: TWorkspace; const ARoot, ADatabase: string);
var
  Database: string;
begin
  inherited Create;
  FWorkspace := AWorkspace;
  FRoot := ExcludeTrailingPathDelimiter(TPath.GetFullPath(ARoot));
  Database := ADatabase;
  if Database = '' then
    Database := FRoot + '\.badger\index.db';
  ForceDirectories(ExtractFilePath(TPath.GetFullPath(Database)));
  if ADatabase = '' then
    HideFromGit(FRoot + '\.badger');
  FDb := TFDConnection.Create(nil);
  FDb.DriverName := 'SQLite';
  FDb.Params.Database := Database;
  FDb.Params.Values['LockingMode'] := 'Normal';
  FDb.Params.Values['BusyTimeout'] := '10000';
  FDb.Open;
  // Patterns of rules can begin or end with white space.
  FDb.FormatOptions.StrsTrim := False;
  CreateSchema;
end;

destructor TStore.Destroy;
begin
  FDb.Free;
  inherited;
end;

procedure TStore.CreateSchema;
const
  Index: array[0..11] of string = (
    'DROP TABLE IF EXISTS files',
    'DROP TABLE IF EXISTS symbols',
    'DROP TABLE IF EXISTS uses_',
    'DROP TABLE IF EXISTS names',
    'CREATE TABLE files (id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE COLLATE NOCASE, unit TEXT COLLATE NOCASE,' +
    ' hash TEXT, size INTEGER, time INTEGER)',
    'CREATE TABLE symbols (id INTEGER PRIMARY KEY, file INTEGER NOT NULL, kind TEXT, qualified TEXT COLLATE NOCASE,' +
    ' signature TEXT, line INTEGER)',
    'CREATE TABLE uses_ (file INTEGER NOT NULL, unit TEXT COLLATE NOCASE, interface INTEGER)',
    'CREATE VIRTUAL TABLE names USING fts5(qualified, signature, tokenize = "trigram")',
    'CREATE INDEX symbols_file ON symbols(file)',
    'CREATE INDEX uses_file ON uses_(file)',
    'CREATE INDEX uses_unit ON uses_(unit)',
    'CREATE INDEX files_unit ON files(unit)');
  Added: array[0..8] of string = ('done TEXT', 'keep INTEGER', 'forbid TEXT', 'require TEXT', 'files TEXT',
    'area TEXT', 'protect TEXT', 'atdone INTEGER', 'command TEXT');
  Knowledge: array[0..2] of string = (
    'CREATE TABLE IF NOT EXISTS state (key TEXT PRIMARY KEY, value TEXT)',
    'CREATE TABLE IF NOT EXISTS notes (id INTEGER PRIMARY KEY, kind TEXT NOT NULL, target TEXT COLLATE NOCASE,' +
    ' text TEXT NOT NULL, hash TEXT, created TEXT)',
    'CREATE TABLE IF NOT EXISTS errors (id INTEGER PRIMARY KEY, code TEXT COLLATE NOCASE, message TEXT,' +
    ' file TEXT COLLATE NOCASE, line INTEGER, solution TEXT, created TEXT, fixed TEXT)');
var
  Statement: string;
begin
  for Statement in Knowledge do
    FDb.ExecSQL(Statement);
  // Columns that came later; what is recorded stays.
  for Statement in Added do
    if FDb.ExecSQLScalar('SELECT count(*) FROM pragma_table_info(''notes'') WHERE name = ''' +
      Statement.Split([' '])[0] + '''') = 0 then
      FDb.ExecSQL('ALTER TABLE notes ADD COLUMN ' + Statement);
  if FDb.ExecSQLScalar('PRAGMA user_version') = SchemaVersion then
    Exit;
  FDb.StartTransaction;
  try
    for Statement in Index do
      FDb.ExecSQL(Statement);
    FDb.ExecSQL('PRAGMA user_version = ' + IntToStr(SchemaVersion));
    FDb.Commit;
  except
    FDb.Rollback;
    raise;
  end;
end;

function TStore.Query(const ASql: string; const AParams: array of Variant): TFDQuery;
var
  I: Integer;
begin
  Result := TFDQuery.Create(nil);
  try
    Result.Connection := FDb;
    Result.ResourceOptions.MacroCreate := False;
    Result.ResourceOptions.EscapeExpand := False;
    Result.SQL.Text := ASql;
    // An empty string does not tell FireDAC the type of a parameter.
    for I := 0 to High(AParams) do
      if VarIsStr(AParams[I]) then
      begin
        Result.Params[I].DataType := ftWideString;
        Result.Params[I].AsWideString := AParams[I];
      end
      else
      begin
        Result.Params[I].DataType := ftLargeint;
        Result.Params[I].AsLargeInt := AParams[I];
      end;
    Result.Open;
  except
    Result.Free;
    raise;
  end;
end;

function TStore.Relative(const AFile: string): string;
begin
  if AFile.StartsWith(FRoot + '\', True) then
    Result := AFile.Substring(Length(FRoot) + 1)
  else
    Result := AFile;
end;

procedure TStore.Forget(AFile: Int64);
begin
  FDb.ExecSQL('DELETE FROM names WHERE rowid IN (SELECT id FROM symbols WHERE file = ?)', [AFile]);
  FDb.ExecSQL('DELETE FROM symbols WHERE file = ?', [AFile]);
  FDb.ExecSQL('DELETE FROM uses_ WHERE file = ?', [AFile]);
  FDb.ExecSQL('DELETE FROM files WHERE id = ?', [AFile]);
end;

procedure TStore.IndexFile(const AFile, AHash: string; ASize, ATime: Int64);
var
  Model: TUnitModel;
  Symbol: TSymbol;
  Parent: TSymbol;
  Used: string;
  Id, SymbolId: Int64;
begin
  Model := FWorkspace.ParseText(AFile, FWorkspace.TextOf(AFile));
  try
    FDb.ExecSQL('INSERT INTO files (path, unit, hash, size, time) VALUES (?, ?, ?, ?, ?)',
      [AFile, Model.Name, AHash, ASize, ATime]);
    Id := FDb.ExecSQLScalar('SELECT last_insert_rowid()');
    for Symbol in Model.Symbols do
    begin
      if (Symbol.Name = '') or (Symbol.Kind in [skUnit, skParam, skLocal, skTypeParam]) then
        Continue;
      Parent := Symbol.Parent;
      if (Parent <> nil) and Parent.IsRoutine then
        Continue;
      FDb.ExecSQL('INSERT INTO symbols (file, kind, qualified, signature, line) VALUES (?, ?, ?, ?, ?)',
        [Id, KindNames[Symbol.Kind], Symbol.QualifiedName, Symbol.Signature, Symbol.Line]);
      SymbolId := FDb.ExecSQLScalar('SELECT last_insert_rowid()');
      FDb.ExecSQL('INSERT INTO names (rowid, qualified, signature) VALUES (?, ?, ?)',
        [SymbolId, Symbol.QualifiedName, Symbol.Signature]);
    end;
    for Used in Model.UsesInterface do
      FDb.ExecSQL('INSERT INTO uses_ (file, unit, interface) VALUES (?, ?, 1)', [Id, Used]);
    for Used in Model.UsesImplementation do
      FDb.ExecSQL('INSERT INTO uses_ (file, unit, interface) VALUES (?, ?, 0)', [Id, Used]);
  finally
    Model.Free;
  end;
end;

function TStore.Update: TUpdate;
type
  TKnown = record
    Id, Size, Time: Int64;
    Hash: string;
  end;
var
  Known: TDictionary<string, TKnown>;
  Data: TFDQuery;
  Entry: TKnown;
  FileName, Key, Hash: string;
  Size, Time: Int64;
  Stamp: TDateTime;
begin
  Result := Default(TUpdate);
  Known := TDictionary<string, TKnown>.Create;
  try
    Data := Query('SELECT id, path, hash, size, time FROM files', []);
    try
      while not Data.Eof do
      begin
        Entry.Id := Data.Fields[0].AsLargeInt;
        Entry.Hash := Data.Fields[2].AsString;
        Entry.Size := Data.Fields[3].AsLargeInt;
        Entry.Time := Data.Fields[4].AsLargeInt;
        Known.Add(LowerCase(Data.Fields[1].AsString), Entry);
        Data.Next;
      end;
    finally
      Data.Free;
    end;
    FDb.StartTransaction;
    try
      for FileName in FWorkspace.RootFiles do
      begin
        Inc(Result.Files);
        Key := LowerCase(FileName);
        try
          Size := TFile.GetSize(FileName);
          Stamp := TFile.GetLastWriteTimeUtc(FileName);
          Time := DateTimeToUnix(Stamp) * 1000 + MilliSecondOf(Stamp);
          if Known.TryGetValue(Key, Entry) then
          begin
            Known.Remove(Key);
            if (Entry.Size = Size) and (Entry.Time = Time) then
              Continue;
            Hash := THashSHA2.GetHashStringFromFile(FileName);
            // Only the time stamp moved.
            if Entry.Hash = Hash then
            begin
              FDb.ExecSQL('UPDATE files SET size = ?, time = ? WHERE id = ?', [Size, Time, Entry.Id]);
              Continue;
            end;
            Forget(Entry.Id);
          end
          else
            Hash := THashSHA2.GetHashStringFromFile(FileName);
          IndexFile(FileName, Hash, Size, Time);
          Inc(Result.Changed);
        except
          on E: Exception do
            Result.Failed := Result.Failed + [Relative(FileName) + ': ' + E.Message];
        end;
      end;
      // What is left was not found on disk.
      for Entry in Known.Values do
      begin
        Forget(Entry.Id);
        Inc(Result.Removed);
      end;
      FDb.Commit;
    except
      FDb.Rollback;
      raise;
    end;
  finally
    Known.Free;
  end;
end;

function TStore.Find(const AText: string; ALimit: Integer): TArray<TFound>;
var
  Data: TFDQuery;
  Item: TFound;
begin
  if Length(AText) < 3 then
    raise EArgumentException.Create('find needs at least three characters');
  Result := nil;
  // Quoted, the text is one string for the trigram index and not a query expression. Matches in the name rank
  // before matches in the signature.
  Data := Query('SELECT s.kind, s.qualified, s.signature, f.path, f.unit, s.line FROM names n' +
    ' JOIN symbols s ON s.id = n.rowid JOIN files f ON f.id = s.file WHERE names MATCH ?' +
    ' ORDER BY instr(lower(s.qualified), lower(?)) = 0, length(s.qualified), s.qualified LIMIT ?',
    ['"' + AText.Replace('"', '""') + '"', AText, ALimit]);
  try
    while not Data.Eof do
    begin
      Item.Kind := Data.Fields[0].AsString;
      Item.Qualified := Data.Fields[1].AsString;
      Item.Signature := Data.Fields[2].AsString;
      Item.FileName := Data.Fields[3].AsString;
      Item.UnitName := Data.Fields[4].AsString;
      Item.Line := Data.Fields[5].AsInteger;
      Result := Result + [Item];
      Data.Next;
    end;
  finally
    Data.Free;
  end;
end;

function TStore.Dependencies(const AUnit: string; out AUses, AUsedBy: TArray<string>): Boolean;

  function List(const ASql: string): TArray<string>;
  var
    Data: TFDQuery;
  begin
    Result := nil;
    Data := Query(ASql, [AUnit]);
    try
      while not Data.Eof do
      begin
        Result := Result + [Data.Fields[0].AsString];
        Data.Next;
      end;
    finally
      Data.Free;
    end;
  end;

begin
  Result := List('SELECT unit FROM files WHERE unit = :u UNION SELECT unit FROM uses_ WHERE unit = :u') <> nil;
  // A unit of the index is marked with "*"; the others come from the libraries.
  AUses := List('SELECT DISTINCT u.unit || CASE WHEN EXISTS (SELECT 1 FROM files x WHERE x.unit = u.unit)' +
    ' THEN '' *'' ELSE '''' END FROM uses_ u JOIN files f ON f.id = u.file WHERE f.unit = ? ORDER BY 1');
  AUsedBy := List('SELECT DISTINCT f.unit || CASE WHEN u.interface THEN '' (interface)'' ELSE '''' END' +
    ' FROM uses_ u JOIN files f ON f.id = u.file WHERE u.unit = ? ORDER BY 1');
end;

{ Notes }

// The hash of the source of a symbol or file; a note about it is stale when it changes.
function TStore.TargetHash(const ATarget: string; out AHash: string): Boolean;
var
  Features: TFeatures;
  Info: TSymbolInfo;
  Text: TStringBuilder;
  Path: string;

  procedure Add(const ALocation: TLocation);
  var
    Lines: TStringList;
    I: Integer;
  begin
    if ALocation.FileName = '' then
      Exit;
    Lines := TStringList.Create;
    try
      Lines.Text := FWorkspace.TextOf(ALocation.FileName);
      for I := ALocation.Line to ALocation.EndLine do
        if (I >= 1) and (I <= Lines.Count) then
          Text.AppendLine(Lines[I - 1].Trim);
    finally
      Lines.Free;
    end;
  end;

begin
  AHash := '';
  Path := ATarget;
  if not TPath.IsPathRooted(Path) then
    Path := TPath.Combine(FRoot, Path);
  if IsSourceFile(Path, True) and TFile.Exists(Path) then
  begin
    AHash := THashSHA2.GetHashStringFromFile(Path);
    Exit(True);
  end;
  Features := TFeatures.Create(FWorkspace);
  Text := TStringBuilder.Create;
  try
    Result := False;
    for Info in Features.Lookup(ATarget) do
    begin
      Add(Info.Declaration);
      Add(Info.Implementation_);
      Result := True;
    end;
    if Result then
      AHash := THashSHA2.GetHashString(Text.ToString);
  finally
    Text.Free;
    Features.Free;
  end;
end;

function TStore.AddNote(const AKind, ATarget, AText: string): Int64;
var
  Hash: string;
begin
  Hash := '';
  if (ATarget <> '') and not TargetHash(ATarget, Hash) then
    raise EArgumentException.CreateFmt('"%s" is neither a symbol nor a file of the project', [ATarget]);
  FDb.ExecSQL('INSERT INTO notes (kind, target, text, hash, created) VALUES (?, ?, ?, ?, ?)',
    [AKind, ATarget, AText, Hash, FormatDateTime('yyyy-mm-dd hh:nn', Now)]);
  Result := FDb.ExecSQLScalar('SELECT last_insert_rowid()');
end;

function TStore.AddRule(const AText, AForbid, ARequire, AFiles: string): Int64;
begin
  var Spec := Default(TRuleSpec);
  Spec.Forbid := AForbid;
  Spec.Require := ARequire;
  Spec.Files := AFiles;
  Result := AddRule(AText, Spec);
end;

function TStore.AddRule(const AText: string; const ASpec: TRuleSpec): Int64;
begin
  if (ASpec.Area <> '') and not MatchText(ASpec.Area, ['comments', 'code', 'strings']) then
    raise EArgumentException.CreateFmt('"%s" is none of comments, code and strings', [ASpec.Area]);
  // A pattern that cannot be read is refused now and not when a file is checked.
  for var Pattern in [ASpec.Forbid, ASpec.Require, ASpec.Command] do
    if Pattern <> '' then
      try
        TRegEx.IsMatch('', Pattern);
      except
        on E: ERegularExpressionError do
          raise EArgumentException.CreateFmt('"%s" is no regular expression: %s', [Pattern, E.Message]);
      end;
  Result := AddNote('rule', '', AText);
  FDb.ExecSQL('UPDATE notes SET forbid = ?, require = ?, files = ?, area = ?, protect = ?, atdone = ?, command = ? WHERE id = ?',
    [ASpec.Forbid, ASpec.Require, ASpec.Files, LowerCase(ASpec.Area), ASpec.Protect, Ord(ASpec.AtDone), ASpec.Command,
    Result]);
end;

function TStore.AddGoal(const AText: string; AKeepGoing: Boolean): Int64;
begin
  Result := AddNote('goal', '', AText);
  if AKeepGoing then
    FDb.ExecSQL('UPDATE notes SET keep = 1 WHERE id = ?', [Result]);
end;

function TStore.Finish(AId: Int64): Boolean;
begin
  Result := FDb.ExecSQL('UPDATE notes SET done = ? WHERE id = ? AND kind IN (''goal'', ''task'')',
    [FormatDateTime('yyyy-mm-dd hh:nn', Now), AId]) > 0;
end;

function TStore.State(const AKey: string): string;
begin
  var Data := Query('SELECT value FROM state WHERE key = ?', [AKey]);
  try
    if Data.Eof then
      Result := ''
    else
      Result := Data.Fields[0].AsString;
  finally
    Data.Free;
  end;
end;

procedure TStore.SetState(const AKey, AValue: string);
begin
  FDb.ExecSQL('INSERT OR REPLACE INTO state (key, value) VALUES (?, ?)', [AKey, AValue]);
end;

function TStore.Notes(const ATarget, AKind: string; AStale: Boolean): TArray<TNote>;
var
  Data: TFDQuery;
  Item: TNote;
  Hash, Current: string;
begin
  Result := nil;
  Data := Query('SELECT id, kind, target, text, hash, created, done, keep, forbid, require, files, area,' +
    ' protect, atdone, command FROM notes' +
    ' WHERE (:t = '''' OR target = :t)' +
    ' AND (:k = '''' OR kind = :k) ORDER BY id', [ATarget, AKind]);
  try
    while not Data.Eof do
    begin
      Item.Id := Data.Fields[0].AsLargeInt;
      Item.Kind := Data.Fields[1].AsString;
      Item.Target := Data.Fields[2].AsString;
      Item.Text := Data.Fields[3].AsString;
      Hash := Data.Fields[4].AsString;
      Item.Created := Data.Fields[5].AsString;
      Item.Done := Data.Fields[6].AsString;
      Item.KeepGoing := Data.Fields[7].AsString = '1';
      Item.Forbid := Data.Fields[8].AsString;
      Item.Require := Data.Fields[9].AsString;
      Item.Files := Data.Fields[10].AsString;
      Item.Area := Data.Fields[11].AsString;
      Item.Protect := Data.Fields[12].AsString;
      Item.AtDone := Data.Fields[13].AsString = '1';
      Item.Command := Data.Fields[14].AsString;
      Item.Global := False;
      Item.Stale := '';
      if AStale and (Item.Target <> '') then
        if not TargetHash(Item.Target, Current) then
          Item.Stale := 'the target no longer exists'
        else if Current <> Hash then
          Item.Stale := 'the target changed since the note was written';
      Result := Result + [Item];
      Data.Next;
    end;
  finally
    Data.Free;
  end;
end;

function TStore.RemoveNote(AId: Int64): Boolean;
begin
  Result := FDb.ExecSQL('DELETE FROM notes WHERE id = ?', [AId]) > 0;
end;

{ Errors }

function TStore.AddError(const ACode, AMessage, AFile: string; ALine: Integer; const ASolution: string): Int64;
begin
  FDb.ExecSQL('INSERT INTO errors (code, message, file, line, solution, created, fixed) VALUES (?, ?, ?, ?, ?, ?, '''')',
    [ACode, AMessage, AFile, ALine, ASolution, FormatDateTime('yyyy-mm-dd hh:nn', Now)]);
  Result := FDb.ExecSQLScalar('SELECT last_insert_rowid()');
end;

function TStore.SolveError(AId: Int64; const ASolution: string): Boolean;
begin
  Result := FDb.ExecSQL('UPDATE errors SET solution = ?, fixed = CASE WHEN fixed = '''' THEN ? ELSE fixed END' +
    ' WHERE id = ?', [ASolution, FormatDateTime('yyyy-mm-dd hh:nn', Now), AId]) > 0;
end;

function TStore.Errors(const AFilter: string; ALimit: Integer): TArray<TErrorEntry>;
var
  Data: TFDQuery;
  Item: TErrorEntry;
begin
  Result := nil;
  Data := Query('SELECT id, code, message, file, line, solution, created, fixed FROM errors WHERE :f = ''''' +
    ' OR code = :f OR instr(lower(message), lower(:f)) > 0 OR instr(lower(file), lower(:f)) > 0' +
    ' ORDER BY solution = '''', id DESC LIMIT :n', [AFilter, ALimit]);
  try
    while not Data.Eof do
    begin
      Item.Id := Data.Fields[0].AsLargeInt;
      Item.Code := Data.Fields[1].AsString;
      Item.Message := Data.Fields[2].AsString;
      Item.FileName := Data.Fields[3].AsString;
      Item.Line := Data.Fields[4].AsInteger;
      Item.Solution := Data.Fields[5].AsString;
      Item.Created := Data.Fields[6].AsString;
      Item.Fixed := Data.Fields[7].AsString;
      Result := Result + [Item];
      Data.Next;
    end;
  finally
    Data.Free;
  end;
end;

function TStore.ImportLog(const ALog: string; out AAdded, AFixed: Integer): Boolean;
var
  Match: TMatch;
  Data: TFDQuery;
  Present: TDictionary<string, Boolean>;
  Open: TList<Int64>;
  Key, Now_: string;
  Id: Int64;
begin
  AAdded := 0;
  AFixed := 0;
  Present := TDictionary<string, Boolean>.Create;
  Open := TList<Int64>.Create;
  try
    // "[dcc64 Error] Unit.pas(12): E2003 ..." and "Unit.pas(12,5) Fatal: F2063 ..." of the common log forms.
    for Match in TRegEx.Matches(ALog, '([^\s\]\[:][^\r\n\(\]]*?\.(?:pas|dpr|dpk|inc|pp|lpr))\((\d+)(?:,\d+)?\)[^\r\n]*?' +
      '\b([EF]\d{4})\b:?\s*([^\r\n]*)', [roIgnoreCase]) do
    begin
      Key := LowerCase(Match.Groups[3].Value + '|' + ExtractFileName(Match.Groups[1].Value) + '|' +
        Match.Groups[4].Value.Trim);
      if Present.ContainsKey(Key) then
        Continue;
      Present.Add(Key, True);
      Data := Query('SELECT id FROM errors WHERE code = ? AND message = ? AND file = ? AND fixed = ''''',
        [Match.Groups[3].Value, Match.Groups[4].Value.Trim, ExtractFileName(Match.Groups[1].Value)]);
      try
        if Data.Eof then
        begin
          AddError(Match.Groups[3].Value, Match.Groups[4].Value.Trim, ExtractFileName(Match.Groups[1].Value),
            StrToIntDef(Match.Groups[2].Value, 0), '');
          Inc(AAdded);
        end;
      finally
        Data.Free;
      end;
    end;
    Data := Query('SELECT id, code, file, message FROM errors WHERE fixed = ''''', []);
    try
      while not Data.Eof do
      begin
        Key := LowerCase(Data.Fields[1].AsString + '|' + Data.Fields[2].AsString + '|' + Data.Fields[3].AsString);
        if not Present.ContainsKey(Key) then
          Open.Add(Data.Fields[0].AsLargeInt);
        Data.Next;
      end;
    finally
      Data.Free;
    end;
    Now_ := FormatDateTime('yyyy-mm-dd hh:nn', Now);
    for Id in Open do
    begin
      FDb.ExecSQL('UPDATE errors SET fixed = ? WHERE id = ?', [Now_, Id]);
      Inc(AFixed);
    end;
    Result := Present.Count > 0;
  finally
    Open.Free;
    Present.Free;
  end;
end;

end.
