{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Reads the form files of Delphi (.dfm, .fmx) and Lazarus (.lfm): the objects with their classes and the properties
// with the positions of names and values. Binary forms are converted to text first.
unit BadgerMemory.Dfm;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections;

type
  TFormProperty = record
    Name: string;               // possibly dotted; "Items.OnClick" inside a collection
    Value: string;              // the value if it is a plain name, else empty
    Line, Col: Integer;
    ValueLine, ValueCol: Integer;
  end;

  TFormObject = class
  public
    Name, ClassName_: string;
    Line, Col: Integer;          // of the name; of the class if there is no name
    ClassLine, ClassCol: Integer;
    EndLine: Integer;
    Parent: TFormObject;
    Properties: TList<TFormProperty>;
    constructor Create;
    destructor Destroy; override;
  end;

  TFormFile = class
  private
    FObjects: TObjectList<TFormObject>;
  public
    constructor Create;
    destructor Destroy; override;
    // In the order of the file; the first one is the form.
    property Objects: TObjectList<TFormObject> read FObjects;
    function Root: TFormObject;
    function Find(const AName: string): TFormObject;
  end;

function IsFormFile(const AFile: string): Boolean;
// The form file beside a unit, or empty.
function FormFileOf(const AUnitFile: string): string;
// The unit beside a form file, or empty.
function UnitFileOfForm(const AFormFile: string): string;
// The text of a form file. ABinary: positions in the text are not positions in the file.
function ReadFormText(const AFile: string; out ABinary: Boolean): string;
// What cannot be read is left out; the caller owns the result.
function ParseForm(const AText: string): TFormFile;

implementation

uses
  System.IOUtils, System.Character, BadgerMemory.Preprocessor;

const
  FormExtensions: array[0..2] of string = ('.dfm', '.fmx', '.lfm');

type
  TFormToken = (ftEnd, ftName, ftText, ftNumber, ftSymbol);

  TFormReader = class
  private
    FText: string;
    FPos, FLine, FLineStart: Integer;
    FKind: TFormToken;
    FValue: string;
    FTokenLine, FTokenCol: Integer;
    FForm: TFormFile;
    procedure Next;
    function IsName(const AWord: string): Boolean;
    function IsSymbol(AChar: Char): Boolean;
    function ObjectAhead: Boolean;
    procedure ReadObject(AParent: TFormObject; ADepth: Integer);
    procedure ReadProperty(AObject: TFormObject; const APrefix: string; ADepth: Integer);
    procedure ReadValue(AObject: TFormObject; var AProperty: TFormProperty; ADepth: Integer);
  end;

constructor TFormObject.Create;
begin
  inherited;
  Properties := TList<TFormProperty>.Create;
end;

destructor TFormObject.Destroy;
begin
  Properties.Free;
  inherited;
end;

constructor TFormFile.Create;
begin
  inherited;
  FObjects := TObjectList<TFormObject>.Create;
end;

destructor TFormFile.Destroy;
begin
  FObjects.Free;
  inherited;
end;

function TFormFile.Root: TFormObject;
begin
  if FObjects.Count = 0 then
    Result := nil
  else
    Result := FObjects[0];
end;

function TFormFile.Find(const AName: string): TFormObject;
begin
  for var Item in FObjects do
    if SameText(Item.Name, AName) then
      Exit(Item);
  Result := nil;
end;

function IsFormFile(const AFile: string): Boolean;
var
  Extension: string;
begin
  Extension := ExtractFileExt(AFile);
  for var Known in FormExtensions do
    if SameText(Extension, Known) then
      Exit(True);
  Result := False;
end;

function FormFileOf(const AUnitFile: string): string;
begin
  var Extension := ExtractFileExt(AUnitFile);
  if not (SameText(Extension, '.pas') or SameText(Extension, '.pp')) then
    Exit('');
  for var Known in FormExtensions do
  begin
    Result := ChangeFileExt(AUnitFile, Known);
    if TFile.Exists(Result) then
      Exit;
  end;
  Result := '';
end;

function UnitFileOfForm(const AFormFile: string): string;
begin
  Result := ChangeFileExt(AFormFile, '.pas');
  if TFile.Exists(Result) then
    Exit;
  Result := ChangeFileExt(AFormFile, '.pp');
  if not TFile.Exists(Result) then
    Result := '';
end;

function ReadFormText(const AFile: string; out ABinary: Boolean): string;
var
  Input, Output: TMemoryStream;
  Head: array[0..3] of Byte;
  Text: TBytes;
begin
  ABinary := False;
  Input := TMemoryStream.Create;
  Output := TMemoryStream.Create;
  try
    Input.LoadFromFile(AFile);
    FillChar(Head, SizeOf(Head), 0);
    Input.Read(Head, SizeOf(Head));
    Input.Position := 0;
    // "TPF0" starts a binary stream, $FF $0A $00 the same in a resource.
    var Stream := (Head[0] = Ord('T')) and (Head[1] = Ord('P')) and (Head[2] = Ord('F')) and (Head[3] = Ord('0'));
    var Resource := (Head[0] = $FF) and (Head[1] = $0A) and (Head[2] = 0);
    if not (Stream or Resource) then
      Exit(ReadSourceFile(AFile));
    ABinary := True;
    if Resource then
      ObjectResourceToText(Input, Output)
    else
      ObjectBinaryToText(Input, Output);
    SetLength(Text, Output.Size);
    if Output.Size > 0 then
      Move(Output.Memory^, Text[0], Output.Size);
    Result := TEncoding.UTF8.GetString(Text);
  finally
    Output.Free;
    Input.Free;
  end;
end;

procedure TFormReader.Next;

  function Current: Char;
  begin
    if FPos <= Length(FText) then
      Result := FText[FPos]
    else
      Result := #0;
  end;

begin
  while (FPos <= Length(FText)) and (FText[FPos] <= ' ') do
  begin
    if FText[FPos] = #10 then
    begin
      Inc(FLine);
      FLineStart := FPos + 1;
    end;
    Inc(FPos);
  end;
  FTokenLine := FLine;
  FTokenCol := FPos - FLineStart + 1;
  FValue := '';
  var Start := FPos;
  if FPos > Length(FText) then
    FKind := ftEnd
  else if Current.IsLetter or (Current = '_') or (Current = '&') then
  begin
    FKind := ftName;
    while Current.IsLetterOrDigit or (Current = '_') or (Current = '.') or (Current = '&') do
      Inc(FPos);
    FValue := Copy(FText, Start, FPos - Start);
  end
  else if (Current = '''') or (Current = '#') then
  begin
    FKind := ftText;
    while (Current = '''') or (Current = '#') do
      if Current = '''' then
      begin
        Inc(FPos);
        while (FPos <= Length(FText)) and (FText[FPos] <> '''') and (FText[FPos] <> #10) do
          Inc(FPos);
        Inc(FPos);
      end
      else
      begin
        Inc(FPos);
        while Current.IsLetterOrDigit or (Current = '$') do
          Inc(FPos);
      end;
  end
  else if Current.IsDigit or (Current = '-') or (Current = '$') then
  begin
    FKind := ftNumber;
    Inc(FPos);
    while Current.IsLetterOrDigit or (Current = '.') or (Current = '+') or (Current = '-') do
      Inc(FPos);
  end
  else if Current = '{' then
  begin
    // Binary data as hex digits.
    FKind := ftText;
    while (FPos <= Length(FText)) and (FText[FPos] <> '}') do
    begin
      if FText[FPos] = #10 then
      begin
        Inc(FLine);
        FLineStart := FPos + 1;
      end;
      Inc(FPos);
    end;
    Inc(FPos);
  end
  else
  begin
    FKind := ftSymbol;
    FValue := Current;
    Inc(FPos);
  end;
end;

function TFormReader.IsName(const AWord: string): Boolean;
begin
  Result := (FKind = ftName) and SameText(FValue, AWord);
end;

function TFormReader.IsSymbol(AChar: Char): Boolean;
begin
  Result := (FKind = ftSymbol) and (FValue = AChar);
end;

function TFormReader.ObjectAhead: Boolean;
begin
  Result := IsName('object') or IsName('inherited') or IsName('inline');
end;

procedure TFormReader.ReadObject(AParent: TFormObject; ADepth: Integer);
var
  Item: TFormObject;
begin
  Next; // object, inherited, inline
  if (FKind <> ftName) or (ADepth > 100) then
    Exit;
  Item := TFormObject.Create;
  FForm.Objects.Add(Item);
  Item.Parent := AParent;
  Item.Line := FTokenLine;
  Item.Col := FTokenCol;
  Item.ClassName_ := FValue;
  Item.ClassLine := FTokenLine;
  Item.ClassCol := FTokenCol;
  Next;
  if IsSymbol(':') then
  begin
    Next;
    Item.Name := Item.ClassName_;
    Item.ClassName_ := FValue;
    Item.ClassLine := FTokenLine;
    Item.ClassCol := FTokenCol;
    Next;
  end;
  // The order of the child in an inherited form: "[2]".
  if IsSymbol('[') then
  begin
    while (FKind <> ftEnd) and not IsSymbol(']') do
      Next;
    Next;
  end;
  while (FKind <> ftEnd) and not IsName('end') do
    if ObjectAhead then
      ReadObject(Item, ADepth + 1)
    else if FKind = ftName then
      ReadProperty(Item, '', ADepth)
    else
      Next;
  Item.EndLine := FTokenLine;
  Next; // end
end;

procedure TFormReader.ReadProperty(AObject: TFormObject; const APrefix: string; ADepth: Integer);
var
  Found: TFormProperty;
begin
  Found := Default(TFormProperty);
  Found.Name := APrefix + FValue;
  Found.Line := FTokenLine;
  Found.Col := FTokenCol;
  Next;
  if not IsSymbol('=') then
    Exit;
  Next;
  ReadValue(AObject, Found, ADepth);
  AObject.Properties.Add(Found);
end;

procedure TFormReader.ReadValue(AObject: TFormObject; var AProperty: TFormProperty; ADepth: Integer);
var
  Closing: Char;
begin
  case FKind of
    ftName:
      begin
        if not (SameText(FValue, 'True') or SameText(FValue, 'False') or SameText(FValue, 'nil')) then
        begin
          AProperty.Value := FValue;
          AProperty.ValueLine := FTokenLine;
          AProperty.ValueCol := FTokenCol;
        end;
        Next;
      end;
    ftText:
      begin
        Next;
        // A long string is split: 'first' + 'second'.
        while IsSymbol('+') do
        begin
          Next;
          if FKind = ftText then
            Next;
        end;
      end;
    ftNumber:
      Next;
    ftSymbol:
      if IsSymbol('<') then
      begin
        // A collection: "item ... end" for every element.
        Next;
        while (FKind <> ftEnd) and not IsSymbol('>') do
          if IsName('item') then
          begin
            Next;
            while (FKind <> ftEnd) and not IsName('end') do
              if (FKind = ftName) and (ADepth < 100) then
                ReadProperty(AObject, AProperty.Name + '.', ADepth + 1)
              else
                Next;
            Next;
          end
          else
            Next;
        Next;
      end
      else if IsSymbol('[') or IsSymbol('(') then
      begin
        if IsSymbol('[') then
          Closing := ']'
        else
          Closing := ')';
        while (FKind <> ftEnd) and not IsSymbol(Closing) do
          Next;
        Next;
      end
      else
        Next;
  end;
end;

function ParseForm(const AText: string): TFormFile;
var
  Reader: TFormReader;
begin
  Result := TFormFile.Create;
  Reader := TFormReader.Create;
  try
    Reader.FText := AText;
    Reader.FPos := 1;
    Reader.FLine := 1;
    Reader.FLineStart := 1;
    Reader.FForm := Result;
    Reader.Next;
    while Reader.FKind <> ftEnd do
      if Reader.ObjectAhead then
        Reader.ReadObject(nil, 0)
      else
        Reader.Next;
  finally
    Reader.Free;
  end;
end;

end.
