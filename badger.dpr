// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
program badger;

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  System.IOUtils,
  System.StrUtils,
  System.Classes,
  Winapi.Windows,
  Winapi.ShellAPI,
  FireDAC.ConsoleUI.Wait,
  BadgerMemory.Lexer in 'src\lang\BadgerMemory.Lexer.pas',
  BadgerMemory.Preprocessor in 'src\lang\BadgerMemory.Preprocessor.pas',
  BadgerMemory.Ast in 'src\lang\BadgerMemory.Ast.pas',
  BadgerMemory.Parser in 'src\lang\BadgerMemory.Parser.pas',
  BadgerMemory.Files in 'src\index\BadgerMemory.Files.pas',
  BadgerMemory.Xml in 'src\index\BadgerMemory.Xml.pas',
  BadgerMemory.Project in 'src\index\BadgerMemory.Project.pas',
  BadgerMemory.Model in 'src\index\BadgerMemory.Model.pas',
  BadgerMemory.Dfm in 'src\index\BadgerMemory.Dfm.pas',
  BadgerMemory.Imports in 'src\index\BadgerMemory.Imports.pas',
  BadgerMemory.Diagnose in 'src\index\BadgerMemory.Diagnose.pas',
  BadgerMemory.Refactor in 'src\index\BadgerMemory.Refactor.pas',
  BadgerMemory.Generate in 'src\index\BadgerMemory.Generate.pas',
  BadgerMemory.Forms in 'src\index\BadgerMemory.Forms.pas',
  BadgerMemory.Dcu in 'src\index\BadgerMemory.Dcu.pas',
  BadgerMemory.Workspace in 'src\index\BadgerMemory.Workspace.pas',
  BadgerMemory.Resolver in 'src\index\BadgerMemory.Resolver.pas',
  BadgerMemory.Features in 'src\index\BadgerMemory.Features.pas',
  BadgerMemory.TreeRules in 'src\index\BadgerMemory.TreeRules.pas',
  BadgerMemory.TypeRules in 'src\index\BadgerMemory.TypeRules.pas',
  BadgerMemory.BugRules in 'src\index\BadgerMemory.BugRules.pas',
  BadgerMemory.Lint in 'src\index\BadgerMemory.Lint.pas',
  BadgerMemory.Store in 'src\index\BadgerMemory.Store.pas',
  BadgerMemory.Knowledge in 'src\index\BadgerMemory.Knowledge.pas',
  BadgerMemory.Check in 'src\index\BadgerMemory.Check.pas',
  BadgerMemory.Coverage in 'src\index\BadgerMemory.Coverage.pas',
  BadgerMemory.Tools in 'src\BadgerMemory.Tools.pas',
  BadgerMemory.Hook in 'src\BadgerMemory.Hook.pas',
  BadgerMemory.Setup in 'src\BadgerMemory.Setup.pas',
  BadgerMemory.Commands in 'src\BadgerMemory.Commands.pas',
  BadgerMemory.Stdio in 'src\server\BadgerMemory.Stdio.pas',
  BadgerMemory.Lsp in 'src\server\BadgerMemory.Lsp.pas',
  BadgerMemory.Mcp in 'src\server\BadgerMemory.Mcp.pas';

