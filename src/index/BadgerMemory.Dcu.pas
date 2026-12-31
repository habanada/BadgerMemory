{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Units that exist as compiled .dcu files only. The program DCU32INT (not part of this project) writes their
// interface as Pascal-like text; that text is made parseable and kept in a cache, and is then read like a source.
unit BadgerMemory.Dcu;

interface

// The decompiler named by the environment variable BADGER_DCU_TOOL or lying beside this program, else empty.
function DefaultDcuTool: string;
// The interface of a .dcu file as a unit in the cache; empty if it cannot be produced. The result is kept until
// the .dcu file or the decompiler changes. With ACachedOnly nothing is produced.
function DcuInterface(const ATool, ADcu: string; ACachedOnly: Boolean = False): string;
// The output of the decompiler without what is no Pascal.
function CleanDcuText(const AText: string): string;

implementation

uses
  System.SysUtils, System.Classes, System.IOUtils, System.StrUtils, System.RegularExpressions, Winapi.Windows;

const
  // Changes of CleanDcuText make cached interfaces out of date.
  CleanVersion = 9;
  TimeoutMs = 20000;

function DefaultDcuTool: string;
begin
  Result := GetEnvironmentVariable('BADGER_DCU_TOOL');
  if Result = '' then
    Result := TPath.Combine(ExtractFilePath(ParamStr(0)), 'dcu32int.exe');
  if not TFile.Exists(Result) then
    Result := '';
end;

// A word of the language that is used as the name of a value or a member is written with "&".
function Escape(const AWord: string): string;
const
  Reserved: array[0..64] of string = ('and', 'array', 'as', 'asm', 'begin', 'case', 'class', 'const', 'constructor',
    'destructor', 'dispinterface', 'div', 'do', 'downto', 'else', 'end', 'except', 'exports', 'file', 'finalization',
    'finally', 'for', 'function', 'goto', 'if', 'implementation', 'in', 'inherited', 'initialization', 'inline',
    'interface', 'is', 'label', 'library', 'mod', 'nil', 'not', 'object', 'of', 'or', 'packed', 'procedure',
    'program', 'property', 'raise', 'record', 'repeat', 'resourcestring', 'set', 'shl', 'shr', 'string', 'then',
    'threadvar', 'to', 'try', 'type', 'unit', 'until', 'uses', 'var', 'while', 'with', 'xor', 'out');
begin
  if MatchText(AWord, Reserved) then
    Result := '&' + AWord
  else
    Result := AWord;
end;

type
  // Replacements that need more than a pattern.
  TEscape = class
    // The values of an enumeration: "(Start, End, Center)".
    class function Values(const AMatch: TMatch): string;
    class function Member(const AMatch: TMatch): string;
    class function Literal(const AMatch: TMatch): string;
    class function Helper(const AMatch: TMatch): string;
  end;

// The decompiler writes a helper as a class of its own; the type it helps is that of the "Self" of its methods.
class function TEscape.Helper(const AMatch: TMatch): string;
var
  Found: TMatch;
begin
  Found := TRegEx.Match(AMatch.Value, '\(\s*(var |const )?Self: ([\w.]+(?:<[^<>\r\n]*>)?)');
  if not Found.Success then
    // Only class methods: the name says which type is meant.
    Exit(AMatch.Value);
  var Kind := 'class';
  if Found.Groups[1].Value <> '' then
    Kind := 'record';
  Result := '  ' + AMatch.Groups[1].Value + ' = ' + Kind + ' helper for ' + Found.Groups[2].Value + AMatch.Groups[2].Value;
end;

class function TEscape.Literal(const AMatch: TMatch): string;
var
  Value: string;
begin
  Value := AMatch.Groups[2].Value;
  // The value itself does not matter to the reader of an interface.
  if Value.Replace('''''', '').Contains('''') then
    Value := '';
  Result := AMatch.Groups[1].Value + '''' + Value + ''';';
end;

class function TEscape.Values(const AMatch: TMatch): string;
var
  Items: TArray<string>;
  I: Integer;
begin
  Items := AMatch.Groups[2].Value.Split([',']);
  for I := 0 to High(Items) do
  begin
    // "Name" or "Name=4".
    var Name := Items[I].Split(['='])[0].Trim;
    if Name <> '' then
      Items[I] := Items[I].Replace(Name, Escape(Name));
  end;
  Result := AMatch.Groups[1].Value + string.Join(',', Items) + AMatch.Groups[3].Value;
end;

class function TEscape.Member(const AMatch: TMatch): string;
begin
  Result := AMatch.Groups[1].Value + Escape(AMatch.Groups[2].Value) + AMatch.Groups[3].Value;
end;

function CleanDcuText(const AText: string): string;
const
  // A type name with type arguments that may have type arguments themselves.
  Qualifier = '(?:\w+(?:<(?:[^<>\r\n]|<[^<>\r\n]*>)*>)?\.)+';
  // The rest of a line that completes a declaration: no bracket is left open.
  Complete = '[^\r\n(]*(?:\([^()\r\n]*\)[^\r\n(]*)*;[ \t]*\r?$';
var
  Header, Body: string;

  procedure Drop(const APattern: string; const AReplacement: string = '');
  begin
    Body := TRegEx.Replace(Body, APattern, AReplacement, [roMultiLine]);
  end;

begin
  // The comment at the start names the compiler and the sources of the unit.
  var Start := Pos('interface', AText);
  if Start = 0 then
    Exit(AText);
  Header := Copy(AText, 1, Start - 1);
  Body := Copy(AText, Start, MaxInt);
  // Addresses of values: "@&K4 Name".
  Drop('@&K\w+ ');
  // Unit names, offsets and notes in braces; conditional directives do not occur.
  Drop('\{[^{}]*\}');
  // "TList`1.TEnumerator.GetCurrent" names the member GetCurrent.
  Drop('\b\w+`\d+(?:\.\w+)*\.(\w+)', '\1');
  Drop('`\d+');
  // "Unit.Type.Method.T" names the type parameter T.
  Drop('(?<=[<,(:])(\s*)(?:\w+(?:<[^<>]*>)?\.){2,}(T|T\d|TKey|TValue|K|V|U)(?=\s*[>,;)])', '\1\2');
  // Statics of classes and records listed as variables of the unit.
  Drop('^\s*spec\s+var\b[^;]*;[ \t]*\r?$');
  // Imports of libraries written as records and as routines.
  Drop('^\s*[\w\-]+\.(?:dll|drv|ocx|cpl)\w*\b[\s\S]*?;;[ \t]*\r?$');
  Drop('^procedure [\w\-]+\.(?:dll|drv|ocx|cpl)\w*;[ \t]*\r?$');
  Drop('^procedure [\w.]*\$[\w$]+[^\r\n]*$');
  Drop('^procedure (?:\w+\.)*Finalization;[ \t]*\r?$');
  // Class constructors and destructors, and methods whose name is lost.
  Drop('\bclass procedure Create@; static;', 'class constructor Create;');
  Drop('\bclass procedure Destroy@; static;', 'class destructor Destroy;');
  Drop('^\s*class (?:procedure|constructor|destructor) \w+@[^\r\n]*$');
  Body := TRegEx.Replace(Body, '^  (\w+) = class\(TClassHelperBase\)([\s\S]*?^  end;)', TEscape.Helper, [roMultiLine]);
  // Open array parameters come with their highest index.
  Drop(';\s*const _Dv_: \$0\.\.-\$1');
  Drop('array\[\$0\.\.-\$1\] of', 'array of');
  // The hidden parameters of methods; the flag of constructors and destructors comes with "Self".
  Drop('\b_Dv_: [^;()]*(?:;\s*|(?=\)))');
  Drop('\(\s*(?:var |const )?Self: [^;()]*(?:;\s*|(?=\)))', '(');
  // Fields of a variant part listed with the name of the record.
  Drop('^[ \t]+\w+\.\w+: [^;\r\n]*;[ \t]*\r?$');
  Drop('[ \t]*\(\s*\)', '');
  Drop('^\s*method _\w+: \?;[^\r\n]*$');
  // Nested types listed a second time with the name of the outer type.
  Drop('^  ' + Qualifier + '\w+(?:<[^<>\r\n]*>)? = ' + Complete);
  Drop('^(  )' + Qualifier + '(\w+(?:<[^<>\r\n]*>)? = )', '\1\2');
  // Specialisations of generics declared under their full name.
  Drop('^  \w+(?:\.\w+)*<[^\r\n]*\.[^\r\n]*> = (?:class|interface|record)\b[\s\S]*?^  end;[ \t]*\r?$');
  Drop('^  \w+<[^\r\n]*\.[^\r\n]*> = ' + Complete);
  // Constants of classes and records listed as constants of the unit.
  Drop('^  ' + Qualifier + '\w+(?::[^=\r\n]*)? =\s[\s\S]*?;[ \t]*\r?$');
  // Types the compiler made up.
  Drop('^  @[^\r\n]*= (?:class|record)\b[\s\S]*?^  end;[ \t]*\r?$');
  Drop('^  @[^\r\n]*;[ \t]*\r?$');
  Drop('[\w.]*\.:[\w.:]*(?:<[^<>\r\n]*>)?', 'TObject');
  // Variables of the compiler and dumps of data it could not show.
  Drop('^\s*class var \$[^;]*;[ \t]*\r?$');
  Drop('^(  \w+(?:: [^=\r\n]+)? = )(?:(?!;[ \t]*\r?$)[\s\S])*?raw\[[\s\S]*?;[ \t]*\r?$', '\1nil;');
  // Specialisations of procedural types declared under their full name.
  Drop('^  \w+<[^\r\n]*\.[^\r\n]*> = (?:procedure|function|reference)\b[\s\S]*?\)[^\r\n(]*;[ \t]*\r?$');
  // Strings whose quotes are not doubled.
  Body := TRegEx.Replace(Body, '^( +\w+ = )''(.*)'';[ \t]*\r?$', TEscape.Literal, [roMultiLine]);
  // A hint directive after a class without members.
  Drop('^(  \w+ = class\([^()\r\n]*\))\s+(?:deprecated|platform)[^\r\n]*;', '\1;');
  // Helpers of the compiler.
  Drop('^(?:procedure|function) @[\s\S]*?;[ \t]*\r?$');
  Drop('^\s*[0-9A-F]+: [^\r\n]*\|[^\r\n]*$');
  Drop('^(  \w+ = )[ \t]*\r?\n(?:[ \t]*\r?\n)+', '\1Integer;' + sLineBreak);
  // The default value of a parameter follows it under a name of its own.
  Drop(';\s*_DC_ = ([^;()]*(?:\([^()]*\))?)', ' = \1');
  Drop('_DC_ = [^;():]*(?:\([^()]*\))?', '_DC_: Integer');
  // Reserved words as names.
  Body := TRegEx.Replace(Body, '^(  \w+ = \()([^();]*)(\);)', TEscape.Values, [roMultiLine]);
  Body := TRegEx.Replace(Body, '^(\s+)([A-Za-z]+)(: )', TEscape.Member, [roMultiLine]);
  Body := TRegEx.Replace(Body, '([(;]\s*(?:(?:const|var|out) )?)([A-Za-z]+)(: )', TEscape.Member, [roMultiLine]);
  Body := TRegEx.Replace(Body, '(\bproperty )([A-Za-z]+)(:)', TEscape.Member, [roMultiLine]);
  // The code that runs when the unit starts and ends stands where the implementation would be.
  var Name := TRegEx.Match(Header, '\bunit ([\w.]+);').Groups;
  if Name.Count > 1 then
    Drop('^procedure ' + TRegEx.Escape(Name[1].Value) + ';[ \t]*\r?$[\s\S]*\z');
  Result := Header + Body.TrimRight + sLineBreak + sLineBreak + 'implementation' + sLineBreak + sLineBreak + 'end.' +
    sLineBreak;
end;

// Runs the decompiler without a window; its own messages are discarded.
function Run(const ACommandLine: string): Boolean;
var
  Startup: TStartupInfo;
  Process: TProcessInformation;
  Security: TSecurityAttributes;
  Nothing: THandle;
  Line: string;
  Code: DWORD;
begin
  Result := False;
  Security := Default(TSecurityAttributes);
  Security.nLength := SizeOf(Security);
  Security.bInheritHandle := True;
  // The standard output of this program may carry a protocol, so the child gets none of it.
  Nothing := CreateFile('NUL', GENERIC_READ or GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE, @Security,
    OPEN_EXISTING, 0, 0);
  try
    Startup := Default(TStartupInfo);
    Startup.cb := SizeOf(Startup);
    Startup.dwFlags := STARTF_USESTDHANDLES;
    Startup.hStdInput := Nothing;
    Startup.hStdOutput := Nothing;
    Startup.hStdError := Nothing;
    Line := ACommandLine;
    UniqueString(Line);
    if not CreateProcess(nil, PChar(Line), nil, nil, True, CREATE_NO_WINDOW, nil, nil, Startup, Process) then
      Exit;
    try
      if WaitForSingleObject(Process.hProcess, TimeoutMs) <> WAIT_OBJECT_0 then
      begin
        TerminateProcess(Process.hProcess, 1);
        Exit;
      end;
      Result := GetExitCodeProcess(Process.hProcess, Code) and (Code = 0);
    finally
      CloseHandle(Process.hThread);
      CloseHandle(Process.hProcess);
    end;
  finally
    CloseHandle(Nothing);
  end;
end;

function ReadOutput(const AFile: string): string;
var
  Bytes: TBytes;
begin
  Bytes := TFile.ReadAllBytes(AFile);
  try
    Result := TEncoding.UTF8.GetString(Bytes);
    if (Result = '') and (Length(Bytes) > 0) then
      Result := TEncoding.ANSI.GetString(Bytes);
  except
    on EEncodingError do
      Result := TEncoding.ANSI.GetString(Bytes);
  end;
  if (Result <> '') and (Result[1] = #$FEFF) then
    Delete(Result, 1, 1);
end;

function Stamp(const AFile: string): string;
var
  Data: TWin32FileAttributeData;
begin
  Result := '';
  if GetFileAttributesEx(PChar(AFile), GetFileExInfoStandard, @Data) then
    Result := Format('%s|%d|%d|%d', [LowerCase(AFile), Data.nFileSizeLow, Data.ftLastWriteTime.dwHighDateTime,
      Data.ftLastWriteTime.dwLowDateTime]);
end;

function DcuInterface(const ATool, ADcu: string; ACachedOnly: Boolean): string;
var
  Folder, Raw, Failed: string;
  Key: UInt32;
begin
  Result := '';
  if (ATool = '') or not TFile.Exists(ATool) or not TFile.Exists(ADcu) then
    Exit;
  try
    var Source := Format('%d|%s|%s', [CleanVersion, Stamp(ATool), Stamp(ADcu)]);
    Key := 2166136261;
    for var Value in TEncoding.UTF8.GetBytes(Source) do
      {$OVERFLOWCHECKS OFF}
      Key := (Key xor Value) * 16777619;
      {$OVERFLOWCHECKS ON}
    Folder := TPath.Combine(GetEnvironmentVariable('LOCALAPPDATA'), 'BadgerMemory\dcu\' + IntToHex(Key, 8));
    Result := TPath.Combine(Folder, ChangeFileExt(ExtractFileName(ADcu), '.pas'));
    if TFile.Exists(Result) then
      Exit;
    if ACachedOnly then
      Exit('');
    Failed := ChangeFileExt(Result, '.failed');
    if TFile.Exists(Failed) then
      Exit('');
    ForceDirectories(Folder);
    // Several servers may produce the same interface at once.
    Raw := ChangeFileExt(Result, Format('.%d.tmp', [GetCurrentProcessId]));
    if Run(Format('"%s" "%s" -I -SIS "%s"', [ATool, ADcu, Raw])) and TFile.Exists(Raw) then
    begin
      TFile.WriteAllText(Raw, '// Interface generated from ' + ADcu + #13#10 + CleanDcuText(ReadOutput(Raw)),
        TEncoding.UTF8);
      if not MoveFileEx(PChar(Raw), PChar(Result), MOVEFILE_REPLACE_EXISTING) then
        Result := '';
    end
    else
    begin
      TFile.WriteAllText(Failed, '');
      System.SysUtils.DeleteFile(Raw);
      Result := '';
    end;
  except
    // Without the unit its names stay unknown, as before.
    on E: Exception do
      Result := '';
  end;
end;

end.
