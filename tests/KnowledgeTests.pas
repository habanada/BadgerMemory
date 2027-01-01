// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
unit KnowledgeTests;

interface

uses
  DUnitX.TestFramework, BadgerMemory.Workspace, BadgerMemory.Store;

type
  // Goals, tasks and rules, and what the hooks of an agent make of them.
  [TestFixture]
  TKnowledgeTests = class
  private
    FFolder: string;
    FWorkspace: TWorkspace;
    FStore: TStore;
    function Put(const AName, AText: string): string;
    function Event(const AName: string; const APairs: string = ''): string;
    function Edit(const AEvent, AFile: string): string;
    procedure Git(const AArguments: string);
    function Shell(const ACommand: string): string;
    procedure GlobalRule(const AText: string; const ASpec: TRuleSpec);
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure FinishedTasksLeaveTheBriefing;
    [Test]
    procedure RulesAreCheckedInTheirFiles;
    [Test]
    procedure BadPatternsAreRefused;
    [Test]
    procedure SessionStartNamesGoalsAndRules;
    [Test]
    procedure PromptsAreRemindedOfOpenWork;
    [Test]
    procedure RulesAreShownOncePerSession;
    [Test]
    procedure WrittenFilesAreChecked;
    [Test]
    procedure PatchesAreRead;
    [Test]
    procedure KeepGoingHoldsWithoutLooping;
    [Test]
    procedure OnlyNewViolationsAreReported;
    [Test]
    procedure RulesLookIntoCommentsOrCode;
    [Test]
    procedure ProtectedFilesAreRefused;
    [Test]
    procedure FilesIgnoredByGitAreLeftOut;
    [Test]
    procedure FinishingChecksAreAskedOnceAfterEdits;
    [Test]
    procedure InstructionsOfTheProjectAreFound;
    [Test]
    procedure TheBriefingStaysSmall;
    [Test]
    procedure GlobalRulesHoldInEveryRepository;
    [Test]
    procedure AProjectCanSwitchAGlobalRuleOff;
    [Test]
    procedure CommandsAreRefused;
    [Test]
    procedure ALicenceHeaderIsNoComment;
  end;

implementation

uses
  System.SysUtils, System.IOUtils, BadgerMemory.Knowledge, BadgerMemory.Hook, BadgerMemory.Tools, Winapi.Windows;

procedure TKnowledgeTests.Setup;
begin
  FFolder := TPath.Combine(TPath.GetTempPath, 'badger-knowledge-' + TGUID.NewGuid.ToString);
  TDirectory.CreateDirectory(FFolder);
  Git('init -q');
  // The rules of whoever runs the tests stay out of them.
  SetEnvironmentVariable('BADGER_HOME', PChar(FFolder + '.home'));
  FWorkspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  FStore := TStore.Create(FWorkspace, FFolder, '');
end;

procedure TKnowledgeTests.Git(const AArguments: string);
var
  Lines: TArray<string>;
begin
  Assert.AreEqual(0, RunProgram('git -c user.name=test -c user.email=test@example.invalid ' + AArguments, FFolder,
    30000, Lines), AArguments);
end;

procedure TKnowledgeTests.TearDown;
begin
  FreeAndNil(FStore);
  FreeAndNil(FWorkspace);
  // git writes its objects read-only.
  if TDirectory.Exists(FFolder) then
  begin
    for var FileName in TDirectory.GetFiles(FFolder, '*', TSearchOption.soAllDirectories) do
      FileSetReadOnly(FileName, False);
    TDirectory.Delete(FFolder, True);
  end;
  if TDirectory.Exists(FFolder + '.home') then
    TDirectory.Delete(FFolder + '.home', True);
  SetEnvironmentVariable('BADGER_HOME', nil);
end;

