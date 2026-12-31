{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// A reader for the XML of project files: elements, attributes and text. Namespaces, processing instructions,
// comments and document types are passed over. Damaged input yields the elements that could be read.
unit BadgerMemory.Xml;

interface

uses
  System.SysUtils, System.Generics.Collections;

type
  TXmlElement = class
  private
    FName: string;
    FText: string;
    FAttributes: TDictionary<string, string>;
    FChildren: TObjectList<TXmlElement>;
  public
    constructor Create(const AName: string);
    destructor Destroy; override;
    // Empty if the element has no such attribute.
    function Attribute(const AName: string): string;
    // The first child of that name, nil if there is none.
    function Child(const AName: string): TXmlElement;
    property Name: string read FName;
    property Text: string read FText;
    property Children: TObjectList<TXmlElement> read FChildren;
  end;

// The document element of a text; nil if there is none. The caller owns the result.
function ParseXml(const AText: string): TXmlElement;

implementation

uses
  System.StrUtils, System.Character;

constructor TXmlElement.Create(const AName: string);
begin
  inherited Create;
  FName := AName;
  FAttributes := TDictionary<string, string>.Create;
  FChildren := TObjectList<TXmlElement>.Create(True);
end;

destructor TXmlElement.Destroy;
begin
  FChildren.Free;
  FAttributes.Free;
  inherited;
end;

function TXmlElement.Attribute(const AName: string): string;
begin
  if not FAttributes.TryGetValue(LowerCase(AName), Result) then
    Result := '';
end;

function TXmlElement.Child(const AName: string): TXmlElement;
var
  Item: TXmlElement;
begin
  for Item in FChildren do
    if SameText(Item.Name, AName) then
      Exit(Item);
  Result := nil;
end;

function Decode(const AText: string): string;
var
  Start, Finish, Code: Integer;
  Name: string;
begin
  Start := Pos('&', AText);
  if Start = 0 then
    Exit(AText);
  var Builder := TStringBuilder.Create;
  try
    var Done := 1;
    while Start > 0 do
    begin
      Finish := PosEx(';', AText, Start + 1);
      if (Finish = 0) or (Finish - Start > 10) then
      begin
        Start := PosEx('&', AText, Start + 1);
        Continue;
      end;
      Name := Copy(AText, Start + 1, Finish - Start - 1);
      Code := -1;
      if Name = 'amp' then
        Code := Ord('&')
      else if Name = 'lt' then
        Code := Ord('<')
      else if Name = 'gt' then
        Code := Ord('>')
      else if Name = 'quot' then
        Code := Ord('"')
      else if Name = 'apos' then
        Code := Ord('''')
      else if Name.StartsWith('#x') then
        Code := StrToIntDef('$' + Name.Substring(2), -1)
      else if Name.StartsWith('#') then
        Code := StrToIntDef(Name.Substring(1), -1);
      if (Code >= 0) and (Code <= $FFFF) then
      begin
        Builder.Append(Copy(AText, Done, Start - Done)).Append(Char(Code));
        Done := Finish + 1;
      end;
      Start := PosEx('&', AText, Finish + 1);
    end;
    Builder.Append(Copy(AText, Done, MaxInt));
    Result := Builder.ToString;
  finally
    Builder.Free;
  end;
end;

function ParseXml(const AText: string): TXmlElement;
var
  Position: Integer;
  Stack: TList<TXmlElement>;
  Root: TXmlElement;

  function Current: Char;
  begin
    if Position <= Length(AText) then
      Result := AText[Position]
    else
      Result := #0;
  end;

  procedure SkipBlanks;
  begin
    while (Position <= Length(AText)) and (AText[Position] <= ' ') do
      Inc(Position);
  end;

  procedure SkipPast(const AMark: string);
  var
    Found: Integer;
  begin
    Found := PosEx(AMark, AText, Position);
    if Found = 0 then
      Position := Length(AText) + 1
    else
      Position := Found + Length(AMark);
  end;

  function Name: string;
  var
    Start: Integer;
  begin
    Start := Position;
    while (Position <= Length(AText)) and (AText[Position] > ' ') and
      not CharInSet(AText[Position], ['/', '>', '=', '<']) do
      Inc(Position);
    Result := Copy(AText, Start, Position - Start);
  end;

  procedure Tag;
  var
    Element: TXmlElement;
    Key: string;
    Quote: Char;
    Start: Integer;
  begin
    Element := TXmlElement.Create(Name);
    if Stack.Count > 0 then
      Stack.Last.Children.Add(Element)
    else if Root = nil then
      Root := Element
    else
    begin
      Element.Free;
      Position := Length(AText) + 1;
      Exit;
    end;
    while Position <= Length(AText) do
    begin
      SkipBlanks;
      if Current = '>' then
      begin
        Inc(Position);
        Stack.Add(Element);
        Exit;
      end;
      if Current = '/' then
      begin
        SkipPast('>');
        Exit;
      end;
      Key := Name;
      if Key = '' then
      begin
        Inc(Position);
        Continue;
      end;
      SkipBlanks;
      if Current <> '=' then
        Continue;
      Inc(Position);
      SkipBlanks;
      Quote := Current;
      if (Quote <> '"') and (Quote <> '''') then
        Continue;
      Inc(Position);
      Start := Position;
      SkipPast(Quote);
      Element.FAttributes.AddOrSetValue(LowerCase(Key), Decode(Copy(AText, Start, Position - Start - 1)));
    end;
  end;

  procedure AddText(const AValue: string);
  begin
    if (Stack.Count > 0) and (AValue.Trim <> '') then
      Stack.Last.FText := Stack.Last.FText + AValue;
  end;

var
  Start: Integer;
begin
  Root := nil;
  Position := 1;
  Stack := TList<TXmlElement>.Create;
  try
    while Position <= Length(AText) do
      if Current <> '<' then
      begin
        Start := Position;
        while (Position <= Length(AText)) and (AText[Position] <> '<') do
          Inc(Position);
        AddText(Decode(Copy(AText, Start, Position - Start)));
      end
      else if Copy(AText, Position, 4) = '<!--' then
        SkipPast('-->')
      else if Copy(AText, Position, 9) = '<![CDATA[' then
      begin
        Start := Position + 9;
        SkipPast(']]>');
        AddText(Copy(AText, Start, Position - Start - 3));
      end
      else if (Copy(AText, Position, 2) = '<?') or (Copy(AText, Position, 2) = '<!') then
        SkipPast('>')
      else if Copy(AText, Position, 2) = '</' then
      begin
        SkipPast('>');
        if Stack.Count > 0 then
          Stack.Delete(Stack.Count - 1);
      end
      else
      begin
        Inc(Position);
        Tag;
      end;
  finally
    Stack.Free;
  end;
  Result := Root;
end;

end.
