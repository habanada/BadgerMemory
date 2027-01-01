{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
unit SetupTests;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TSetupTests = class
  private
    FFolder: string;
    function Settings: string;
    function Run(AApply, ARemove: Boolean): string;
    function Count(const AText, APart: string): Integer;
  public
    [Setup]
    procedure SetUp;
    [TearDown]
    procedure TearDown;
    [Test]
    procedure WritesNothingWithoutApply;
    [Test]
    procedure KeepsForeignEntriesAndRepeats;
    [Test]
    procedure ReplacesAnOldProgramPath;
    [Test]
    procedure RemovesOnlyItsOwnEntries;
    [Test]
    procedure LeavesABrokenFileAlone;
    [Test]
    procedure KeepsASkillWrittenByHand;
  end;

implementation

uses
  Winapi.Windows, System.SysUtils, System.IOUtils, System.JSON, BadgerMemory.Setup;

const
  Foreign = '{"model":"x","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"guard.py"},' +
    '{"type":"command","command":"\"D:/old/badger.exe\" hook"}]}]}}';

procedure TSetupTests.SetUp;
begin
  FFolder := TPath.Combine(TPath.GetTempPath, 'badger-setup-' + TGUID.NewGuid.ToString);
  TDirectory.CreateDirectory(FFolder);
  SetEnvironmentVariable('CLAUDE_CONFIG_DIR', PChar(FFolder));
end;

procedure TSetupTests.TearDown;
begin
  SetEnvironmentVariable('CLAUDE_CONFIG_DIR', nil);
  TDirectory.Delete(FFolder, True);
end;

function TSetupTests.Settings: string;
begin
  Result := TFile.ReadAllText(TPath.Combine(FFolder, 'settings.json'));
end;

function TSetupTests.Run(AApply, ARemove: Boolean): string;
begin
  Result := SetupAgents('C:\new tools\badger.exe', 'claude', AApply, ARemove);
end;

// How often a command with the given text is registered.
function TSetupTests.Count(const AText, APart: string): Integer;
begin
  Result := 0;
  var Root := TJSONObject.ParseJSONValue(AText) as TJSONObject;
  try
    for var Event in Root.GetValue<TJSONObject>('hooks') do
      for var Entry in TJSONArray(Event.JsonValue) do
        for var Hook in Entry.GetValue<TJSONArray>('hooks') do
          if Hook.GetValue<string>('command').Contains(APart) then
            Inc(Result);
  finally
    Root.Free;
  end;
end;

procedure TSetupTests.WritesNothingWithoutApply;
begin
  Assert.Contains(Run(False, False), 'would set');
  Assert.IsFalse(TFile.Exists(TPath.Combine(FFolder, 'settings.json')));
  Assert.IsFalse(TDirectory.Exists(TPath.Combine(FFolder, 'skills')));
end;

procedure TSetupTests.KeepsForeignEntriesAndRepeats;
begin
  TFile.WriteAllText(TPath.Combine(FFolder, 'settings.json'), Foreign);
  Run(True, False);
  var Text := Settings;
  Assert.AreEqual(5, Count(Text, '"C:/new tools/badger.exe" hook'));
  Assert.AreEqual(1, Count(Text, 'guard.py'));
  Assert.Contains(Text, '"model"');
  Assert.AreEqual(Foreign, TFile.ReadAllText(TPath.Combine(FFolder, 'settings.json.before-badger')));
  Assert.Contains(Run(True, False), 'up to date');
  Assert.AreEqual(Text, Settings);
end;

procedure TSetupTests.ReplacesAnOldProgramPath;
begin
  TFile.WriteAllText(TPath.Combine(FFolder, 'settings.json'), Foreign);
  Run(True, False);
  Assert.AreEqual(0, Count(Settings, 'D:/old'));
end;

procedure TSetupTests.RemovesOnlyItsOwnEntries;
begin
  TFile.WriteAllText(TPath.Combine(FFolder, 'settings.json'), Foreign);
  Run(True, False);
  Run(True, True);
  Assert.AreEqual(0, Count(Settings, 'badger'));
  Assert.AreEqual(1, Count(Settings, 'guard.py'));
  Assert.IsFalse(TFile.Exists(TPath.Combine(FFolder, 'skills\badgermemory\SKILL.md')));
end;

procedure TSetupTests.LeavesABrokenFileAlone;
begin
  TFile.WriteAllText(TPath.Combine(FFolder, 'settings.json'), '{ broken');
  Assert.Contains(Run(True, False), 'left as it is');
  Assert.AreEqual('{ broken', Settings);
end;

procedure TSetupTests.KeepsASkillWrittenByHand;
begin
  var FileName := TPath.Combine(FFolder, 'skills\badgermemory\SKILL.md');
  TDirectory.CreateDirectory(ExtractFileDir(FileName));
  TFile.WriteAllText(FileName, 'mine');
  Assert.Contains(Run(True, False), 'stays');
  Run(True, True);
  Assert.AreEqual('mine', TFile.ReadAllText(FileName));
end;

initialization
  TDUnitX.RegisterTestFixture(TSetupTests);

end.