function TKnowledgeTests.Shell(const ACommand: string): string;
begin
  Result := HookAnswer(Format('{"hook_event_name":"PreToolUse","session_id":"s","cwd":"%s","tool_name":"Bash",' +
    '"tool_input":{"command":"%s"}}', [FFolder.Replace('\', '/'), ACommand]));
end;

procedure TKnowledgeTests.GlobalRule(const AText: string; const ASpec: TRuleSpec);
begin
  var Store := OpenGlobal(True);
  try
    Store.AddRule(AText, ASpec);
  finally
    Store.Free;
  end;
end;

function TKnowledgeTests.Put(const AName, AText: string): string;
begin
  Result := TPath.Combine(FFolder, AName);
  ForceDirectories(ExtractFilePath(Result));
  TFile.WriteAllText(Result, AText, TEncoding.UTF8);
end;

function TKnowledgeTests.Event(const AName: string; const APairs: string): string;
begin
  Result := HookAnswer(Format('{"hook_event_name":"%s","cwd":"%s","session_id":"s1"%s}',
    [AName, FFolder.Replace('\', '\\'), APairs]));
end;

function TKnowledgeTests.Edit(const AEvent, AFile: string): string;
begin
  Result := Event(AEvent, Format(',"tool_name":"Edit","tool_input":{"file_path":"%s"}', [AFile.Replace('\', '\\')]));
end;

procedure TKnowledgeTests.FinishedTasksLeaveTheBriefing;
begin
  FStore.AddGoal('Ship the parser', False);
  var First := FStore.AddNote('task', '', 'Write the lexer');
  FStore.AddNote('task', '', 'Write the tests');
  Assert.IsTrue(FStore.Finish(First));
  Assert.IsFalse(FStore.Finish(FStore.AddNote('note', '', 'A note is never finished')));
  var Text := Briefing(FStore, False);
  Assert.Contains(Text, 'Ship the parser');
  Assert.Contains(Text, 'Write the tests');
  Assert.DoesNotContain(Text, 'Write the lexer');
  Assert.AreEqual('*', TFile.ReadAllText(TPath.Combine(FFolder, '.badger\.gitignore')).Trim);
end;

procedure TKnowledgeTests.RulesAreCheckedInTheirFiles;
begin
  FStore.AddRule('No "with"', '\bwith\b.+\bdo\b', '', '');
  FStore.AddRule('Licence header', '', 'SPDX-License-Identifier', 'src\*.pas');
  var Bad := Put('src\Bad.pas', 'unit Bad;'#13#10'begin'#13#10'  with Item do'#13#10);
  var Found := CheckRules(FStore, Bad);
  Assert.AreEqual(2, Integer(Length(Found)));
  Assert.AreEqual(3, Found[0].Line);
  Assert.AreEqual(0, Found[1].Line);
  // The header is asked for below "src" only, and text files are not Pascal sources.
  Assert.AreEqual(0, Integer(Length(CheckRules(FStore, Put('Other.pas', 'unit Other;')))));
  Assert.AreEqual(0, Integer(Length(CheckRules(FStore, Put('Read.md', 'with that do')))));
end;

procedure TKnowledgeTests.BadPatternsAreRefused;
begin
  var Refused := False;
  try
    FStore.AddRule('Broken', '(unclosed', '', '');
  except
    on EArgumentException do
      Refused := True;
  end;
  Assert.IsTrue(Refused);
  Assert.AreEqual(0, Integer(Length(FStore.Notes('', 'rule', False))));
end;

procedure TKnowledgeTests.SessionStartNamesGoalsAndRules;
begin
  Assert.AreEqual('', Event('SessionStart'));
  FStore.AddGoal('Finish the importer', True);
  FStore.AddNote('rule', '', 'English comments only');
  var Text := Event('SessionStart', ',"source":"compact"');
  Assert.Contains(Text, 'Finish the importer');
  Assert.Contains(Text, 'English comments only');
  Assert.Contains(Text, 'compacted');
end;

procedure TKnowledgeTests.PromptsAreRemindedOfOpenWork;
begin
  FStore.AddNote('rule', '', 'A rule alone is no reminder');
  Assert.AreEqual('', Event('UserPromptSubmit'));
  FStore.AddNote('task', '', 'Port the reader');
  Assert.Contains(Event('UserPromptSubmit'), 'Port the reader');
end;

procedure TKnowledgeTests.RulesAreShownOncePerSession;
begin
  FStore.AddNote('rule', '', 'Guard every allocation');
  var FileName := Put('Unit1.pas', 'unit Unit1;');
  Assert.Contains(Edit('PreToolUse', FileName), 'Guard every allocation');
  Assert.AreEqual('', Edit('PreToolUse', FileName));
  Event('SessionStart', ',"source":"compact"');
  Assert.Contains(Edit('PreToolUse', FileName), 'Guard every allocation');
end;

procedure TKnowledgeTests.WrittenFilesAreChecked;
begin
  FStore.AddRule('No tabs', #9, '', '*.txt');
  Assert.AreEqual('', Edit('PostToolUse', Put('clean.txt', 'a b')));
  Assert.Contains(Edit('PostToolUse', Put('dirty.txt', 'a'#9'b')), 'No tabs');
end;

procedure TKnowledgeTests.PatchesAreRead;
begin
  FStore.AddRule('No tabs', #9, '', '*.txt');
  Put('dirty.txt', 'a'#9'b');
  Assert.Contains(Event('PostToolUse', ',"tool_name":"apply_patch","tool_input":{"command":' +
    '"*** Begin Patch\n*** Update File: dirty.txt\n@@\n*** End Patch"}'), 'No tabs');
end;

procedure TKnowledgeTests.KeepGoingHoldsWithoutLooping;
begin
  var Goal := FStore.AddGoal('Everything green', True);
  var Task := FStore.AddNote('task', '', 'Fix the last test');
  Assert.Contains(Event('Stop', ',"stop_hook_active":false'), '"block"');
  // Nothing moved since: the second attempt goes through.
  Assert.AreEqual('', Event('Stop', ',"stop_hook_active":true'));
  FStore.AddNote('task', '', 'One more');
  Assert.Contains(Event('Stop', ',"stop_hook_active":true'), 'One more');
  FStore.Finish(Task);
  FStore.Finish(Goal);
  Assert.AreEqual('', Event('Stop', ',"stop_hook_active":false'));
end;

procedure TKnowledgeTests.OnlyNewViolationsAreReported;
begin
  FStore.AddRule('No tabs', #9, 'Header', '*.txt');
  var FileName := Put('old.txt', 'a'#9'b'#10);
  Git('add old.txt');
  Git('commit -q -m one');
  // The committed state broke both rules already.
  Assert.AreEqual('', Edit('PostToolUse', FileName));
  Put('old.txt', 'a'#9'b'#10'c'#9'd'#10);
  var Text := Edit('PostToolUse', FileName);
  Assert.Contains(Text, 'old.txt(2)');
  Assert.DoesNotContain(Text, 'old.txt(1)');
  Assert.DoesNotContain(Text, 'not met');
  // The full check names everything.
  Assert.AreEqual(3, Integer(Length(CheckRules(FStore, FileName))));
end;

procedure TKnowledgeTests.RulesLookIntoCommentsOrCode;
begin
  var Spec := Default(TRuleSpec);
  Spec.Forbid := '\S';
  Spec.Area := 'comments';
  FStore.AddRule('No comments', Spec);
  Spec.Forbid := '\bwith\b';
  Spec.Area := 'code';
  FStore.AddRule('No with', Spec);
  var FileName := Put('Unit1.pas', 'unit Unit1;'#13#10'{$R *.res}'#13#10'const'#13#10 +
    '  Url = ''http://x with y'';'#13#10'// with'#13#10'begin'#13#10'  with Item do'#13#10);
  var Found := CheckRules(FStore, FileName);
  Assert.AreEqual(2, Integer(Length(Found)));
  Assert.AreEqual(5, Found[0].Line);
  Assert.AreEqual(7, Found[1].Line);
end;

procedure TKnowledgeTests.ProtectedFilesAreRefused;
begin
  var Spec := Default(TRuleSpec);
  Spec.Protect := 'ref\*;!ref\own\*;*HexEditor*';
  FStore.AddRule('Reference code is read only', Spec);
  Assert.Contains(Edit('PreToolUse', Put('ref\Original.cs', 'x')), '"deny"');
  Assert.Contains(Edit('PreToolUse', Put('a\HexEditor.pas', 'x')), '"deny"');
  Assert.AreEqual('', Edit('PreToolUse', Put('ref\own\Theme.pas', 'x')));
  // A change made past the hook shows up in the check.
  var Check := TRuleCheck.Create(FStore);
  try
    Assert.AreEqual(2, Integer(Length(Check.ProtectedChanges)), 'untracked protected files');
  finally
    Check.Free;
  end;
end;

procedure TKnowledgeTests.FilesIgnoredByGitAreLeftOut;
begin
  FStore.AddRule('No tabs', #9, '', '*.txt');
  Put('.gitignore', 'out/'#10'*.local.txt'#10);
  Assert.AreEqual('', Edit('PostToolUse', Put('out\made.txt', 'a'#9'b')));
  Assert.AreEqual('', Edit('PostToolUse', Put('my.local.txt', 'a'#9'b')));
  Assert.Contains(Edit('PostToolUse', Put('kept.txt', 'a'#9'b')), 'No tabs');
end;

procedure TKnowledgeTests.FinishingChecksAreAskedOnceAfterEdits;
begin
  var Spec := Default(TRuleSpec);
  Spec.AtDone := True;
  FStore.AddRule('Run the tests', Spec);
  Assert.AreEqual('', Event('Stop'));
  Edit('PostToolUse', Put('a.txt', 'x'));
  Assert.Contains(Event('Stop'), 'Run the tests');
  Assert.AreEqual('', Event('Stop'));
end;

procedure TKnowledgeTests.InstructionsOfTheProjectAreFound;
begin
  Put('.agents\AGENTS.md', 'x');
  Put('.agents\DOCUMENTATION_RULES.md', 'x');
  Put('lib\AGENTS.md', 'x');
  Put('README.md', 'x');
  var Found := string.Join(',', GuidelineFiles(FFolder));
  Assert.Contains(Found, '.agents\AGENTS.md');
  Assert.Contains(Found, 'DOCUMENTATION_RULES.md');
  Assert.Contains(Found, 'lib\AGENTS.md');
  Assert.DoesNotContain(Found, 'README');
  Assert.Contains(Event('SessionStart'), 'DOCUMENTATION_RULES.md');
end;

procedure TKnowledgeTests.TheBriefingStaysSmall;
begin
  for var I := 1 to 60 do
    FStore.AddNote('rule', '', StringOfChar('x', 500));
  FStore.AddNote('handoff', '', 'Old state');
  FStore.AddNote('handoff', '', 'Reader done, writer open');
  var Text := Briefing(FStore, False);
  Assert.IsTrue(Length(Text) < 2500, IntToStr(Length(Text)));
  Assert.Contains(Text, 'Reader done');
  Assert.DoesNotContain(Text, 'Old state');
  FStore.AddNote('task', '', 'Write it');
  Assert.Contains(Event('UserPromptSubmit'), 'Write it');
  // Unchanged: nothing is repeated.
  Assert.AreEqual('', Event('UserPromptSubmit'));
end;

procedure TKnowledgeTests.GlobalRulesHoldInEveryRepository;
begin
  var Spec := Default(TRuleSpec);
  Spec.Forbid := #9;
  Spec.Files := '*.txt';
  GlobalRule('No tabs anywhere', Spec);
  // A repository without a memory of its own gets none.
  var Other := TPath.Combine(FFolder, 'other');
  Put('other\.git\HEAD', 'ref: refs/heads/main');
  var FileName := Put('other\a.txt', 'a'#9'b');
  Assert.Contains(Edit('PostToolUse', FileName), 'global rule #1');
  Assert.IsFalse(TDirectory.Exists(TPath.Combine(Other, '.badger')));
  Assert.Contains(Briefing(FStore, False), 'global rule #1');
end;

procedure TKnowledgeTests.AProjectCanSwitchAGlobalRuleOff;
begin
  var Spec := Default(TRuleSpec);
  Spec.Forbid := #9;
  Spec.Files := '*.txt';
  GlobalRule('No tabs anywhere', Spec);
  var FileName := Put('a.txt', 'a'#9'b');
  SwitchGlobal(FStore, 1, True);
  Assert.AreEqual('', Edit('PostToolUse', FileName));
  SwitchGlobal(FStore, 1, False);
  Assert.Contains(Edit('PostToolUse', FileName), 'No tabs');
end;

procedure TKnowledgeTests.CommandsAreRefused;
begin
  var Spec := Default(TRuleSpec);
  Spec.Command := '(^|[;&|]\s*)git push\b.*--force';
  GlobalRule('Never force a push', Spec);
  Spec.Command := 'format c:';
  FStore.AddRule('Keep the disk', Spec);
  Assert.Contains(Shell('git push origin main --force'), '"deny"');
  Assert.Contains(Shell('cd x && git push --force'), 'global rule #1');
  Assert.Contains(Shell('FORMAT C:'), 'Keep the disk');
  Assert.AreEqual('', Shell('git push origin main'));
end;

procedure TKnowledgeTests.ALicenceHeaderIsNoComment;
begin
  var Spec := Default(TRuleSpec);
  Spec.Forbid := '\S';
  Spec.Area := 'comments';
  FStore.AddRule('No comments', Spec);
  var FileName := Put('Unit1.pas', '{'#13#10'  SPDX-License-Identifier: MIT'#13#10'}'#13#10'unit Unit1;'#13#10 +
    '// SPDX-License-Identifier: late'#13#10);
  var Found := CheckRules(FStore, FileName);
  Assert.AreEqual(1, Integer(Length(Found)));
  Assert.AreEqual(5, Found[0].Line);
end;

initialization
  TDUnitX.RegisterTestFixture(TKnowledgeTests);

end.