const
  Usage =
    'Code'#10 +
    '  badger context <name>          declaration and implementation of a type, method or unit'#10 +
    '  badger find <text>             declarations whose name or signature contains the text'#10 +
    '  badger references <name>       every use, resolved by type'#10 +
    '  badger callers <name>          routines that call a routine'#10 +
    '  badger callees <name>          routines a routine calls'#10 +
    '  badger impact <name>           what a change affects (--depth <n>, 3)'#10 +
    '  badger hierarchy <type>        ancestors and descendants'#10 +
    '  badger dependencies <unit>     units used and units using it'#10 +
    '  badger outline <file|unit>     declarations of a file'#10 +
    '  badger at <file:line:column>   what a name stands for'#10 +
    '  badger lint [<path>]           syntax errors and common mistakes'#10 +
    '  badger settings                project settings that are applied'#10 +
    '  badger signature <name> "<parameters>" [--value n=expr] [--apply]   change a parameter list everywhere'#10 +
    '  badger unused <file> [--apply] units from which nothing is taken'#10 +
    '  badger complete <file> [type]  implementations, accessors, interface methods (--apply)'#10 +
    '  badger add <file> <type> "<declaration>" [--target <body file>] (--apply)'#10 +
    '  badger replace <file> <routine> <code file> (--apply)'#10 +
    '  badger declare <file> <name> <line> [--target <type>] (--apply)'#10 +
    '  badger extract <file> <from-to> <name> (--apply)'#10 +
    '  badger empty <file>            remove methods that do nothing (--apply)'#10 +
    '  badger forward <file>          add missing forward declarations (--apply)'#10 +
    '  badger api <type>              what a class offers, inherited members included'#10 +
    '  badger changed                 check the changed files and the units that use them'#10 +
    '  badger tests [name]            test units reached by the changed files or by a name'#10 +
    '  badger uses <file> <unit> [--implementation]   add a unit to a uses clause'#10 +
    '  badger patch <file> <patch>    exact replacements "<<<< old ==== new >>>>", "-" reads standard input'#10 +
    '  badger build <file.dproj>      build in the IDE, record errors, name earlier solutions (--ide <pid>)'#10 +
    '  badger test <file.dproj>       build and run DUnitX tests, print totals and failures'#10 +
    '  badger setup [--apply]         connect the coding agents (--agent claude|codex, --remove)'#10 +
    '  badger hook                    answer to a hook of a coding agent on standard input'#10 +
    '  badger errors [path]           compile errors found without the compiler'#10 +
    '  badger missing <file>          unknown names and the units that declare them'#10 +
    'Memory'#10 +
    '  badger index [<folder>]        create or update the index'#10 +
    '  badger goal <text> [--keep-going]   what is to be reached; with the option the agent is held while it is open'#10 +
    '  badger task <text>             a step that is still to be done'#10 +
    '  badger done <number>           finish a goal or task'#10 +
    '  badger status                  goals, open tasks, rules and decisions'#10 +
    '  badger rule <text> [--forbid <regex>] [--in comments|code|strings] [--require <regex>] [--files <masks>]'#10 +
    '  badger rule <text> --protect <masks>   files that must not be written'#10 +
    '  badger rule <text> --at done           a check to make before the work counts as finished'#10 +
    '  badger rule <text> --command <regex>   shell commands that are refused'#10 +
    '  badger rule ... --global       a rule for all projects; also: notes --global, forget <n> --global'#10 +
    '  badger rule --off|--on <n>     switch a global rule off or on for this project'#10 +
    '  badger check [file]            what breaks the rules; files that git ignores are left out'#10 +
    '  badger handoff <text>          where the work stands, for the next session'#10 +
    '  badger note|decision <text> [--target <name|file>]'#10 +
    '  badger notes [<name|file>]     recorded entries, outdated ones marked'#10 +
    '  badger forget <number>         remove an entry'#10 +
    '  badger history [<code|text>]   compiler errors and their solutions'#10 +
    '  badger history-import <log>    record the errors of a build output'#10 +
    '  badger solved <number> <text>  record how an error was solved'#10 +
    'Servers'#10 +
    '  badger lsp                     Language Server Protocol on stdin/stdout'#10 +
    '  badger mcp                     Model Context Protocol on stdin/stdout'#10 +
    'Parser'#10 +
    '  badger parse <path>            syntax errors of a tree and timing'#10 +
    '  badger coverage <folder>       share of names the resolver finds'#10 +
    '  badger dcu <file|folder>       interface of compiled units, needs dcu32int.exe'#10 +
    ''#10 +
    'Options: --root <folder>  --db <file>  --max <lines>  --depth <n>  --fpc'#10 +
    '         --platform <name>  --config <name>  --project <file.dproj>'#10 +
    'Exit code: 0 ok, 1 nothing found, 2 wrong call or error.';

var
  Command, Argument, Second, Third, Root, Database, Target: string;
  Platform, Config, Project: string;
  MaxLines: Integer = 200;
  Depth: Integer = 3;
  Fpc: Boolean;
  Apply: Boolean;
  InImplementation: Boolean;
  KeepGoing: Boolean;
  Forbid, Require, Masks, Area, Protect, Moment, Refused, SwitchOff, SwitchOn: string;
  Global, Remove: Boolean;
  Agent: string;
  Ide: Integer;
  Values: TStringList;

// The arguments as the C runtime splits them: a quote inside one is written \". ParamStr does not know that form and
// would join the rest of the line to a text with quotes.
function CommandArguments: TArray<string>;
var
  Count: Integer;
