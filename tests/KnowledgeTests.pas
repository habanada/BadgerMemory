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
  end;

implementation

uses
  System.SysUtils, System.IOUtils, BadgerMemory.Knowledge, BadgerMemory.Hook;

procedure TKnowledgeTests.Setup;
begin
  FFolder := TPath.Combine(TPath.GetTempPath, 'badger-knowledge-' + TGUID.NewGuid.ToString);
  TDirectory.CreateDirectory(TPath.Combine(FFolder, '.git'));
  FWorkspace := TWorkspace.Create(TWorkspaceSettings.ForFolder(FFolder));
  FStore := TStore.Create(FWorkspace, FFolder, '');
end;

procedure TKnowledgeTests.TearDown;
begin
  FreeAndNil(FStore);
  FreeAndNil(FWorkspace);
  if TDirectory.Exists(FFolder) then
    TDirectory.Delete(FFolder, True);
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
  Assert.Contains(TFile.ReadAllText(TPath.Combine(FFolder, '.git\info\exclude')), '.badger/');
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

initialization
  TDUnitX.RegisterTestFixture(TKnowledgeTests);

end.
