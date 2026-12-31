{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Which files of a tree are sources.
unit BadgerMemory.Files;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections;

// Units, programs and packages below a folder; with AIncludes also .inc files.
function SourceFiles(const ARoot: string; AIncludes: Boolean): TArray<string>;
// Folders below a root that hold .inc files.
function IncludeFolders(const ARoot: string): TArray<string>;
function IsSourceFile(const AFile: string; AIncludes: Boolean): Boolean;
// True for build output, IDE backups, dot folders and the developer folder.
function IsExcluded(const ARelative: string): Boolean;

implementation

// Only Windows is a target; the link attribute exists there.
{$WARN SYMBOL_PLATFORM OFF}

uses
  System.IOUtils, System.StrUtils;

function IsExcluded(const ARelative: string): Boolean;
var
  Part: string;
begin
  for Part in ARelative.Split([PathDelim, '/']) do
    if Part.StartsWith('.') or MatchText(Part, ['__history', '__recovery', '_dev']) then
      Exit(True);
  Result := False;
end;

function IsSourceFile(const AFile: string; AIncludes: Boolean): Boolean;
var
  Extension: string;
begin
  Extension := LowerCase(ExtractFileExt(AFile));
  Result := MatchStr(Extension, ['.pas', '.pp', '.dpr', '.dpk', '.lpr']) or (AIncludes and (Extension = '.inc'));
end;

// Folders that cannot be read are passed over.
procedure Walk(const AFolder, ARoot: string; const AVisit: TProc<string>);
var
  Search: TSearchRec;
  Full: string;
begin
  if FindFirst(AFolder + PathDelim + '*', faAnyFile, Search) <> 0 then
    Exit;
  try
    repeat
      if (Search.Name = '.') or (Search.Name = '..') then
        Continue;
      Full := AFolder + PathDelim + Search.Name;
      if IsExcluded(Full.Substring(Length(ARoot) + 1)) then
        Continue;
      if (Search.Attr and faDirectory) <> 0 then
      begin
        // Links could lead around in circles.
        if (Search.Attr and faSymLink) = 0 then
          Walk(Full, ARoot, AVisit);
      end
      else
        AVisit(Full);
    until FindNext(Search) <> 0;
  finally
    System.SysUtils.FindClose(Search);
  end;
end;

function SourceFiles(const ARoot: string; AIncludes: Boolean): TArray<string>;
var
  List: TList<string>;
  Root: string;
begin
  Root := ExcludeTrailingPathDelimiter(TPath.GetFullPath(ARoot));
  List := TList<string>.Create;
  try
    Walk(Root, Root,
      procedure(AFile: string)
      begin
        if IsSourceFile(AFile, AIncludes) then
          List.Add(AFile);
      end);
    List.Sort;
    Result := List.ToArray;
  finally
    List.Free;
  end;
end;

function IncludeFolders(const ARoot: string): TArray<string>;
var
  Folders: TDictionary<string, Boolean>;
  Root: string;
begin
  Root := ExcludeTrailingPathDelimiter(TPath.GetFullPath(ARoot));
  Folders := TDictionary<string, Boolean>.Create;
  try
    Walk(Root, Root,
      procedure(AFile: string)
      begin
        if SameText(ExtractFileExt(AFile), '.inc') then
          Folders.AddOrSetValue(ExtractFileDir(AFile), True);
      end);
    Result := Folders.Keys.ToArray;
  finally
    Folders.Free;
  end;
end;

end.
