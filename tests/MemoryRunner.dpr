// SPDX-FileCopyrightText: 2026 Selahattin Erkoc
// SPDX-License-Identifier: MIT
program MemoryRunner;

{$APPTYPE CONSOLE}
{$STRONGLINKTYPES ON}

uses
  System.SysUtils,
  DUnitX.TestFramework,
  DUnitX.Loggers.Xml.NUnit,
  FireDAC.ConsoleUI.Wait,
  BadgerMemory.Lexer in '..\src\lang\BadgerMemory.Lexer.pas',
  BadgerMemory.Preprocessor in '..\src\lang\BadgerMemory.Preprocessor.pas',
  BadgerMemory.Ast in '..\src\lang\BadgerMemory.Ast.pas',
  BadgerMemory.Parser in '..\src\lang\BadgerMemory.Parser.pas',
  BadgerMemory.Files in '..\src\index\BadgerMemory.Files.pas',
  BadgerMemory.Model in '..\src\index\BadgerMemory.Model.pas',
  BadgerMemory.Xml in '..\src\index\BadgerMemory.Xml.pas',
  BadgerMemory.Project in '..\src\index\BadgerMemory.Project.pas',
  BadgerMemory.Dfm in '..\src\index\BadgerMemory.Dfm.pas',
  BadgerMemory.Imports in '..\src\index\BadgerMemory.Imports.pas',
  BadgerMemory.Diagnose in '..\src\index\BadgerMemory.Diagnose.pas',
  BadgerMemory.Refactor in '..\src\index\BadgerMemory.Refactor.pas',
  BadgerMemory.Generate in '..\src\index\BadgerMemory.Generate.pas',
  BadgerMemory.Forms in '..\src\index\BadgerMemory.Forms.pas',
  BadgerMemory.Dcu in '..\src\index\BadgerMemory.Dcu.pas',
  BadgerMemory.Workspace in '..\src\index\BadgerMemory.Workspace.pas',
  BadgerMemory.Resolver in '..\src\index\BadgerMemory.Resolver.pas',
  BadgerMemory.Features in '..\src\index\BadgerMemory.Features.pas',
  BadgerMemory.TreeRules in '..\src\index\BadgerMemory.TreeRules.pas',
  BadgerMemory.TypeRules in '..\src\index\BadgerMemory.TypeRules.pas',
  BadgerMemory.BugRules in '..\src\index\BadgerMemory.BugRules.pas',
  BadgerMemory.Lint in '..\src\index\BadgerMemory.Lint.pas',
  BadgerMemory.Store in '..\src\index\BadgerMemory.Store.pas',
  BadgerMemory.Knowledge in '..\src\index\BadgerMemory.Knowledge.pas',
  BadgerMemory.Hook in '..\src\BadgerMemory.Hook.pas',
  BadgerMemory.Setup in '..\src\BadgerMemory.Setup.pas',
  SetupTests in 'SetupTests.pas',
  BadgerMemory.Check in '..\src\index\BadgerMemory.Check.pas',
  BadgerMemory.Coverage in '..\src\index\BadgerMemory.Coverage.pas',
  BadgerMemory.Tools in '..\src\BadgerMemory.Tools.pas',
  BadgerMemory.Commands in '..\src\BadgerMemory.Commands.pas',
  BadgerMemory.Stdio in '..\src\server\BadgerMemory.Stdio.pas',
  BadgerMemory.Lsp in '..\src\server\BadgerMemory.Lsp.pas',
  BadgerMemory.Mcp in '..\src\server\BadgerMemory.Mcp.pas',
  MemoryTests in 'MemoryTests.pas',
  RecoveryTests in 'RecoveryTests.pas',
  TypeRuleTests in 'TypeRuleTests.pas',
  KnowledgeTests in 'KnowledgeTests.pas';

var
  Runner: ITestRunner;
  Results: IRunResults;

begin
  try
    TDUnitX.CheckCommandLine;
    Runner := TDUnitX.CreateRunner;
    Runner.UseRTTI := True;
    Runner.FailsOnNoAsserts := False;
    Runner.AddLogger(TDUnitXXMLNUnitFileLogger.Create(TDUnitX.Options.XMLOutputFile));
    Results := Runner.Execute;
    if not Results.AllPassed then
      ExitCode := 1;
  except
    on E: Exception do
    begin
      Writeln(E.ClassName, ': ', E.Message);
      ExitCode := 2;
    end;
  end;
end.