begin
  var Parts := CommandLineToArgvW(GetCommandLine, Count);
  if Parts = nil then
    RaiseLastOSError;
  try
    SetLength(Result, Count);
    var Part := Parts;
    for var I := 0 to Count - 1 do
    begin
      Result[I] := Part^;
      Inc(Part);
    end;
  finally
    LocalFree(HLOCAL(Parts));
  end;
end;

procedure ReadArguments;
var
  I: Integer;
  Value: string;
  Args: TArray<string>;

  function Following: string;
  begin
    if I >= High(Args) then
      raise EArgumentException.Create(Value + ' needs a value');
    Inc(I);
    Result := Args[I];
  end;

begin
  Args := CommandArguments;
  Apply := False;
  Values := TStringList.Create;
  I := 1;
  while I <= High(Args) do
  begin
    Value := Args[I];
    if Value = '--root' then
      Root := Following
    else if Value = '--db' then
      Database := Following
    else if Value = '--max' then
      MaxLines := StrToInt(Following)
    else if Value = '--depth' then
      Depth := StrToInt(Following)
    else if Value = '--target' then
      Target := Following
    else if Value = '--platform' then
      Platform := Following
    else if Value = '--config' then
      Config := Following
    else if Value = '--project' then
      Project := Following
    else if Value = '--keep-going' then
      KeepGoing := True
    else if Value = '--forbid' then
      Forbid := Following
    else if Value = '--require' then
      Require := Following
    else if Value = '--files' then
      Masks := Following
    else if Value = '--in' then
      Area := Following
    else if Value = '--protect' then
      Protect := Following
    else if Value = '--at' then
      Moment := Following
    else if Value = '--command' then
      Refused := Following
    else if Value = '--off' then
      SwitchOff := Following
    else if Value = '--on' then
      SwitchOn := Following
    else if Value = '--agent' then
      Agent := Following
    else if Value = '--remove' then
      Remove := True
    else if Value = '--global' then
      Global := True
    else if Value = '--implementation' then
      InImplementation := True
    else if Value = '--ide' then
      Ide := StrToInt(Following)
    else if Value = '--apply' then
      Apply := True
    else if Value = '--value' then
      Values.Add(Following)
    else if Value = '--fpc' then
      Fpc := True
    else if Command = '' then
      Command := LowerCase(Value)
    else if Argument = '' then
      Argument := Value
    else if Second = '' then
      Second := Value
    else if Third = '' then
      Third := Value
    else
      raise EArgumentException.Create('unexpected argument: ' + Value);
    Inc(I);
  end;
end;

// The nearest folder at or above the current one that holds an index or a repository.
function ProjectRoot: string;
var
  Folder, Parent: string;
begin
  Folder := GetCurrentDir;
  repeat
    if TDirectory.Exists(TPath.Combine(Folder, '.badger')) or TDirectory.Exists(TPath.Combine(Folder, '.git')) then
      Exit(Folder);
    Parent := ExtractFileDir(Folder);
    if (Parent = '') or SameText(Parent, Folder) then
      Exit(GetCurrentDir);
    Folder := Parent;
  until False;
end;

procedure Need(const AValue: string);
begin
  if AValue = '' then
    raise EArgumentException.Create(Usage);
end;

function RuleSpec: TRuleSpec;
begin
  if (Moment <> '') and not SameText(Moment, 'done') then
    raise EArgumentException.Create('--at knows only "done"');
  Result := Default(TRuleSpec);
  Result.Forbid := Forbid;
  Result.Require := Require;
  Result.Files := Masks;
  Result.Area := Area;
  Result.Protect := Protect;
  Result.Command := Refused;
  Result.AtDone := Moment <> '';
end;

