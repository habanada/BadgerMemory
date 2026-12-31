{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// What an editor or an agent asks of the code: what a name is, where it is declared and used, what can be typed,
// who calls whom and which types derive from which. Positions are one based.
unit BadgerMemory.Features;

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, System.Generics.Defaults, BadgerMemory.Lexer,
  BadgerMemory.Model, BadgerMemory.Workspace, BadgerMemory.Resolver;

type
  TLocation = record
    FileName: string;
    Line, Col, Len: Integer;
    // Last line of the declaration, for outlines.
    EndLine: Integer;
  end;

  // A declaration as plain data: it stays valid after the units were parsed again.
  TSymbolInfo = record
    Name, Qualified, Kind, Signature, UnitName, Documentation: string;
    Declaration: TLocation;
    Implementation_: TLocation;   // FileName is empty if there is none
    Key: string;
    IsLocal, IsType, IsRoutine, IsVirtual: Boolean;
  end;

  TReference = record
    Location: TLocation;
    IsDeclaration, IsCall, IsWrite: Boolean;
    Container: string;            // qualified name of the routine around it
    ContainerLocation: TLocation;
  end;

  TCompletionItem = record
    Name, Kind, Detail, Documentation: string;
    // Order in the list: locals, members by how far up they are declared, the unit, the rest, keywords.
    SortGroup: Integer;
  end;

  TSignatureHelp = record
    Signatures: TArray<string>;
    Parameters: TArray<TArray<string>>;
    ActiveSignature, ActiveParameter: Integer;
  end;

  TOutlineItem = record
    Info: TSymbolInfo;
    Depth: Integer;
  end;

  // The resolved names of one file, kept until a file changes.
  TWalk = class
  public
    Resolver: TResolver;
    Model: TUnitModel;
    Generation: Integer;
    Items: TList<TOccurrence>;
    constructor Create;
    destructor Destroy; override;
  end;

  TFeatures = class
  private
    FWorkspace: TWorkspace;
    FWalks: TObjectDictionary<string, TWalk>;
    function Walked(const AFile: string): TWalk;
    function NewResolver: TResolver;
    function LocationOf(ASymbol: TSymbol; AImplementation: Boolean): TLocation;
    function Info(ASymbol: TSymbol): TSymbolInfo;
    function DocumentationOf(ASymbol: TSymbol): string;
    function OccurrenceAt(const AFile: string; ALine, ACol: Integer; out AOccurrence: TOccurrence): Boolean;
    function CandidateFiles(const AName: string): TArray<string>;
    function ReferencesTo(const ATarget: TSymbolInfo; AOnlyFile: Boolean): TArray<TReference>;
    function ModelSymbol(const AInfo: TSymbolInfo): TSymbol;
    function InProject(const AFile: string): Boolean;
  public
    // The forms that name something, as text or in the binary format.
    function FormsNaming(const AName: string; ABinary: Boolean): TArray<string>;
    constructor Create(AWorkspace: TWorkspace);
    destructor Destroy; override;
    // Every resolved name of a file; nil if it cannot be read. Valid until the next change.
    function Occurrences(const AFile: string): TList<TOccurrence>;
    // The declaration of the name at a position.
    function SymbolAt(const AFile: string; ALine, ACol: Integer; out AInfo: TSymbolInfo): Boolean;
    // The declaration of the type of what stands at a position.
    function TypeAt(const AFile: string; ALine, ACol: Integer; out AInfo: TSymbolInfo): Boolean;
    function References(const AFile: string; ALine, ACol: Integer; AWithDeclaration: Boolean): TArray<TReference>;
    // Occurrences of the name at a position inside its own file.
    function Highlights(const AFile: string; ALine, ACol: Integer): TArray<TReference>;
    // Overrides, implementations of an interface method or derived types.
    function Implementations(const AFile: string; ALine, ACol: Integer): TArray<TSymbolInfo>;
    // The other methods that share the slot of a virtual or interface method: the declaration it overrides, first
    // if there is one (ABaseFirst), and every override or implementation below it. AOutside names a declaration
    // of the slot that lies outside of the project.
    function Family(const ATarget: TSymbolInfo; out ABaseFirst: Boolean; out AOutside: string): TArray<TSymbolInfo>;
    function Completions(const AFile: string; ALine, ACol: Integer): TArray<TCompletionItem>;
    function SignatureHelp(const AFile: string; ALine, ACol: Integer; out AHelp: TSignatureHelp): Boolean;
    function Outline(const AFile: string): TArray<TOutlineItem>;
    // Declarations of the project whose name matches a query.
    function Search(const AQuery: string; ALimit: Integer): TArray<TSymbolInfo>;
    // Declarations of a name such as "TFoo" or "TFoo.Bar".
    function Lookup(const AName: string): TArray<TSymbolInfo>;
    function ReferencesOfSymbol(const ATarget: TSymbolInfo): TArray<TReference>;
    // Every place that has to change if the name at a position gets another name. Raises if it cannot.
    function Rename(const AFile: string; ALine, ACol: Integer; const ANewName: string): TArray<TLocation>;
    function Callers(const ATarget: TSymbolInfo): TArray<TReference>;
    // The routines a routine calls.
    function Callees(const ATarget: TSymbolInfo): TArray<TReference>;
    function CalleeInfos(const ATarget: TSymbolInfo): TArray<TSymbolInfo>;
    function Supertypes(const ATarget: TSymbolInfo): TArray<TSymbolInfo>;
    function Subtypes(const ATarget: TSymbolInfo): TArray<TSymbolInfo>;
    property Workspace: TWorkspace read FWorkspace;
  end;

function IsValidIdentifier(const AName: string): Boolean;

implementation

uses
  System.StrUtils, System.Character, BadgerMemory.Ast, BadgerMemory.Parser, BadgerMemory.Preprocessor, BadgerMemory.Dfm, BadgerMemory.Forms;

const
  Keywords: array[0..63] of string = ('and', 'array', 'as', 'asm', 'begin', 'case', 'class', 'const', 'constructor',
    'destructor', 'div', 'do', 'downto', 'else', 'end', 'except', 'file', 'finalization', 'finally', 'for', 'function',
    'goto', 'if', 'implementation', 'in', 'inherited', 'initialization', 'inline', 'interface', 'is', 'label',
    'library', 'mod', 'nil', 'not', 'object', 'of', 'or', 'packed', 'procedure', 'program', 'property', 'raise',
    'record', 'repeat', 'resourcestring', 'set', 'shl', 'shr', 'string', 'then', 'threadvar', 'to', 'try', 'type',
    'unit', 'until', 'uses', 'var', 'while', 'with', 'xor', 'out', 'override');

function IsValidIdentifier(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := (AName <> '') and (AName[1].IsLetter or (AName[1] = '_')) and not IsReservedWord(AName);
  if Result then
    for I := 2 to Length(AName) do
      if not (AName[I].IsLetterOrDigit or (AName[I] = '_')) then
        Exit(False);
end;

constructor TFeatures.Create(AWorkspace: TWorkspace);
begin
  inherited Create;
  FWorkspace := AWorkspace;
  FWalks := TObjectDictionary<string, TWalk>.Create([doOwnsValues]);
end;

constructor TWalk.Create;
begin
  inherited Create;
  Items := TList<TOccurrence>.Create;
end;

destructor TWalk.Destroy;
begin
  Items.Free;
  Resolver.Free;
  inherited;
end;

destructor TFeatures.Destroy;
begin
  FWalks.Free;
  inherited;
end;

function TFeatures.Walked(const AFile: string): TWalk;
var
  Model: TUnitModel;
  Entry: TWalk;
  Key: string;
begin
  Result := nil;
  // The names of a form file belong to the unit beside it.
  if IsFormFile(AFile) then
  begin
    var UnitFile := UnitFileOfForm(AFile);
    if UnitFile = '' then
      Exit;
    Model := FWorkspace.ModelOfFile(UnitFile);
  end
  else
    Model := FWorkspace.ModelWithTree(AFile);
  if Model = nil then
    Exit;
  Key := LowerCase(AFile);
  if FWalks.TryGetValue(Key, Result) and (Result.Generation = FWorkspace.Generation) and (Result.Model = Model) then
    Exit;
  FWalks.Remove(Key);
  // A few files are enough: the one being edited and those looked at beside it.
  if FWalks.Count >= 4 then
    FWalks.Clear;
  Entry := TWalk.Create;
  try
    Entry.Resolver := NewResolver;
    Entry.Model := Model;
    if IsFormFile(AFile) then
      Entry.Items.AddRange(AnalyzeForm(FWorkspace, Entry.Resolver, AFile).Names)
    else
      Entry.Resolver.Walk(Model,
        procedure(const AItem: TOccurrence)
        begin
          Entry.Items.Add(AItem);
        end);
    Entry.Generation := FWorkspace.Generation;
    FWalks.Add(Key, Entry);
  except
    Entry.Free;
    raise;
  end;
  Result := Entry;
end;

function TFeatures.Occurrences(const AFile: string): TList<TOccurrence>;
var
  Found: TWalk;
begin
  Found := Walked(AFile);
  if Found = nil then
    Result := nil
  else
    Result := Found.Items;
end;

function TFeatures.NewResolver: TResolver;
begin
  Result := TResolver.Create(FWorkspace);
end;

function TFeatures.LocationOf(ASymbol: TSymbol; AImplementation: Boolean): TLocation;
begin
  Result := Default(TLocation);
  if AImplementation then
  begin
    if ASymbol.ImplLine = 0 then
      Exit;
    Result.FileName := ASymbol.Owner.FileOf(ASymbol.ImplFileIndex);
    Result.Line := ASymbol.ImplLine;
    Result.Col := ASymbol.ImplCol;
    Result.EndLine := ASymbol.ImplEndLine;
  end
  else if ASymbol.Kind = skUnit then
  begin
    Result.FileName := ASymbol.Owner.FileName;
    Result.Line := 1;
    Result.Col := 1;
    Result.EndLine := 1;
  end
  else
  begin
    Result.FileName := ASymbol.Owner.FileOf(ASymbol.FileIndex);
    Result.Line := ASymbol.Line;
    Result.Col := ASymbol.Col;
    Result.EndLine := ASymbol.EndLine;
  end;
  Result.Len := Length(ASymbol.Name);
end;

// The comment block that ends directly above the declaration or the implementation.
function TFeatures.DocumentationOf(ASymbol: TSymbol): string;

  function Above(const AFile: string; ALine: Integer): string;
  var
    Lines: TStringList;
    Index: Integer;
    Text: string;
    Block: Boolean;
  begin
    Result := '';
    if ALine <= 1 then
      Exit;
    Lines := TStringList.Create;
    try
      try
        Lines.Text := FWorkspace.TextOf(AFile);
      except
        Exit;
      end;
      Index := ALine - 2;
      Block := False;
      while (Index >= 0) and (Index < Lines.Count) and (ALine - 2 - Index < 40) do
      begin
        Text := Lines[Index].Trim;
        if Text.EndsWith('}') and not Text.StartsWith('{$') then
          Block := True;
        if Text.StartsWith('//') then
          Result := Text.TrimLeft(['/', ' ']) + sLineBreak + Result
        else if Block then
        begin
          Result := Text.Trim(['{', '}', ' ']) + sLineBreak + Result;
          if Text.StartsWith('{') then
            Break;
        end
        else if not (Text.StartsWith('[') or Text.StartsWith('{$')) then
          Break;
        Dec(Index);
      end;
      // XML documentation: keep the text of the tags.
      if Result.Contains('<summary>') then
        Result := Result.Replace('<summary>', '').Replace('</summary>', '').Replace('<param name="', '')
          .Replace('</param>', '').Replace('<returns>', 'Returns: ').Replace('</returns>', '').Replace('">', ': ')
          .Replace('<remarks>', '').Replace('</remarks>', '');
      Result := Result.Trim;
    finally
      Lines.Free;
    end;
  end;

begin
  Result := Above(ASymbol.Owner.FileOf(ASymbol.FileIndex), ASymbol.Line);
  if (Result = '') and (ASymbol.ImplLine > 0) then
    Result := Above(ASymbol.Owner.FileOf(ASymbol.ImplFileIndex), ASymbol.ImplLine);
end;

function TFeatures.Info(ASymbol: TSymbol): TSymbolInfo;
var
  Parent: TSymbol;
begin
  Result := Default(TSymbolInfo);
  Result.Name := ASymbol.Name;
  Result.Qualified := ASymbol.QualifiedName;
  Result.Kind := KindNames[ASymbol.Kind];
  Result.Signature := ASymbol.Signature;
  if Result.Signature = '' then
    Result.Signature := KindNames[ASymbol.Kind] + ' ' + ASymbol.Name;
  Result.UnitName := ASymbol.Owner.Name;
  Result.Declaration := LocationOf(ASymbol, False);
  Result.Implementation_ := LocationOf(ASymbol, True);
  Result.Key := TResolver.KeyOf(ASymbol);
  Result.IsType := ASymbol.IsType;
  Result.IsRoutine := ASymbol.IsRoutine;
  Result.IsVirtual := [sfVirtual, sfOverride, sfAbstract] * ASymbol.Flags <> [];
  Parent := ASymbol.Parent;
  while (Parent <> nil) and not Parent.IsRoutine do
    Parent := Parent.Parent;
  Result.IsLocal := (Parent <> nil) or (ASymbol.Kind = skLocal);
end;

function TFeatures.OccurrenceAt(const AFile: string; ALine, ACol: Integer; out AOccurrence: TOccurrence): Boolean;
var
  List: TList<TOccurrence>;
  Item: TOccurrence;
begin
  Result := False;
  List := Occurrences(AFile);
  if List = nil then
    Exit;
  for Item in List do
    if (Item.FileIndex = 0) and (Item.Line = ALine) and (ACol >= Item.Col) and (ACol <= Item.Col + Item.Len) then
      // The first report of a position wins unless the cursor is exactly inside a later one.
      if not Result or (ACol < Item.Col + Item.Len) and (ACol >= AOccurrence.Col + AOccurrence.Len) then
      begin
        AOccurrence := Item;
        Result := True;
      end;
end;

function TFeatures.SymbolAt(const AFile: string; ALine, ACol: Integer; out AInfo: TSymbolInfo): Boolean;
var
  Item: TOccurrence;
begin
  Result := OccurrenceAt(AFile, ALine, ACol, Item);
  if Result then
  begin
    AInfo := Info(Item.Symbol);
    AInfo.Documentation := DocumentationOf(Item.Symbol);
  end;
end;

function TFeatures.TypeAt(const AFile: string; ALine, ACol: Integer; out AInfo: TSymbolInfo): Boolean;
var
  Item: TOccurrence;
  Value: TVal;
begin
  Result := False;
  if not OccurrenceAt(AFile, ALine, ACol, Item) then
    Exit;
  Value := Walked(AFile).Resolver.TypeOfSymbol(Item.Symbol, nil);
  // The element of a pointer or of a class reference is the declared type.
  while (Value <> nil) and (Value.Symbol = nil) and (Value.Element <> nil) do
    Value := Value.Element;
  if (Value = nil) or (Value.Symbol = nil) then
    Exit;
  AInfo := Info(Value.Symbol);
  Result := AInfo.Declaration.FileName <> '';
end;

// Files of the project whose text holds the name at all.
function TFeatures.CandidateFiles(const AName: string): TArray<string>;
var
  Item: string;
  List: TList<string>;
begin
  List := TList<string>.Create;
  try
    for Item in FWorkspace.RootFiles do
      try
        if ContainsText(FWorkspace.TextOf(Item), AName) then
          List.Add(Item);
      except
        on E: EStreamError do
          Continue;
      end;
    Result := List.ToArray;
  finally
    List.Free;
  end;
end;

// Form files of the project that hold the name; with ABinary only those in the binary format.
function TFeatures.FormsNaming(const AName: string; ABinary: Boolean): TArray<string>;
var
  Form, Text: string;
  Binary: Boolean;
begin
  Result := nil;
  for var Item in FWorkspace.RootFiles do
  begin
    Form := FormFileOf(Item);
    if Form = '' then
      Continue;
    try
      Binary := False;
      if FWorkspace.HasOverlay(Form) then
        Text := FWorkspace.TextOf(Form)
      else
        Text := ReadFormText(Form, Binary);
    except
      on E: EStreamError do
        Continue;
    end;
    if (Binary or not ABinary) and ContainsText(Text, AName) then
      Result := Result + [Form];
  end;
end;

function TFeatures.ReferencesTo(const ATarget: TSymbolInfo; AOnlyFile: Boolean): TArray<TReference>;
var
  Files: TArray<string>;
  Path: string;
  Model: TUnitModel;
  Resolver: TResolver;
  List: TList<TReference>;
  Seen: TDictionary<string, Boolean>;
  Take: TOccurrenceProc;
  FormFile: string;
begin
  FormFile := '';
  if AOnlyFile or ATarget.IsLocal then
    Files := [ATarget.Declaration.FileName]
  else
    Files := CandidateFiles(ATarget.Name) + FormsNaming(ATarget.Name, False);
  List := TList<TReference>.Create;
  Seen := TDictionary<string, Boolean>.Create;
  Resolver := NewResolver;
  try
    Take :=
    procedure(const AItem: TOccurrence)
    var
      Found: TReference;
      Place: string;
    begin
      if not SameText(AItem.Symbol.Name, ATarget.Name) or (TResolver.KeyOf(AItem.Symbol) <> ATarget.Key) then
        Exit;
      Found := Default(TReference);
      if FormFile <> '' then
        Found.Location.FileName := FormFile
      else
        Found.Location.FileName := Model.FileOf(AItem.FileIndex);
      Found.Location.Line := AItem.Line;
      Found.Location.Col := AItem.Col;
      Found.Location.Len := AItem.Len;
      Found.Location.EndLine := AItem.Line;
      Found.IsDeclaration := AItem.IsDeclaration;
      Found.IsCall := AItem.IsCall and not AItem.IsDeclaration;
      Found.IsWrite := AItem.IsWrite;
      Found.Container := AItem.Container.QualifiedName;
      if AItem.Container.ImplLine > 0 then
        Found.ContainerLocation := LocationOf(AItem.Container, True)
      else
        Found.ContainerLocation := LocationOf(AItem.Container, False);
      Place := Format('%s:%d:%d', [LowerCase(Found.Location.FileName), Found.Location.Line, Found.Location.Col]);
      if not Seen.ContainsKey(Place) then
      begin
        Seen.Add(Place, True);
        List.Add(Found);
      end;
    end;
    for Path in Files do
    begin
      FormFile := '';
      if IsFormFile(Path) then
      begin
        FormFile := Path;
        var Names := Occurrences(Path);
        if Names <> nil then
          for var Item in Names do
            Take(Item);
        Continue;
      end;
      Model := FWorkspace.ModelWithTree(Path);
      if Model = nil then
        Continue;
      // One file, as for highlighting, comes from the cache.
      if Length(Files) = 1 then
      begin
        for var Item in Occurrences(Path) do
          Take(Item);
      end
      else
        Resolver.Walk(Model, Take);
    end;
    List.Sort(TComparer<TReference>.Construct(
      function(const ALeft, ARight: TReference): Integer
      begin
        Result := CompareText(ALeft.Location.FileName, ARight.Location.FileName);
        if Result = 0 then
          Result := ALeft.Location.Line - ARight.Location.Line;
        if Result = 0 then
          Result := ALeft.Location.Col - ARight.Location.Col;
      end));
    Result := List.ToArray;
  finally
    Resolver.Free;
    Seen.Free;
    List.Free;
  end;
end;

function TFeatures.References(const AFile: string; ALine, ACol: Integer; AWithDeclaration: Boolean): TArray<TReference>;
var
  Target: TSymbolInfo;
  All: TArray<TReference>;
  Item: TReference;
begin
  Result := nil;
  if not SymbolAt(AFile, ALine, ACol, Target) then
    Exit;
  All := ReferencesTo(Target, False);
  for Item in All do
    if AWithDeclaration or not Item.IsDeclaration then
      Result := Result + [Item];
end;

function TFeatures.ReferencesOfSymbol(const ATarget: TSymbolInfo): TArray<TReference>;
begin
  Result := ReferencesTo(ATarget, False);
end;

function TFeatures.Rename(const AFile: string; ALine, ACol: Integer; const ANewName: string): TArray<TLocation>;
var
  Target: TSymbolInfo;
  List: TList<TLocation>;
  Seen: TDictionary<string, Boolean>;

  procedure Add(const ALocation: TLocation);
  var
    Key: string;
  begin
    Key := Format('%s:%d:%d', [LowerCase(ALocation.FileName), ALocation.Line, ALocation.Col]);
    if (ALocation.FileName = '') or Seen.ContainsKey(Key) then
      Exit;
    Seen.Add(Key, True);
    List.Add(ALocation);
  end;

  procedure AddAll(const AInfo: TSymbolInfo);
  var
    Item: TReference;
  begin
    Add(AInfo.Declaration);
    for Item in ReferencesTo(AInfo, False) do
      Add(Item.Location);
  end;

var
  Symbol, Routine, Member: TSymbol;
  Root: string;
  Inside: Boolean;
begin
  if not IsValidIdentifier(ANewName) then
    raise EArgumentException.CreateFmt('"%s" is not a valid identifier', [ANewName]);
  if not SymbolAt(AFile, ALine, ACol, Target) then
    raise EArgumentException.Create('there is no name at this position');
  if (Target.Kind = 'unit') or (Target.Kind = 'intrinsic') then
    raise EArgumentException.Create('a ' + Target.Kind + ' cannot be renamed here');
  Inside := SameText(Target.Declaration.FileName, AFile);
  for Root in FWorkspace.Settings.Roots do
    Inside := Inside or Target.Declaration.FileName.StartsWith(Root, True);
  if not Inside then
    raise EArgumentException.CreateFmt('%s is declared outside of the project, in %s', [Target.Name,
      Target.Declaration.FileName]);
  if not Target.IsLocal then
  begin
    var Binary := FormsNaming(Target.Name, True);
    if Binary <> nil then
      raise EArgumentException.CreateFmt('%s holds the name in the binary format; save it as text first',
        [Binary[0]]);
  end;
  // Methods of one slot keep the same name.
  var BaseFirst: Boolean;
  var Outside: string;
  var Related := Family(Target, BaseFirst, Outside);
  if Outside <> '' then
    raise EArgumentException.CreateFmt('%s overrides %s, which is declared outside of the project', [Target.Name,
      Outside]);
  List := TList<TLocation>.Create;
  Seen := TDictionary<string, Boolean>.Create;
  try
    AddAll(Target);
    // The parameter in the other heading of the routine has the same name.
    if Target.Kind = 'parameter' then
    begin
      Symbol := nil;
      var Model := FWorkspace.ModelOfFile(Target.Declaration.FileName);
      if Model <> nil then
        for Routine in Model.Symbols do
          if Routine.IsRoutine and (Routine.ImplLine > 0) and (Routine.Members <> nil) and
            (((Target.Declaration.Line >= Routine.ImplLine) and (Target.Declaration.Line <= Routine.ImplEndLine)) or
            ((Target.Declaration.Line >= Routine.StartLine) and (Target.Declaration.Line <= Routine.EndLine))) then
          begin
            for Member in Routine.Members do
              if (Member.Kind = skParam) and SameText(Member.Name, Target.Name) then
                Symbol := Member;
          end;
      if Symbol <> nil then
        AddAll(Info(Symbol));
    end;
    for var Other in Related do
      AddAll(Other);
    Result := List.ToArray;
  finally
    Seen.Free;
    List.Free;
  end;
end;

function TFeatures.Highlights(const AFile: string; ALine, ACol: Integer): TArray<TReference>;
var
  Target: TSymbolInfo;
  Copy_: TSymbolInfo;
begin
  Result := nil;
  if not SymbolAt(AFile, ALine, ACol, Target) then
    Exit;
  Copy_ := Target;
  Copy_.Declaration.FileName := AFile;
  Result := ReferencesTo(Copy_, True);
end;

function TFeatures.Callers(const ATarget: TSymbolInfo): TArray<TReference>;
var
  Item: TReference;
begin
  Result := nil;
  for Item in ReferencesTo(ATarget, False) do
    if not Item.IsDeclaration then
      Result := Result + [Item];
end;

function TFeatures.Callees(const ATarget: TSymbolInfo): TArray<TReference>;
var
  Model: TUnitModel;
  Resolver: TResolver;
  List: TList<TReference>;
  Seen: TDictionary<string, Boolean>;
  Path: string;
begin
  Result := nil;
  if ATarget.Implementation_.FileName <> '' then
    Path := ATarget.Implementation_.FileName
  else
    Path := ATarget.Declaration.FileName;
  Model := FWorkspace.ModelWithTree(Path);
  if Model = nil then
    Exit;
  List := TList<TReference>.Create;
  Seen := TDictionary<string, Boolean>.Create;
  Resolver := NewResolver;
  try
    Resolver.Walk(Model,
      procedure(const AItem: TOccurrence)
      var
        Found: TReference;
        Callee: string;
      begin
        if AItem.IsDeclaration or not AItem.IsCall or (TResolver.KeyOf(AItem.Container) <> ATarget.Key) then
          Exit;
        Callee := TResolver.KeyOf(AItem.Symbol);
        if Seen.ContainsKey(Callee) then
          Exit;
        Seen.Add(Callee, True);
        Found := Default(TReference);
        // Here the container is the routine that is called.
        Found.Container := AItem.Symbol.Owner.Name + '.' + AItem.Symbol.QualifiedName;
        if AItem.Symbol.ImplLine > 0 then
          Found.ContainerLocation := LocationOf(AItem.Symbol, True)
        else
          Found.ContainerLocation := LocationOf(AItem.Symbol, False);
        Found.Location.FileName := Model.FileOf(AItem.FileIndex);
        Found.Location.Line := AItem.Line;
        Found.Location.Col := AItem.Col;
        Found.Location.Len := AItem.Len;
        Found.IsCall := True;
        List.Add(Found);
      end);
    Result := List.ToArray;
  finally
    Resolver.Free;
    Seen.Free;
    List.Free;
  end;
end;

// The symbol of the current model that an earlier answer described.
function TFeatures.ModelSymbol(const AInfo: TSymbolInfo): TSymbol;
var
  Model: TUnitModel;
  Item: TSymbol;
begin
  Result := nil;
  Model := FWorkspace.ModelOfFile(AInfo.Declaration.FileName);
  if Model = nil then
    Model := FWorkspace.ModelOfUnit(AInfo.UnitName);
  if Model = nil then
    Exit;
  for Item in Model.Symbols do
    if SameText(Item.Name, AInfo.Name) and (Item.Line = AInfo.Declaration.Line) and (Item.Col = AInfo.Declaration.Col) then
      Exit(Item);
end;

function TFeatures.CalleeInfos(const ATarget: TSymbolInfo): TArray<TSymbolInfo>;
var
  Item: TReference;
  Info_: TSymbolInfo;
begin
  Result := nil;
  for Item in Callees(ATarget) do
  begin
    Info_ := Default(TSymbolInfo);
    Info_.Name := Item.Container.Substring(Item.Container.LastIndexOf('.') + 1);
    Info_.Qualified := Item.Container;
    Info_.Declaration := Item.ContainerLocation;
    Result := Result + [Info_];
  end;
end;

function TFeatures.Supertypes(const ATarget: TSymbolInfo): TArray<TSymbolInfo>;
var
  Resolver: TResolver;
  Symbol, Item: TSymbol;
begin
  Result := nil;
  Symbol := ModelSymbol(ATarget);
  if Symbol = nil then
    Exit;
  Resolver := NewResolver;
  try
    // Priming the resolver with the unit of the type.
    var Context := Default(TContext);
    Context.Model := Symbol.Owner;
    Resolver.TypeOfExpression(Context, nil);
    for Item in Resolver.Ancestors(Symbol) do
      Result := Result + [Info(Item)];
  finally
    Resolver.Free;
  end;
end;

// All types of the project that derive from the target, directly or through others.
function TFeatures.Subtypes(const ATarget: TSymbolInfo): TArray<TSymbolInfo>;
var
  Names: TList<string>;
  Seen: TDictionary<string, Boolean>;
  List: TList<TSymbolInfo>;
  Resolver: TResolver;
  I: Integer;
  Path, Wanted: string;
  Model: TUnitModel;
  Item: TSymbol;
  Ref: TTypeRef;
begin
  Names := TList<string>.Create;
  Seen := TDictionary<string, Boolean>.Create;
  List := TList<TSymbolInfo>.Create;
  Resolver := NewResolver;
  try
    Names.Add(ATarget.Name);
    I := 0;
    while (I < Names.Count) and (I < 200) do
    begin
      Wanted := Names[I];
      Inc(I);
      for Path in CandidateFiles(Wanted) do
      begin
        Model := FWorkspace.ModelOfFile(Path);
        if Model = nil then
          Continue;
        for Item in Model.Symbols do
        begin
          if (Item.Ancestors = nil) or not (Item.Kind in [skClass, skInterface, skObject]) then
            Continue;
          for Ref in Item.Ancestors do
            if (Ref.Form = tfNamed) and SameText(Ref.Name.Substring(Ref.Name.LastIndexOf('.') + 1), Wanted) then
            begin
              if not Seen.ContainsKey(TResolver.KeyOf(Item)) then
              begin
                Seen.Add(TResolver.KeyOf(Item), True);
                List.Add(Info(Item));
                Names.Add(Item.Name);
              end;
              Break;
            end;
        end;
      end;
    end;
    Result := List.ToArray;
  finally
    Resolver.Free;
    List.Free;
    Seen.Free;
    Names.Free;
  end;
end;

function TFeatures.InProject(const AFile: string): Boolean;
begin
  for var Root in FWorkspace.Settings.Roots do
    if AFile.StartsWith(Root, True) then
      Exit(True);
  Result := False;
end;

function SameParameters(ALeft, ARight: TSymbol): Boolean;

  function Types(ASymbol: TSymbol): string;
  begin
    Result := '';
    if ASymbol.Members <> nil then
      for var Item in ASymbol.Members do
        if Item.Kind = skParam then
          if Item.TypeRef <> nil then
            Result := Result + Item.TypeRef.Text + ';'
          else
            Result := Result + ';';
  end;

begin
  Result := SameText(Types(ALeft), Types(ARight));
end;

// The method of a type with the name and the parameters of another one.
function SlotIn(AType, ALike: TSymbol): TSymbol;
begin
  var List := AType.MembersNamed(ALike.Name);
  if List <> nil then
    for var Item in List do
      if Item.IsRoutine and SameParameters(Item, ALike) then
        Exit(Item);
  Result := nil;
end;

function TFeatures.Family(const ATarget: TSymbolInfo; out ABaseFirst: Boolean;
  out AOutside: string): TArray<TSymbolInfo>;
var
  Symbol, Base, Member: TSymbol;
  Resolver: TResolver;
  Derived: TSymbolInfo;
  Interface_: Boolean;
begin
  Result := nil;
  ABaseFirst := False;
  AOutside := '';
  Symbol := ModelSymbol(ATarget);
  if (Symbol = nil) or not Symbol.IsRoutine or (Symbol.Parent = nil) or not Symbol.Parent.IsType then
    Exit;
  Interface_ := Symbol.Parent.Kind = skInterface;
  if not Interface_ and ([sfVirtual, sfAbstract, sfOverride] * Symbol.Flags = []) then
    Exit;
  Base := Symbol;
  Resolver := NewResolver;
  try
    // Priming the resolver with the unit of the type.
    var Context := Default(TContext);
    Context.Model := Symbol.Owner;
    Resolver.TypeOfExpression(Context, nil);
    if sfOverride in Symbol.Flags then
      for var Above in Resolver.Ancestors(Symbol.Parent) do
      begin
        Member := SlotIn(Above, Symbol);
        if (Member = nil) or ([sfVirtual, sfAbstract, sfOverride] * Member.Flags = []) then
          Continue;
        if not InProject(Member.Owner.FileOf(Member.FileIndex)) then
        begin
          AOutside := Member.QualifiedName;
          Break;
        end;
        Base := Member;
      end;
    if Base <> Symbol then
    begin
      Result := [Info(Base)];
      ABaseFirst := True;
    end;
    var BaseKey := TResolver.KeyOf(Base.Parent);
    for Derived in Subtypes(Info(Base.Parent)) do
    begin
      var Type_ := ModelSymbol(Derived);
      if Type_ = nil then
        Continue;
      // Subtypes goes by names; a class of the same name elsewhere is not meant.
      if not Interface_ then
      begin
        var Below := False;
        for var Above in Resolver.Ancestors(Type_) do
          Below := Below or (TResolver.KeyOf(Above) = BaseKey);
        if not Below then
          Continue;
      end;
      Member := SlotIn(Type_, Base);
      if (Member <> nil) and (Member <> Symbol) and (Interface_ or (sfOverride in Member.Flags)) then
        Result := Result + [Info(Member)];
    end;
  finally
    Resolver.Free;
  end;
end;

function TFeatures.Implementations(const AFile: string; ALine, ACol: Integer): TArray<TSymbolInfo>;
var
  Target, Owner_: TSymbolInfo;
  Symbol, Member: TSymbol;
  Derived: TSymbolInfo;
begin
  Result := nil;
  if not SymbolAt(AFile, ALine, ACol, Target) then
    Exit;
  if Target.IsType then
    Exit(Subtypes(Target));
  Symbol := ModelSymbol(Target);
  if (Symbol <> nil) and Symbol.IsRoutine and (Symbol.Parent <> nil) and Symbol.Parent.IsType and
    ((Symbol.Parent.Kind = skInterface) or ([sfVirtual, sfAbstract, sfOverride] * Symbol.Flags <> [])) then
  begin
    Owner_ := Info(Symbol.Parent);
    for Derived in Subtypes(Owner_) do
    begin
      var Type_ := ModelSymbol(Derived);
      if Type_ = nil then
        Continue;
      Member := Type_.FindMember(Target.Name);
      if (Member <> nil) and Member.IsRoutine then
        Result := Result + [Info(Member)];
    end;
    if (Result = nil) and (Target.Implementation_.FileName <> '') then
      Result := [Target];
  end
  else
    Result := [Target];
end;

{ Completion }

type
  TTypingContext = record
    Prefix: string;
    Qualifier: string;     // the expression in front of a "."
    Callee: string;        // the expression in front of an open "("
    Argument: Integer;
    AfterDot: Boolean;
    InUses: Boolean;
  end;

// Looks at the tokens in front of the cursor.
function Typing(const AText: string; ALine, ACol: Integer): TTypingContext;
var
  Lexer: TLexer;
  Token: TToken;
  Tokens: TList<TToken>;
  Last, I, Depth, Start: Integer;

  function Joined(AFrom, ATo: Integer): string;
  var
    K: Integer;
  begin
    Result := '';
    for K := AFrom to ATo do
    begin
      if (Result <> '') and (Tokens[K].Kind in [tkIdentifier, tkNumber]) and
        Result[Length(Result)].IsLetterOrDigit then
        Result := Result + ' ';
      Result := Result + Tokens[K].Text;
    end;
  end;

  // The first token of the expression that ends at AEnd, or AEnd + 1.
  function ExpressionStart(AEnd: Integer): Integer;
  var
    K, Level: Integer;
  begin
    K := AEnd;
    Result := AEnd + 1;
    while K >= 0 do
    begin
      if Tokens[K].IsSymbol(')') or Tokens[K].IsSymbol(']') or Tokens[K].IsSymbol('>') then
      begin
        Level := 0;
        while K >= 0 do
        begin
          if Tokens[K].IsSymbol(')') or Tokens[K].IsSymbol(']') or Tokens[K].IsSymbol('>') then
            Inc(Level)
          else if Tokens[K].IsSymbol('(') or Tokens[K].IsSymbol('[') or Tokens[K].IsSymbol('<') then
            Dec(Level);
          if Level = 0 then
            Break;
          Dec(K);
        end;
        if K < 0 then
          Break;
        Result := K;
        Dec(K);
        Continue;
      end;
      if Tokens[K].IsSymbol('^') then
      begin
        Result := K;
        Dec(K);
        Continue;
      end;
      if (Tokens[K].Kind in [tkString]) or (Tokens[K].Kind = tkIdentifier) and
        ((Tokens[K].Keyword in [kwNone, kwString, kwOut]) or (K > 0) and Tokens[K - 1].IsSymbol('.')) then
      begin
        Result := K;
        if (K > 0) and Tokens[K - 1].IsSymbol('.') then
        begin
          Dec(K, 2);
          Continue;
        end;
        if (K > 0) and (Tokens[K - 1].Keyword = kwInherited) then
          Result := K - 1;
      end;
      Break;
    end;
  end;

begin
  Result := Default(TTypingContext);
  Tokens := TList<TToken>.Create;
  Lexer := TLexer.Create(AText, 0);
  try
    repeat
      Token := Lexer.Next;
      if (Token.Kind = tkEof) or (Token.Line > ALine) or (Token.Line = ALine) and (Token.Col >= ACol) then
        Break;
      if not (Token.Kind in [tkComment, tkDirective]) then
        Tokens.Add(Token);
    until False;
    Last := Tokens.Count - 1;
    if Last < 0 then
      Exit;
    // The word being typed.
    if (Tokens[Last].Kind = tkIdentifier) and (Tokens[Last].EndLine = ALine) and
      (Tokens[Last].Col + Length(Tokens[Last].Text) >= ACol) then
    begin
      Result.Prefix := Copy(Tokens[Last].Text, 1, ACol - Tokens[Last].Col);
      Dec(Last);
    end;
    if (Last >= 0) and Tokens[Last].IsSymbol('.') then
    begin
      Result.AfterDot := True;
      Start := ExpressionStart(Last - 1);
      Result.Qualifier := Joined(Start, Last - 1);
    end;
    // An unfinished "uses" clause.
    for I := Last downto 0 do
    begin
      if Tokens[I].Keyword = kwUses then
      begin
        Result.InUses := True;
        Break;
      end;
      if Tokens[I].IsSymbol(';') or (Tokens[I].Keyword in [kwBegin, kwType, kwVar, kwConst, kwImplementation]) then
        Break;
    end;
    // The innermost call that is still open.
    Depth := 0;
    for I := Tokens.Count - 1 downto 0 do
    begin
      if Tokens[I].IsSymbol(')') or Tokens[I].IsSymbol(']') then
        Inc(Depth)
      else if Tokens[I].IsSymbol('[') then
        Dec(Depth)
      else if Tokens[I].IsSymbol('(') then
      begin
        if Depth = 0 then
        begin
          Start := ExpressionStart(I - 1);
          if Start <= I - 1 then
            Result.Callee := Joined(Start, I - 1);
          Break;
        end;
        Dec(Depth);
      end
      else if Tokens[I].IsSymbol(',') and (Depth = 0) then
        Inc(Result.Argument)
      else if Tokens[I].IsSymbol(';') or (Tokens[I].Keyword in [kwBegin, kwEnd]) then
        Break;
    end;
  finally
    Lexer.Free;
    Tokens.Free;
  end;
end;

// Puts a name after a "." so that the unfinished statement parses.
function WithPlaceholder(const AText: string; ALine, ACol: Integer): string;
var
  Lines: TStringList;
begin
  Lines := TStringList.Create;
  try
    Lines.Text := AText;
    while Lines.Count < ALine do
      Lines.Add('');
    var Line := Lines[ALine - 1];
    while Length(Line) < ACol - 1 do
      Line := Line + ' ';
    Insert('BadgerCursor', Line, ACol);
    Lines[ALine - 1] := Line;
    Result := Lines.Text;
  finally
    Lines.Free;
  end;
end;

function TFeatures.Completions(const AFile: string; ALine, ACol: Integer): TArray<TCompletionItem>;
var
  Text, Name: string;
  Typed: TTypingContext;
  Model: TUnitModel;
  Resolver: TResolver;
  Context: TContext;
  List: TList<TCompletionItem>;
  Types: TList<TSymbol>;          // the declaring types, the nearest one first

  procedure Add(const AName, AKind, ADetail: string; AGroup: Integer);
  var
    Item: TCompletionItem;
  begin
    if (AName = '') or (Typed.Prefix <> '') and not ContainsText(AName, Typed.Prefix) then
      Exit;
    Item.Name := AName;
    Item.Kind := AKind;
    Item.Detail := ADetail;
    Item.Documentation := '';
    Item.SortGroup := AGroup;
    List.Add(Item);
  end;

  procedure AddSymbol(ASymbol: TSymbol);
  var
    Group, Level: Integer;
    Parent: TSymbol;
  begin
    Parent := ASymbol.Parent;
    if (ASymbol.Kind = skLocal) or (ASymbol.Kind = skParam) then
      Group := 0
    // What every object has comes behind the members of the type itself.
    else if (Parent <> nil) and Parent.IsType and SameText(Parent.Name, 'TObject') then
      Group := 3
    else if (Parent <> nil) and Parent.IsType then
      Group := 1
    else if ASymbol.Owner = Context.Model then
      Group := 2
    else
      Group := 3;
    Level := 0;
    if (Group = 1) and (Parent <> nil) then
    begin
      // Members arrive along the inheritance chain, so a type seen later is further up.
      Level := Types.IndexOf(Parent);
      if Level < 0 then
        Level := Types.Add(Parent);
    end;
    Add(ASymbol.Name, KindNames[ASymbol.Kind], ASymbol.Signature, Group * 100 + Level);
  end;

begin
  if IsFormFile(AFile) then
    Exit(nil);
  Result := nil;
  Text := FWorkspace.TextOf(AFile);
  Typed := Typing(Text, ALine, ACol);
  Model := nil;
  List := TList<TCompletionItem>.Create;
  Types := TList<TSymbol>.Create;
  Resolver := NewResolver;
  try
    if Typed.InUses then
    begin
      for Name in FWorkspace.UnitNames do
      begin
        var Wanted := Typed.Prefix;
        if Typed.Qualifier <> '' then
          Wanted := Typed.Qualifier + '.' + Typed.Prefix;
        if (Wanted = '') or ContainsText(Name, Wanted) then
          List.Add(Default(TCompletionItem));
        if (Wanted = '') or ContainsText(Name, Wanted) then
        begin
          var Item := List.Last;
          Item.Name := Name;
          Item.Kind := 'unit';
          List[List.Count - 1] := Item;
        end;
      end;
      Exit(List.ToArray);
    end;
    if Typed.AfterDot then
      Model := FWorkspace.ParseText(AFile, WithPlaceholder(Text, ALine, ACol - Length(Typed.Prefix)))
    else
      Model := FWorkspace.ParseText(AFile, Text);
    Context := Resolver.ContextAt(Model, ALine, ACol);
    if Typed.AfterDot then
    begin
      var Expression := ParseExpressionText(Typed.Qualifier);
      try
        var Value: TVal := nil;
        if Expression <> nil then
          Value := Resolver.TypeOfExpression(Context, Expression.Root);
        // A unit name in front of the dot.
        if (Value = nil) and (FWorkspace.FileOfUnit(Typed.Qualifier) <> '') then
        begin
          var Used := FWorkspace.ModelOfUnit(Typed.Qualifier);
          if Used <> nil then
            for var Symbol in Used.Interface_.Items do
              AddSymbol(Symbol);
        end
        else
          for var Symbol in Resolver.Members(Context, Value) do
            AddSymbol(Symbol);
      finally
        Expression.Free;
      end;
    end
    else
    begin
      for var Symbol in Resolver.Visible(Context) do
        AddSymbol(Symbol);
      for Name in Keywords do
        Add(Name, 'keyword', '', 400);
    end;
    List.Sort(TComparer<TCompletionItem>.Construct(
      function(const ALeft, ARight: TCompletionItem): Integer
      begin
        // Names that start with the typed text come first.
        Result := Ord(not StartsText(Typed.Prefix, ALeft.Name)) - Ord(not StartsText(Typed.Prefix, ARight.Name));
        if Result = 0 then
          Result := ALeft.SortGroup - ARight.SortGroup;
        if Result = 0 then
          Result := CompareText(ALeft.Name, ARight.Name);
      end));
    Result := List.ToArray;
  finally
    Resolver.Free;
    Model.Free;
    Types.Free;
    List.Free;
  end;
end;

function TFeatures.SignatureHelp(const AFile: string; ALine, ACol: Integer; out AHelp: TSignatureHelp): Boolean;
var
  Text: string;
  Typed: TTypingContext;
  Model: TUnitModel;
  Resolver: TResolver;
  Context: TContext;
  Symbol, Overload_, Member: TSymbol;
  Expression: TParseResult;
  Parameters: TArray<string>;
begin
  if IsFormFile(AFile) then
    Exit(False);
  Result := False;
  AHelp := Default(TSignatureHelp);
  Text := FWorkspace.TextOf(AFile);
  Typed := Typing(Text, ALine, ACol);
  if Typed.Callee = '' then
    Exit;
  Expression := ParseExpressionText(Typed.Callee);
  if Expression = nil then
    Exit;
  Model := nil;
  Resolver := NewResolver;
  try
    Model := FWorkspace.ParseText(AFile, Text);
    Context := Resolver.ContextAt(Model, ALine, ACol);
    Symbol := Resolver.SymbolOfExpression(Context, Expression.Root);
    if Symbol = nil then
      Exit;
    AHelp.ActiveParameter := Typed.Argument;
    AHelp.ActiveSignature := -1;
    for Overload_ in Resolver.Overloads(Symbol) do
    begin
      Parameters := nil;
      if Overload_.Members <> nil then
        for Member in Overload_.Members do
          if Member.Kind = skParam then
            Parameters := Parameters + [Member.Signature];
      AHelp.Signatures := AHelp.Signatures + [Overload_.Signature];
      AHelp.Parameters := AHelp.Parameters + [Parameters];
      // The first overload that still has room for the argument being typed.
      if (AHelp.ActiveSignature < 0) and (Length(Parameters) > Typed.Argument) then
        AHelp.ActiveSignature := High(AHelp.Signatures);
    end;
    if AHelp.ActiveSignature < 0 then
      AHelp.ActiveSignature := 0;
    Result := AHelp.Signatures <> nil;
  finally
    Resolver.Free;
    Model.Free;
    Expression.Free;
  end;
end;

{ Outline and search }

function TFeatures.Outline(const AFile: string): TArray<TOutlineItem>;
var
  Model: TUnitModel;
  List: TList<TOutlineItem>;

  procedure Add(ASymbol: TSymbol; ADepth: Integer);
  var
    Item: TOutlineItem;
    Member: TSymbol;
  begin
    if ASymbol.Name = '' then
      Exit;
    Item.Info := Info(ASymbol);
    Item.Depth := ADepth;
    List.Add(Item);
    if ASymbol.IsType and (ASymbol.Members <> nil) then
      for Member in ASymbol.Members do
        if Member.Kind <> skTypeParam then
          Add(Member, ADepth + 1);
  end;

var
  Symbol: TSymbol;
begin
  if IsFormFile(AFile) then
    Exit(nil);
  Result := nil;
  Model := FWorkspace.ModelOfFile(AFile);
  if Model = nil then
    Exit;
  List := TList<TOutlineItem>.Create;
  try
    for Symbol in Model.Interface_.Items do
      if Symbol.Kind <> skEnumValue then
        Add(Symbol, 0);
    for Symbol in Model.Implementation_.Items do
      if Symbol.Kind <> skEnumValue then
        Add(Symbol, 0);
    Result := List.ToArray;
  finally
    List.Free;
  end;
end;

// "tsm" matches "TSymbolModel" by its capitals.
function Matches(const AName, AQuery: string): Integer;
var
  Initials: string;
  C: Char;
begin
  if SameText(AName, AQuery) then
    Exit(0);
  if StartsText(AQuery, AName) then
    Exit(1);
  if ContainsText(AName, AQuery) then
    Exit(2);
  Initials := '';
  for C in AName do
    if C.IsUpper or C.IsDigit then
      Initials := Initials + C;
  if (Length(AQuery) > 1) and StartsText(AQuery, Initials) then
    Exit(3);
  Result := -1;
end;

function TFeatures.Search(const AQuery: string; ALimit: Integer): TArray<TSymbolInfo>;
var
  Ranked: array[0..3] of TList<TSymbolInfo>;
  Path: string;
  Model: TUnitModel;
  Symbol, Parent: TSymbol;
  I, Rank: Integer;
  Info_: TSymbolInfo;
begin
  Result := nil;
  for I := 0 to 3 do
    Ranked[I] := TList<TSymbolInfo>.Create;
  try
    for Path in FWorkspace.RootFiles do
    begin
      Model := FWorkspace.ModelOfFile(Path);
      if Model = nil then
        Continue;
      for Symbol in Model.Symbols do
      begin
        if (Symbol.Name = '') or (Symbol.Kind in [skParam, skLocal, skTypeParam]) then
          Continue;
        Parent := Symbol.Parent;
        if (Parent <> nil) and Parent.IsRoutine then
          Continue;
        Rank := Matches(Symbol.Name, AQuery);
        if (Rank >= 0) and (Ranked[Rank].Count < ALimit) then
          Ranked[Rank].Add(Info(Symbol));
      end;
    end;
    for I := 0 to 3 do
      for Info_ in Ranked[I] do
        if Length(Result) < ALimit then
          Result := Result + [Info_];
  finally
    for I := 0 to 3 do
      Ranked[I].Free;
  end;
end;

function TFeatures.Lookup(const AName: string): TArray<TSymbolInfo>;
var
  Parts: TArray<string>;
  List: TList<TSymbolInfo>;
  Path: string;
  Model: TUnitModel;
  Symbol, Item: TSymbol;
  I: Integer;
  Fits: Boolean;
begin
  Parts := AName.Split(['.']);
  List := TList<TSymbolInfo>.Create;
  try
    for Path in FWorkspace.RootFiles do
    begin
      if not ContainsText(FWorkspace.TextOf(Path), Parts[High(Parts)]) then
        Continue;
      Model := FWorkspace.ModelOfFile(Path);
      if Model = nil then
        Continue;
      for Symbol in Model.Symbols do
      begin
        if not SameText(Symbol.Name, Parts[High(Parts)]) or (Symbol.Kind in [skParam, skLocal, skTypeParam]) then
          Continue;
        // The qualifiers name the surrounding types, then possibly the unit.
        Item := Symbol.Parent;
        Fits := True;
        for I := High(Parts) - 1 downto 0 do
          if (Item <> nil) and SameText(Item.Name, Parts[I]) then
            Item := Item.Parent
          else
          begin
            Fits := SameText(string.Join('.', Parts, 0, I + 1), Model.Name);
            Break;
          end;
        if Fits then
          List.Add(Info(Symbol));
      end;
    end;
    // A unit name.
    if List.Count = 0 then
    begin
      Model := FWorkspace.ModelOfUnit(AName);
      if Model <> nil then
        List.Add(Info(Model.UnitSymbol));
    end;
    Result := List.ToArray;
  finally
    List.Free;
  end;
end;

end.
