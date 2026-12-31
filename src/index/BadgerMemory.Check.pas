{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Parses files or trees and reports the syntax errors. Used by "badger parse" and to measure the parser.
unit BadgerMemory.Check;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections;

type
  TParseOptions = record
    ForceFpc: Boolean;
    Win32: Boolean;
    Defines: TArray<string>;
    IncludePaths: TArray<string>;
    MaxShown: Integer;
  end;

// Returns the text of the summary; AFailed is the number of files with errors.
function ParseReport(const APath: string; const AOptions: TParseOptions; out AFailed: Integer): string;

implementation

uses
  System.IOUtils, System.Threading, System.SyncObjs, System.Diagnostics, System.Generics.Defaults,
  BadgerMemory.Preprocessor, BadgerMemory.Parser, BadgerMemory.Files;

function ParseReport(const APath: string; const AOptions: TParseOptions; out AFailed: Integer): string;
var
  Files: TArray<string>;
  Reports: TArray<string>;
  Includes: TStringList;
  Lines, Failed: Int64;
  Watch: TStopwatch;
  Output: TStringBuilder;
  I, Shown: Integer;
begin
  if TFile.Exists(APath) then
    Files := [TPath.GetFullPath(APath)]
  else
    Files := SourceFiles(APath, False);
  Includes := TStringList.Create;
  Output := TStringBuilder.Create;
  try
    Includes.AddStrings(AOptions.IncludePaths);
    if TDirectory.Exists(APath) then
      for var Folder in IncludeFolders(APath) do
        Includes.Add(Folder);
    SetLength(Reports, Length(Files));
    Lines := 0;
    Failed := 0;
    Watch := TStopwatch.StartNew;
    TParallel.For(0, High(Files),
      procedure(Index: Integer)
      var
        Profile: TProfile;
        Parsed: TParseResult;
        Source: string;
        Dialect: TDialect;
        Item: TDiagnostic;
        Count: Integer;
      begin
        try
          Source := ReadSourceFile(Files[Index]);
          if AOptions.ForceFpc then
            Dialect := dlFpc
          else
            Dialect := DetectDialect(Source, Files[Index]);
          Profile := TProfile.Create(Dialect, not AOptions.Win32);
          try
            for var Name in AOptions.Defines do
              Profile.Define(Name);
            Profile.IncludePaths.AddStrings(Includes);
            Parsed := ParseSource(Source, Files[Index], Profile);
            try
              Count := 0;
              for var C in Source do
                if C = #10 then
                  Inc(Count);
              TInterlocked.Add(Lines, Count);
              if Parsed.Source.Diagnostics.Count > 0 then
              begin
                TInterlocked.Increment(Failed);
                Item := Parsed.Source.Diagnostics[0];
                Reports[Index] := Format('%s(%d,%d): %s [%d]', [Item.FileName, Item.Line, Item.Col, Item.Message,
                  Parsed.Source.Diagnostics.Count]);
              end;
            finally
              Parsed.Free;
            end;
          finally
            Profile.Free;
          end;
        except
          on E: Exception do
          begin
            TInterlocked.Increment(Failed);
            Reports[Index] := Files[Index] + ': ' + E.ClassName + ' ' + E.Message;
          end;
        end;
      end);
    Watch.Stop;
    Shown := 0;
    for I := 0 to High(Reports) do
      if Reports[I] <> '' then
      begin
        if Shown >= AOptions.MaxShown then
          Break;
        Output.AppendLine(Reports[I]);
        Inc(Shown);
      end;
    AFailed := Failed;
    Output.AppendLine(Format('%d files, %d lines, %d with errors, %.1f s', [Length(Files), Lines, Failed,
      Watch.Elapsed.TotalSeconds]));
    Result := Output.ToString;
  finally
    Output.Free;
    Includes.Free;
  end;
end;

end.