// The rules of the user, which hold in every project.
function GlobalCommand(out AText: string): Boolean;
begin
  Result := True;
  var Store := OpenGlobal(True);
  try
    if Command = 'forget' then
    begin
      Result := Store.RemoveNote(StrToInt64(Argument));
      AText := 'done'#10;
    end
    else if Command = 'rule' then
    begin
      if Argument = '' then
        raise EArgumentException.Create('a rule needs a text');
      AText := Format('recorded as global #%d'#10, [Store.AddRule(Argument, RuleSpec)]);
    end
    else
    begin
      AText := '';
      for var Rule in Store.Notes('', 'rule', False) do
        AText := AText + Format('#%d %s'#10, [Rule.Id, Rule.Text]);
      if AText = '' then
        AText := 'no global rule'#10;
    end;
  finally
    Store.Free;
  end;
end;

procedure RunSession;
var
  Session: TSession;
  Text: string;
  Found: Boolean;
  Added, Fixed: Integer;
begin
  Session := TSession.Create(Root, Database, Fpc, Platform, Config, Project);
  try
    Session.MaxLines := MaxLines;
    Found := True;
    Text := '';
    // These work on a name or a file; without one there is nothing to do.
    if MatchText(Command, ['api', 'signature', 'unused', 'complete', 'add', 'replace', 'declare', 'extract', 'empty',
      'forward', 'missing']) then
      Need(Argument);
    if Command = 'index' then
      Found := Session.Index(Text)
    else if Global and MatchText(Command, ['rule', 'notes', 'forget']) then
      Found := GlobalCommand(Text)
    else if (Command = 'rule') and (SwitchOff + SwitchOn <> '') then
    begin
      SwitchGlobal(Session.Store, StrToInt64(SwitchOff + SwitchOn), SwitchOff <> '');
      Text := 'done'#10;
    end
    else if Command = 'notes' then
      Found := Session.Notes(Argument, '', Text)
    else if Command = 'status' then
      Found := Session.Status(Text)
    else if Command = 'check' then
    begin
      Found := Session.Check(Argument, Text);
      // Broken rules are a failure for a script that asks.
      if Found and Text.Contains('rule #') then
        ExitCode := 1;
    end
    else if Command = 'history' then
      Found := Session.History(Argument, Text)
    else if Command = 'settings' then
      Found := Session.Settings(Text)
    else if Command = 'signature' then
      Found := Session.Signature(Argument, Second, Values, Apply, Text)
    else if Command = 'unused' then
      Found := Session.Unused(Argument, Apply, Text)
    else if MatchText(Command, ['complete', 'add', 'replace', 'declare', 'extract', 'empty', 'forward']) then
    begin
      // The new code of "replace" and the body of "add" come from a file.
      if (Command = 'replace') and FileExists(Third) then
        Third := TFile.ReadAllText(Third);
      if (Command = 'add') and FileExists(Target) then
        Target := TFile.ReadAllText(Target);
      if Command = 'add' then
        Found := Session.Generate(Command, Argument, Second, Third, Target, Apply, Text)
      else if Command = 'declare' then
        Found := Session.Generate(Command, Argument, Second, Third, Target, Apply, Text)
      else
        Found := Session.Generate(Command, Argument, Second, Third, '', Apply, Text);
    end
    else if Command = 'tests' then
      Found := Session.Tests(Argument, Text)
    else if Command = 'uses' then
    begin
      Need(Second);
      Found := Session.AddUnit(Argument, Second, InImplementation, Text);
    end
    else if Command = 'build' then
    begin
      Need(Argument);
      if not Session.Build(Argument, Platform, Config, Ide, Text) then
        ExitCode := 1;
    end
    else if Command = 'api' then
      Found := Session.Api(Argument, Text)
    else if Command = 'changed' then
      Found := Session.Changed(Text)
    else if Command = 'errors' then
      Found := Session.Errors(Argument, Text)
    else if Command = 'missing' then
      Found := Session.Missing(Argument, Text)
    else if Command = 'lint' then
      Found := Session.Lint(Argument, Text)
    else
    begin
      Need(Argument);
      if Command = 'context' then
        Found := Session.Context(Argument, Text)
      else if Command = 'find' then
        Found := Session.Find(Argument, 50, Text)
      else if Command = 'references' then
        Found := Session.References(Argument, Text)
      else if Command = 'callers' then
        Found := Session.Callers(Argument, Text)
      else if Command = 'callees' then
        Found := Session.Callees(Argument, Text)
      else if Command = 'impact' then
        Found := Session.Impact(Argument, Depth, Text)
      else if Command = 'hierarchy' then
        Found := Session.Hierarchy(Argument, Text)
      else if Command = 'dependencies' then
        Found := Session.Dependencies(Argument, Text)
      else if Command = 'outline' then
        Found := Session.Outline(Argument, Text)
      else if Command = 'at' then
        Found := Session.At(Argument, Text)
      else if MatchText(Command, ['note', 'decision', 'task', 'handoff']) then
        Text := Format('recorded as #%d'#10, [Session.Store.AddNote(Command, Target, Argument)])
      else if Command = 'goal' then
        Text := Format('recorded as #%d'#10, [Session.Store.AddGoal(Argument, KeepGoing)])
      else if Command = 'rule' then
      begin
        if (Moment <> '') and not SameText(Moment, 'done') then
          raise EArgumentException.Create('--at knows only "done"');
        Text := Format('recorded as #%d'#10, [Session.Store.AddRule(Argument, RuleSpec)]);
      end
      else if Command = 'done' then
      begin
        Found := Session.Store.Finish(StrToInt64(Argument));
        Text := 'done'#10;
      end
      else if Command = 'forget' then
        Found := Session.Store.RemoveNote(StrToInt64(Argument))
      else if Command = 'solved' then
      begin
        Need(Second);
        Found := Session.Store.SolveError(StrToInt64(Argument), Second);
      end
      else if Command = 'history-import' then
      begin
        Session.Store.ImportLog(TFile.ReadAllText(Argument), Added, Fixed);
        Text := Format('%d new errors, %d marked as fixed'#10, [Added, Fixed]);
      end
      else
        raise EArgumentException.Create(Usage);
    end;
    if Found then
      Write(Text)
    else
    begin
      Writeln(ErrOutput, 'nothing found for ', Argument);
      ExitCode := 1;
    end;
  finally
    Session.Free;
  end;
end;

// Writes the cached interface of each compiled unit and names the file.
procedure DcuCommand(const APath: string);
var
  Files: TArray<string>;
  Item, Source: string;
  Missing: Integer;
begin
  if DefaultDcuTool = '' then
    raise EArgumentException.Create('dcu32int.exe not found beside this program or in BADGER_DCU_TOOL');
  if TDirectory.Exists(APath) then
    Files := TDirectory.GetFiles(APath, '*.dcu')
  else
    Files := [TPath.GetFullPath(APath)];
  Missing := 0;
  for Item in Files do
  begin
    Source := DcuInterface(DefaultDcuTool, Item);
    if Source = '' then
    begin
      Inc(Missing);
      Writeln('not readable: ', Item);
    end
    else
      Writeln(Source);
  end;
  if Missing > 0 then
    ExitCode := 1;
end;

procedure Run;
var
  Options: TParseOptions;
  Failed: Integer;
begin
  ReadArguments;
  Need(Command);
  if Command = 'setup' then
  begin
    Write(SetupAgents(ParamStr(0), Agent, Apply, Remove));
    Exit;
  end;
  if Command = 'hook' then
  begin
    RunHook;
    Exit;
  end;
  if Command = 'patch' then
  begin
    Need(Second);
    var Patch := '';
    if Second = '-' then
      Patch := ReadStandardInput
    else
      Patch := TFile.ReadAllText(Second);
    var Report: string;
    if not PatchFile(TPath.GetFullPath(Argument), Patch, Report) then
      ExitCode := 1;
    Write(Report);
    Exit;
  end;
  if Command = 'test' then
  begin
    Need(Argument);
    var Report: string;
    if not TestProject(Argument, Platform, Config, Ide, Report) then
      ExitCode := 1;
    Write(Report);
    Exit;
  end;
  if Command = 'parse' then
  begin
    Need(Argument);
    Options := Default(TParseOptions);
    Options.MaxShown := 100;
    Options.ForceFpc := Fpc;
    Write(ParseReport(Argument, Options, Failed));
    if Failed > 0 then
      ExitCode := 1;
    Exit;
  end;
  if Command = 'coverage' then
  begin
    Need(Argument);
    Write(CoverageReport(Argument, 40));
    Exit;
  end;
  if Command = 'dcu' then
  begin
    Need(Argument);
    DcuCommand(Argument);
    Exit;
  end;
  if (Command = 'index') and (Argument <> '') then
    Root := Argument;
  if Root = '' then
    Root := ProjectRoot;
  if Command = 'lsp' then
    ExitCode := RunLanguageServer
  else if Command = 'mcp' then
    ExitCode := RunMcpServer(Root, Database, Fpc, Platform, Config, Project)
  else
  begin
    if not TDirectory.Exists(Root) then
      raise EArgumentException.Create('no such folder: ' + Root);
    RunSession;
  end;
end;

begin
  SetConsoleOutputCP(CP_UTF8);
  SetTextCodePage(Output, CP_UTF8);
  SetTextCodePage(ErrOutput, CP_UTF8);
  try
    Run;
  except
    on E: EConvertError do
    begin
      Writeln(ErrOutput, E.Message);
      ExitCode := 2;
    end;
    on E: EArgumentException do
    begin
      Writeln(ErrOutput, E.Message);
      ExitCode := 2;
    end;
    on E: Exception do
    begin
      Writeln(ErrOutput, E.ClassName, ': ', E.Message);
      ExitCode := 2;
    end;
  end;
end.
