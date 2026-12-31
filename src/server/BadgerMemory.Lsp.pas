{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// The Language Server Protocol over standard input and output.
unit BadgerMemory.Lsp;

interface

// Serves until the client sends "exit" or closes the input. Returns the exit code.
function RunLanguageServer: Integer;

implementation

uses
  System.SysUtils, System.Classes, System.JSON, System.IOUtils, System.Generics.Collections, System.NetEncoding, System.StrUtils,
  BadgerMemory.Stdio, BadgerMemory.Workspace, BadgerMemory.Features, BadgerMemory.Lint, BadgerMemory.Model,
  BadgerMemory.Resolver, BadgerMemory.Ast, BadgerMemory.Dfm, BadgerMemory.Refactor, BadgerMemory.Generate, BadgerMemory.Imports;

const
  TokenTypes: array[0..12] of string = ('namespace', 'type', 'class', 'interface', 'struct', 'enum', 'enumMember',
    'typeParameter', 'parameter', 'variable', 'property', 'function', 'method');

type
  ERequestError = class(Exception)
  public
    Code: Integer;
    constructor CreateCode(ACode: Integer; const AMessage: string);
  end;

  TLanguageServer = class
  private
    FStdio: TStdio;
    FWorkspace: TWorkspace;
    FFeatures: TFeatures;
    FImports: TImports;
    FOpen: TDictionary<string, string>;    // lower case path -> uri of the client
    FFolders: TArray<string>;              // workspace folders, the first one holds the project
    FOptions: TJSONObject;                 // initialization options of the client
    FShutdown: Boolean;
    FExit: Boolean;
    procedure Send(AMessage: TJSONObject);
    procedure Notify(const AMethod: string; AParams: TJSONObject);
    procedure Handle(const AText: string);
    function Request(const AMethod: string; AParams: TJSONObject): TJSONValue;
    procedure Notification(const AMethod: string; AParams: TJSONObject);
    function Initialize(AParams: TJSONObject): TJSONValue;
    procedure NeedWorkspace(const AFile: string);
    // Reads the project settings again and keeps the texts of the open files.
    procedure BuildWorkspace;
    // ARules also checks the rules, which takes a walk over the file.
    procedure Publish(const AFile: string; ARules: Boolean = True);
    // Analyses the other open files that use the unit again; their errors depend on it.
    procedure PublishUsers(const AFile: string);
    function Uri(const AFile: string): string;
    function Range(ALine, ACol, ALength: Integer): TJSONObject;
    function Location(const ALocation: TLocation): TJSONObject;
    function Position(AParams: TJSONObject; out AFile: string; out ALine, ACol: Integer): Boolean;
    function ItemOf(const AInfo: TSymbolInfo): TJSONObject;
    function InfoOfItem(AParams: TJSONObject; out AInfo: TSymbolInfo): Boolean;
    function Hover(AParams: TJSONObject): TJSONValue;
    function Definition(AParams: TJSONObject; const AKind: string): TJSONValue;
    function References(AParams: TJSONObject): TJSONValue;
    function Highlights(AParams: TJSONObject): TJSONValue;
    function Completion(AParams: TJSONObject): TJSONValue;
    function Signatures(AParams: TJSONObject): TJSONValue;
    function DocumentSymbols(AParams: TJSONObject): TJSONValue;
    function WorkspaceSymbols(AParams: TJSONObject): TJSONValue;
    function Rename(AParams: TJSONObject): TJSONValue;
    function CodeActions(AParams: TJSONObject): TJSONValue;
    function PrepareRename(AParams: TJSONObject): TJSONValue;
    function Folding(AParams: TJSONObject): TJSONValue;
    function SemanticTokens(AParams: TJSONObject): TJSONValue;
    function Hierarchy(AParams: TJSONObject): TJSONValue;
    function Calls(AParams: TJSONObject; AIncoming: Boolean): TJSONValue;
    function Types(AParams: TJSONObject; ASupertypes: Boolean): TJSONValue;
  public
    constructor Create;
    destructor Destroy; override;
    function Run: Integer;
  end;

constructor ERequestError.CreateCode(ACode: Integer; const AMessage: string);
begin
  inherited Create(AMessage);
  Code := ACode;
end;

function PathOfUri(const AUri: string): string;
begin
  Result := AUri;
  if not Result.StartsWith('file://', True) then
    Exit;
  Result := Result.Substring(7);
  // "+" stands for itself in a file name.
  Result := TNetEncoding.URL.Decode(Result.Replace('+', '%2B'));
  if (Length(Result) > 2) and (Result[1] = '/') and (Result[3] = ':') then
    Result := Result.Substring(1);
  Result := Result.Replace('/', PathDelim);
  // Another host: a UNC path.
  if (Length(Result) > 1) and (Result[2] <> ':') and not Result.StartsWith(PathDelim) then
    Result := '\\' + Result;
  if (Length(Result) > 1) and (Result[2] = ':') then
    Result[1] := UpCase(Result[1]);
end;

function UriOfPath(const APath: string): string;
var
  Bytes: TBytes;
  Value: Byte;
  Path: string;
begin
  Path := APath.Replace('\', '/');
  Result := '';
  Bytes := TEncoding.UTF8.GetBytes(Path);
  for Value in Bytes do
    if CharInSet(Char(Value), ['a'..'z', 'A'..'Z', '0'..'9', '/', '-', '_', '.', '~', ':']) then
      Result := Result + Char(Value)
    else
      Result := Result + '%' + IntToHex(Value, 2);
  if Path.StartsWith('//') then
    Result := 'file:' + Result
  else
    Result := 'file:///' + Result;
end;

{ TLanguageServer }

constructor TLanguageServer.Create;
begin
  inherited Create;
  FStdio := TStdio.Create;
  FOpen := TDictionary<string, string>.Create;
end;

destructor TLanguageServer.Destroy;
begin
  FImports.Free;
  FFeatures.Free;
  FWorkspace.Free;
  FOptions.Free;
  FOpen.Free;
  FStdio.Free;
  inherited;
end;

procedure TLanguageServer.Send(AMessage: TJSONObject);
var
  Body: TBytes;
begin
  try
    Body := TEncoding.UTF8.GetBytes(AMessage.ToJSON);
    FStdio.Write(TEncoding.ASCII.GetBytes(Format('Content-Length: %d'#13#10#13#10, [Length(Body)])));
    FStdio.Write(Body);
  finally
    AMessage.Free;
  end;
end;

procedure TLanguageServer.Notify(const AMethod: string; AParams: TJSONObject);
var
  Message: TJSONObject;
begin
  Message := TJSONObject.Create;
  Message.AddPair('jsonrpc', '2.0');
  Message.AddPair('method', AMethod);
  Message.AddPair('params', AParams);
  Send(Message);
end;

function TLanguageServer.Run: Integer;
var
  Line, Body: string;
  Size: Integer;
begin
  Size := -1;
  while not FExit and FStdio.ReadLine(Line) do
  begin
    if Line <> '' then
    begin
      if Line.StartsWith('Content-Length:', True) then
        Size := StrToIntDef(Line.Substring(15).Trim, -1);
      Continue;
    end;
    if Size < 0 then
      Continue;
    if not FStdio.ReadText(Size, Body) then
      Break;
    Size := -1;
    Handle(Body);
  end;
  if FShutdown then
    Result := 0
  else
    Result := 1;
end;

procedure TLanguageServer.Handle(const AText: string);
var
  Value: TJSONValue;
  Message, Params, Reply, Error: TJSONObject;
  Id: TJSONValue;
  Method: string;
begin
  Value := TJSONObject.ParseJSONValue(AText);
  try
    if not (Value is TJSONObject) then
      Exit;
    Message := TJSONObject(Value);
    Method := JsonString(Message, 'method');
    if Method = '' then
      Exit;
    Params := JsonObject(Message, 'params');
    Id := Message.GetValue('id');
    if Id = nil then
    begin
      try
        Notification(Method, Params);
      except
        on E: Exception do
          Writeln(ErrOutput, Method, ': ', E.ClassName, ' ', E.Message);
      end;
      Exit;
    end;
    Reply := TJSONObject.Create;
    Reply.AddPair('jsonrpc', '2.0');
    Reply.AddPair('id', Id.Clone as TJSONValue);
    try
      var Answer := Request(Method, Params);
      if Answer = nil then
        Answer := TJSONNull.Create;
      Reply.AddPair('result', Answer);
    except
      on E: Exception do
      begin
        Error := TJSONObject.Create;
        if E is ERequestError then
          Error.AddPair('code', TJSONNumber.Create(ERequestError(E).Code))
        else
          Error.AddPair('code', TJSONNumber.Create(-32603));
        Error.AddPair('message', E.Message);
        Reply.AddPair('error', Error);
      end;
    end;
    Send(Reply);
    if FWorkspace <> nil then
      FWorkspace.Collect;
  finally
    Value.Free;
  end;
end;

function TLanguageServer.Request(const AMethod: string; AParams: TJSONObject): TJSONValue;
begin
  if AMethod = 'initialize' then
    Exit(Initialize(AParams));
  if AMethod = 'shutdown' then
  begin
    FShutdown := True;
    Exit(nil);
  end;
  if FWorkspace = nil then
    NeedWorkspace(PathOfUri(JsonString(JsonObject(AParams, 'textDocument'), 'uri')));
  // A form file knows its names, but it is no Pascal source.
  if IsFormFile(PathOfUri(JsonString(JsonObject(AParams, 'textDocument'), 'uri'))) and
    MatchText(AMethod, ['textDocument/completion', 'textDocument/signatureHelp', 'textDocument/documentSymbol',
    'textDocument/foldingRange', 'textDocument/semanticTokens/full', 'textDocument/codeAction']) then
    Exit(TJSONNull.Create);
  if AMethod = 'textDocument/hover' then
    Result := Hover(AParams)
  else if AMethod = 'textDocument/definition' then
    Result := Definition(AParams, 'definition')
  else if AMethod = 'textDocument/declaration' then
    Result := Definition(AParams, 'declaration')
  else if AMethod = 'textDocument/implementation' then
    Result := Definition(AParams, 'implementation')
  else if AMethod = 'textDocument/typeDefinition' then
    Result := Definition(AParams, 'type')
  else if AMethod = 'textDocument/references' then
    Result := References(AParams)
  else if AMethod = 'textDocument/documentHighlight' then
    Result := Highlights(AParams)
  else if AMethod = 'textDocument/completion' then
    Result := Completion(AParams)
  else if AMethod = 'textDocument/signatureHelp' then
    Result := Signatures(AParams)
  else if AMethod = 'textDocument/documentSymbol' then
    Result := DocumentSymbols(AParams)
  else if AMethod = 'workspace/symbol' then
    Result := WorkspaceSymbols(AParams)
  else if AMethod = 'textDocument/codeAction' then
    Result := CodeActions(AParams)
  else if AMethod = 'textDocument/rename' then
    Result := Rename(AParams)
  else if AMethod = 'textDocument/prepareRename' then
    Result := PrepareRename(AParams)
  else if AMethod = 'textDocument/foldingRange' then
    Result := Folding(AParams)
  else if AMethod = 'textDocument/semanticTokens/full' then
    Result := SemanticTokens(AParams)
  else if (AMethod = 'textDocument/prepareCallHierarchy') or (AMethod = 'textDocument/prepareTypeHierarchy') then
    Result := Hierarchy(AParams)
  else if AMethod = 'callHierarchy/incomingCalls' then
    Result := Calls(AParams, True)
  else if AMethod = 'callHierarchy/outgoingCalls' then
    Result := Calls(AParams, False)
  else if AMethod = 'typeHierarchy/supertypes' then
    Result := Types(AParams, True)
  else if AMethod = 'typeHierarchy/subtypes' then
    Result := Types(AParams, False)
  else
    raise ERequestError.CreateCode(-32601, 'method not found: ' + AMethod);
end;

function TLanguageServer.Initialize(AParams: TJSONObject): TJSONValue;
var
  Root, Name: string;
  Folders: TJSONArray;
  Capabilities, Sync, Provider, Legend, Answer, Info: TJSONObject;
  Kinds: TJSONArray;

  function Strings(const AValues: array of string): TJSONArray;
  var
    Item: string;
  begin
    Result := TJSONArray.Create;
    for Item in AValues do
      Result.Add(Item);
  end;

begin
  Root := '';
  Folders := JsonArray(AParams, 'workspaceFolders');
  if (Folders <> nil) and (Folders.Count > 0) then
    Root := PathOfUri(JsonString(Folders.Items[0] as TJSONObject, 'uri'));
  if Root = '' then
    Root := PathOfUri(JsonString(AParams, 'rootUri'));
  if Root = '' then
    Root := JsonString(AParams, 'rootPath');
  FreeAndNil(FOptions);
  if JsonObject(AParams, 'initializationOptions') <> nil then
    FOptions := JsonObject(AParams, 'initializationOptions').Clone as TJSONObject;
  if (Root <> '') and TDirectory.Exists(Root) then
  begin
    FFolders := [Root];
    if Folders <> nil then
      for var I := 1 to Folders.Count - 1 do
        FFolders := FFolders + [PathOfUri(JsonString(Folders.Items[I] as TJSONObject, 'uri'))];
    BuildWorkspace;
  end;

  Capabilities := TJSONObject.Create;
  Sync := TJSONObject.Create;
  Sync.AddPair('openClose', TJSONBool.Create(True));
  Sync.AddPair('change', TJSONNumber.Create(1));
  Sync.AddPair('save', TJSONBool.Create(True));
  Capabilities.AddPair('textDocumentSync', Sync);
  Capabilities.AddPair('positionEncoding', 'utf-16');
  for Name in ['hoverProvider', 'definitionProvider', 'declarationProvider', 'implementationProvider',
    'typeDefinitionProvider', 'referencesProvider', 'documentHighlightProvider', 'documentSymbolProvider',
    'workspaceSymbolProvider', 'codeActionProvider', 'foldingRangeProvider', 'callHierarchyProvider', 'typeHierarchyProvider'] do
    Capabilities.AddPair(Name, TJSONBool.Create(True));
  Provider := TJSONObject.Create;
  Provider.AddPair('triggerCharacters', Strings(['.']));
  Capabilities.AddPair('completionProvider', Provider);
  Provider := TJSONObject.Create;
  Provider.AddPair('triggerCharacters', Strings(['(', ',']));
  Capabilities.AddPair('signatureHelpProvider', Provider);
  Provider := TJSONObject.Create;
  Provider.AddPair('prepareProvider', TJSONBool.Create(True));
  Capabilities.AddPair('renameProvider', Provider);
  Provider := TJSONObject.Create;
  Legend := TJSONObject.Create;
  Legend.AddPair('tokenTypes', Strings(TokenTypes));
  Kinds := Strings(['declaration', 'readonly', 'deprecated']);
  Legend.AddPair('tokenModifiers', Kinds);
  Provider.AddPair('legend', Legend);
  Provider.AddPair('full', TJSONBool.Create(True));
  Capabilities.AddPair('semanticTokensProvider', Provider);

  Answer := TJSONObject.Create;
  Answer.AddPair('capabilities', Capabilities);
  Info := TJSONObject.Create;
  Info.AddPair('name', 'BadgerMemory');
  Info.AddPair('version', '1.0');
  Answer.AddPair('serverInfo', Info);
  Result := Answer;
end;

procedure TLanguageServer.BuildWorkspace;
var
  Settings: TWorkspaceSettings;
  Texts: TDictionary<string, string>;
  Pair: TPair<string, string>;
  I: Integer;
begin
  Settings := TWorkspaceSettings.ForFolder(FFolders[0], JsonBool(FOptions, 'fpc'), JsonString(FOptions, 'platform'),
    JsonString(FOptions, 'configuration'), JsonString(FOptions, 'project'));
  for I := 1 to High(FFolders) do
    Settings.Roots := Settings.Roots + [FFolders[I]];
  if JsonArray(FOptions, 'defines') <> nil then
    for var Item in JsonArray(FOptions, 'defines') do
      Settings.Defines := Settings.Defines + [Item.Value];
  if JsonArray(FOptions, 'libraryPaths') <> nil then
    for var Item in JsonArray(FOptions, 'libraryPaths') do
      Settings.Libraries := Settings.Libraries + [Item.Value];
  if JsonString(FOptions, 'dcuTool') <> '' then
    Settings.DcuTool := JsonString(FOptions, 'dcuTool');
  Texts := TDictionary<string, string>.Create;
  try
    if FWorkspace <> nil then
      for Pair in FOpen do
        Texts.Add(PathOfUri(Pair.Value), FWorkspace.TextOf(PathOfUri(Pair.Value)));
    FreeAndNil(FImports);
    FreeAndNil(FFeatures);
    FreeAndNil(FWorkspace);
    FWorkspace := TWorkspace.Create(Settings);
    FFeatures := TFeatures.Create(FWorkspace);
  FImports := TImports.Create(FWorkspace);
    for Pair in Texts do
      FWorkspace.SetOverlay(Pair.Key, Pair.Value);
    Writeln(ErrOutput, Format('project settings: %s %s, %d project files, defines %s', [Settings.Platform,
      Settings.Config, Length(Settings.Projects), string.Join(';', Settings.Defines)]));
  finally
    Texts.Free;
  end;
end;

// A client without a workspace folder: the folder of the first file is the project.
procedure TLanguageServer.NeedWorkspace(const AFile: string);
begin
  if FWorkspace <> nil then
    Exit;
  if AFile = '' then
    raise ERequestError.CreateCode(-32002, 'no workspace');
  FFolders := [ExtractFileDir(AFile)];
  BuildWorkspace;
end;

procedure TLanguageServer.Publish(const AFile: string; ARules: Boolean);
var
  Params, Item: TJSONObject;
  List: TJSONArray;
  Finding: TFinding;
  Address: string;
begin
  if not FOpen.TryGetValue(LowerCase(AFile), Address) then
    Exit;
  List := TJSONArray.Create;
  try
    for Finding in LintFile(FWorkspace, AFile, ARules) do
      if SameText(Finding.FileName, AFile) then
      begin
        Item := TJSONObject.Create;
        Item.AddPair('range', Range(Finding.Line, Finding.Col, Finding.Len));
        Item.AddPair('severity', TJSONNumber.Create(Ord(Finding.Severity) + 1));
        Item.AddPair('code', Finding.Rule);
        Item.AddPair('source', 'badger');
        Item.AddPair('message', Finding.Message);
        List.AddElement(Item);
      end;
  except
    on E: Exception do
      Writeln(ErrOutput, 'diagnostics: ', E.Message);
  end;
  Params := TJSONObject.Create;
  Params.AddPair('uri', Address);
  Params.AddPair('diagnostics', List);
  Notify('textDocument/publishDiagnostics', Params);
end;

procedure TLanguageServer.PublishUsers(const AFile: string);
begin
  if not MatchText(ExtractFileExt(AFile), ['.pas', '.pp', '.inc']) then
    Exit;
  var Name := ChangeFileExt(ExtractFileName(AFile), '');
  for var Address in FOpen.Values.ToArray do
  begin
    var Other := PathOfUri(Address);
    if SameText(Other, AFile) or IsFormFile(Other) then
      Continue;
    var Model := FWorkspace.ModelOfFile(Other);
    if (Model <> nil) and (SameText(ExtractFileExt(AFile), '.inc') or
      MatchText(Name, Model.UsesInterface + Model.UsesImplementation)) then
      Publish(Other);
  end;
end;

procedure TLanguageServer.Notification(const AMethod: string; AParams: TJSONObject);
var
  Document: TJSONObject;
  Address, Path: string;
  Changes: TJSONArray;
begin
  if AMethod = 'exit' then
  begin
    FExit := True;
    Exit;
  end;
  Document := JsonObject(AParams, 'textDocument');
  Address := JsonString(Document, 'uri');
  Path := PathOfUri(Address);
  if AMethod = 'textDocument/didOpen' then
  begin
    NeedWorkspace(Path);
    FOpen.AddOrSetValue(LowerCase(Path), Address);
    FWorkspace.SetOverlay(Path, JsonString(Document, 'text'));
    Publish(Path);
  end
  else if FWorkspace = nil then
    Exit
  else if AMethod = 'textDocument/didChange' then
  begin
    Changes := JsonArray(AParams, 'contentChanges');
    if (Changes <> nil) and (Changes.Count > 0) then
      FWorkspace.SetOverlay(Path, JsonString(Changes.Items[Changes.Count - 1] as TJSONObject, 'text'));
    Publish(Path, False);
    PublishUsers(Path);
    // The findings of a form are also shown at its unit.
    if IsFormFile(Path) then
      Publish(UnitFileOfForm(Path));
  end
  else if AMethod = 'textDocument/didSave' then
    Publish(Path)
  else if AMethod = 'textDocument/didClose' then
  begin
    FOpen.Remove(LowerCase(Path));
    FWorkspace.RemoveOverlay(Path);
    PublishUsers(Path);
  end
  else if AMethod = 'workspace/didChangeWatchedFiles' then
  begin
    Changes := JsonArray(AParams, 'changes');
    var Projects := False;
    if Changes <> nil then
      for var Item in Changes do
      begin
        var Changed := PathOfUri(JsonString(Item as TJSONObject, 'uri'));
        if MatchText(ExtractFileExt(Changed), ['.dproj', '.optset', '.lpi', '.lpk']) then
          Projects := True
        else if not FOpen.ContainsKey(LowerCase(Changed)) then
        begin
          FWorkspace.Invalidate(Changed);
          if IsFormFile(Changed) then
            Publish(UnitFileOfForm(Changed));
        end;
      end;
    if Projects and (FFolders <> nil) then
    begin
      BuildWorkspace;
      for var Other in FOpen.Values.ToArray do
        Publish(PathOfUri(Other));
    end;
  end;
  FWorkspace.Collect;
end;

function TLanguageServer.Uri(const AFile: string): string;
begin
  if not FOpen.TryGetValue(LowerCase(AFile), Result) then
    Result := UriOfPath(AFile);
end;

// Positions of the protocol are zero based, the ones here are one based.
function TLanguageServer.Range(ALine, ACol, ALength: Integer): TJSONObject;

  function Point(APointLine, APointCol: Integer): TJSONObject;
  begin
    if APointLine < 1 then
      APointLine := 1;
    if APointCol < 1 then
      APointCol := 1;
    Result := TJSONObject.Create;
    Result.AddPair('line', TJSONNumber.Create(APointLine - 1));
    Result.AddPair('character', TJSONNumber.Create(APointCol - 1));
  end;

begin
  Result := TJSONObject.Create;
  Result.AddPair('start', Point(ALine, ACol));
  Result.AddPair('end', Point(ALine, ACol + ALength));
end;

function TLanguageServer.Location(const ALocation: TLocation): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.AddPair('uri', Uri(ALocation.FileName));
  Result.AddPair('range', Range(ALocation.Line, ALocation.Col, ALocation.Len));
end;

function TLanguageServer.Position(AParams: TJSONObject; out AFile: string; out ALine, ACol: Integer): Boolean;
var
  Point: TJSONObject;
begin
  AFile := PathOfUri(JsonString(JsonObject(AParams, 'textDocument'), 'uri'));
  Point := JsonObject(AParams, 'position');
  ALine := JsonInt(Point, 'line', -1) + 1;
  ACol := JsonInt(Point, 'character', -1) + 1;
  Result := (AFile <> '') and (ALine > 0) and (ACol > 0);
end;

function TLanguageServer.Hover(AParams: TJSONObject): TJSONValue;
var
  Path, Text: string;
  Line, Col: Integer;
  Info: TSymbolInfo;
  Contents, Answer: TJSONObject;
begin
  Result := nil;
  if not Position(AParams, Path, Line, Col) or not FFeatures.SymbolAt(Path, Line, Col, Info) then
    Exit;
  Text := '```delphi' + #10 + Info.Signature + #10 + '```' + #10 + Info.Kind;
  if Info.Qualified <> Info.Name then
    Text := Text + ' `' + Info.Qualified + '`';
  if Info.Kind <> 'unit' then
    Text := Text + ' in `' + Info.UnitName + '`';
  if Info.Documentation <> '' then
    Text := Text + #10#10 + Info.Documentation;
  Contents := TJSONObject.Create;
  Contents.AddPair('kind', 'markdown');
  Contents.AddPair('value', Text);
  Answer := TJSONObject.Create;
  Answer.AddPair('contents', Contents);
  Result := Answer;
end;

function TLanguageServer.Definition(AParams: TJSONObject; const AKind: string): TJSONValue;
var
  Path: string;
  Line, Col: Integer;
  Info, Item: TSymbolInfo;
  List: TJSONArray;
  Target: TLocation;
begin
  Result := nil;
  if not Position(AParams, Path, Line, Col) then
    Exit;
  if AKind = 'implementation' then
  begin
    List := TJSONArray.Create;
    for Item in FFeatures.Implementations(Path, Line, Col) do
      if Item.Implementation_.FileName <> '' then
        List.AddElement(Location(Item.Implementation_))
      else
        List.AddElement(Location(Item.Declaration));
    Exit(List);
  end;
  if AKind = 'type' then
  begin
    if FFeatures.TypeAt(Path, Line, Col, Info) then
      Result := Location(Info.Declaration);
    Exit;
  end;
  if not FFeatures.SymbolAt(Path, Line, Col, Info) then
    Exit;
  Target := Info.Declaration;
  // Definition goes to the body; from the body it goes back to the declaration.
  if (AKind = 'definition') and (Info.Implementation_.FileName <> '') and
    not (SameText(Info.Implementation_.FileName, Path) and (Info.Implementation_.Line = Line)) then
    Target := Info.Implementation_;
  if Target.FileName <> '' then
    Result := Location(Target);
end;

function TLanguageServer.References(AParams: TJSONObject): TJSONValue;
var
  Path: string;
  Line, Col: Integer;
  Item: TReference;
  List: TJSONArray;
begin
  List := TJSONArray.Create;
  if Position(AParams, Path, Line, Col) then
    for Item in FFeatures.References(Path, Line, Col, JsonBool(JsonObject(AParams, 'context'), 'includeDeclaration',
      True)) do
      List.AddElement(Location(Item.Location));
  Result := List;
end;

function TLanguageServer.Highlights(AParams: TJSONObject): TJSONValue;
var
  Path: string;
  Line, Col: Integer;
  Item: TReference;
  List: TJSONArray;
  Entry: TJSONObject;
begin
  List := TJSONArray.Create;
  if Position(AParams, Path, Line, Col) then
    for Item in FFeatures.Highlights(Path, Line, Col) do
      if SameText(Item.Location.FileName, Path) then
      begin
        Entry := TJSONObject.Create;
        Entry.AddPair('range', Range(Item.Location.Line, Item.Location.Col, Item.Location.Len));
        Entry.AddPair('kind', TJSONNumber.Create(2 + Ord(Item.IsWrite)));
        List.AddElement(Entry);
      end;
  Result := List;
end;

function CompletionKind(const AKind: string): Integer;
begin
  if AKind = 'method' then
    Result := 2
  else if (AKind = 'routine') or (AKind = 'operator') or (AKind = 'destructor') then
    Result := 3
  else if AKind = 'constructor' then
    Result := 4
  else if AKind = 'field' then
    Result := 5
  else if (AKind = 'var') or (AKind = 'local') or (AKind = 'parameter') then
    Result := 6
  else if (AKind = 'class') or (AKind = 'object') or (AKind = 'helper') then
    Result := 7
  else if AKind = 'interface' then
    Result := 8
  else if AKind = 'unit' then
    Result := 9
  else if AKind = 'property' then
    Result := 10
  else if AKind = 'enum' then
    Result := 13
  else if AKind = 'keyword' then
    Result := 14
  else if AKind = 'enum value' then
    Result := 20
  else if AKind = 'const' then
    Result := 21
  else if AKind = 'record' then
    Result := 22
  else if AKind = 'type parameter' then
    Result := 25
  else
    Result := 1;
end;

function TLanguageServer.Completion(AParams: TJSONObject): TJSONValue;
const
  Limit = 500;
var
  Path: string;
  Line, Col, Count: Integer;
  Items: TArray<TCompletionItem>;
  Item: TCompletionItem;
  List: TJSONArray;
  Entry, Answer: TJSONObject;
begin
  List := TJSONArray.Create;
  Count := 0;
  if Position(AParams, Path, Line, Col) then
  begin
    Items := FFeatures.Completions(Path, Line, Col);
    for Item in Items do
    begin
      if Count >= Limit then
        Break;
      Entry := TJSONObject.Create;
      Entry.AddPair('label', Item.Name);
      Entry.AddPair('kind', TJSONNumber.Create(CompletionKind(Item.Kind)));
      if Item.Detail <> '' then
        Entry.AddPair('detail', Item.Detail);
      Entry.AddPair('sortText', Format('%.5d', [Count]));
      List.AddElement(Entry);
      Inc(Count);
    end;
  end;
  Answer := TJSONObject.Create;
  Answer.AddPair('isIncomplete', TJSONBool.Create(Count >= Limit));
  Answer.AddPair('items', List);
  Result := Answer;
end;

function TLanguageServer.Signatures(AParams: TJSONObject): TJSONValue;
var
  Path: string;
  Line, Col, I: Integer;
  Help: TSignatureHelp;
  List, Parameters: TJSONArray;
  Entry, Answer, Parameter: TJSONObject;
  Text: string;
begin
  Result := nil;
  if not Position(AParams, Path, Line, Col) or not FFeatures.SignatureHelp(Path, Line, Col, Help) then
    Exit;
  List := TJSONArray.Create;
  for I := 0 to High(Help.Signatures) do
  begin
    Entry := TJSONObject.Create;
    Entry.AddPair('label', Help.Signatures[I]);
    Parameters := TJSONArray.Create;
    for Text in Help.Parameters[I] do
    begin
      Parameter := TJSONObject.Create;
      Parameter.AddPair('label', Text);
      Parameters.AddElement(Parameter);
    end;
    Entry.AddPair('parameters', Parameters);
    List.AddElement(Entry);
  end;
  Answer := TJSONObject.Create;
  Answer.AddPair('signatures', List);
  Answer.AddPair('activeSignature', TJSONNumber.Create(Help.ActiveSignature));
  Answer.AddPair('activeParameter', TJSONNumber.Create(Help.ActiveParameter));
  Result := Answer;
end;

function SymbolKindNumber(const AKind: string): Integer;
begin
  if (AKind = 'class') or (AKind = 'object') or (AKind = 'helper') then
    Result := 5
  else if AKind = 'method' then
    Result := 6
  else if AKind = 'property' then
    Result := 7
  else if AKind = 'field' then
    Result := 8
  else if AKind = 'constructor' then
    Result := 9
  else if AKind = 'enum' then
    Result := 10
  else if AKind = 'interface' then
    Result := 11
  else if (AKind = 'routine') or (AKind = 'destructor') or (AKind = 'operator') then
    Result := 12
  else if AKind = 'var' then
    Result := 13
  else if AKind = 'const' then
    Result := 14
  else if AKind = 'enum value' then
    Result := 22
  else if AKind = 'record' then
    Result := 23
  else if AKind = 'unit' then
    Result := 2
  else
    Result := 26;
end;

function TLanguageServer.DocumentSymbols(AParams: TJSONObject): TJSONValue;
var
  Path: string;
  Items: TArray<TOutlineItem>;
  Lists: TList<TJSONArray>;
  Root, Children: TJSONArray;
  Entry: TJSONObject;
  I, EndLine: Integer;
  Info: TSymbolInfo;
begin
  Path := PathOfUri(JsonString(JsonObject(AParams, 'textDocument'), 'uri'));
  Root := TJSONArray.Create;
  Lists := TList<TJSONArray>.Create;
  try
    Items := FFeatures.Outline(Path);
    Lists.Add(Root);
    for I := 0 to High(Items) do
    begin
      Info := Items[I].Info;
      if not SameText(Info.Declaration.FileName, Path) then
        Continue;
      Entry := TJSONObject.Create;
      Entry.AddPair('name', Info.Name);
      Entry.AddPair('detail', Info.Signature);
      Entry.AddPair('kind', TJSONNumber.Create(SymbolKindNumber(Info.Kind)));
      EndLine := Info.Declaration.EndLine;
      if EndLine < Info.Declaration.Line then
        EndLine := Info.Declaration.Line;
      var Whole := Range(Info.Declaration.Line, 1, 0);
      Whole.RemovePair('end').Free;
      var Finish := TJSONObject.Create;
      Finish.AddPair('line', TJSONNumber.Create(EndLine));
      Finish.AddPair('character', TJSONNumber.Create(0));
      Whole.AddPair('end', Finish);
      Entry.AddPair('range', Whole);
      Entry.AddPair('selectionRange', Range(Info.Declaration.Line, Info.Declaration.Col, Info.Declaration.Len));
      while Lists.Count > Items[I].Depth + 1 do
        Lists.Delete(Lists.Count - 1);
      Lists.Last.AddElement(Entry);
      if (I < High(Items)) and (Items[I + 1].Depth > Items[I].Depth) then
      begin
        Children := TJSONArray.Create;
        Entry.AddPair('children', Children);
        Lists.Add(Children);
      end;
    end;
  finally
    Lists.Free;
  end;
  Result := Root;
end;

function TLanguageServer.WorkspaceSymbols(AParams: TJSONObject): TJSONValue;
var
  Info: TSymbolInfo;
  List: TJSONArray;
  Entry: TJSONObject;
  Query: string;
begin
  List := TJSONArray.Create;
  Query := JsonString(AParams, 'query');
  if Query <> '' then
    for Info in FFeatures.Search(Query, 200) do
    begin
      Entry := TJSONObject.Create;
      Entry.AddPair('name', Info.Name);
      Entry.AddPair('kind', TJSONNumber.Create(SymbolKindNumber(Info.Kind)));
      Entry.AddPair('containerName', Info.UnitName);
      Entry.AddPair('location', Location(Info.Declaration));
      List.AddElement(Entry);
    end;
  Result := List;
end;

function TLanguageServer.PrepareRename(AParams: TJSONObject): TJSONValue;
var
  Path: string;
  Line, Col, Start: Integer;
  Info: TSymbolInfo;
  Lines: TStringList;
  Text: string;
begin
  Result := nil;
  if not Position(AParams, Path, Line, Col) or not FFeatures.SymbolAt(Path, Line, Col, Info) then
    Exit;
  Lines := TStringList.Create;
  try
    Lines.Text := FWorkspace.TextOf(Path);
    if Line > Lines.Count then
      Exit;
    Text := Lines[Line - 1];
    Start := Col;
    while (Start > 1) and (Start - 1 <= Length(Text)) and (CharInSet(Text[Start - 1], ['A'..'Z', 'a'..'z', '0'..'9',
      '_']) or (Ord(Text[Start - 1]) > 127)) do
      Dec(Start);
    Result := Range(Line, Start, Length(Info.Name));
  finally
    Lines.Free;
  end;
end;

// A position of a range; lines and columns are one based here.
function Place(ALine, ACol: Integer): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.AddPair('line', TJSONNumber.Create(ALine - 1));
  Result.AddPair('character', TJSONNumber.Create(ACol - 1));
end;

// Quick fixes: the units that declare an unknown name in the range.
function TLanguageServer.CodeActions(AParams: TJSONObject): TJSONValue;

var
  List: TJSONArray;
begin
  List := TJSONArray.Create;
  Result := List;
  var Address := JsonString(JsonObject(AParams, 'textDocument'), 'uri');
  var Path := PathOfUri(Address);
  var Wanted := JsonObject(AParams, 'range');
  var From := JsonObject(Wanted, 'start');
  var Upto := JsonObject(Wanted, 'end');
  var FirstLine := JsonInt(From, 'line', 0) + 1;
  var FirstCol := JsonInt(From, 'character', 0) + 1;
  var LastLine := JsonInt(Upto, 'line', 0) + 1;
  var LastCol := JsonInt(Upto, 'character', 0) + 1;
  // Code that can be written from what is there: a variable, implementations, a method of the selection.
  var Offer :=
    procedure(const ATitle, AKind: string; const AChanges: TArray<TChange>)
    begin
      if AChanges = nil then
        Exit;
      var Edits := TJSONArray.Create;
      for var Item in AChanges do
      begin
        var Span := TJSONObject.Create;
        Span.AddPair('start', Place(Item.Line, Item.Col));
        Span.AddPair('end', Place(Item.EndLine, Item.EndCol));
        var Edit := TJSONObject.Create;
        Edit.AddPair('range', Span);
        Edit.AddPair('newText', Item.NewText);
        Edits.AddElement(Edit);
      end;
      var Changes := TJSONObject.Create;
      Changes.AddPair(Address, Edits);
      var Work := TJSONObject.Create;
      Work.AddPair('changes', Changes);
      var Action := TJSONObject.Create;
      Action.AddPair('title', ATitle);
      Action.AddPair('kind', AKind);
      Action.AddPair('edit', Work);
      List.AddElement(Action);
    end;
  var Missing := FImports.Unresolved(Path);
  try
    var Added: TArray<string>;
    var Changes := CompleteCode(FWorkspace, Path, '', Added);
    if Changes <> nil then
      Offer('Write missing implementations: ' + string.Join(', ', Added), 'refactor.rewrite', Changes);
  except
    on EArgumentException do ;
  end;
  if LastLine > FirstLine then
    try
      var Last := LastLine;
      if LastCol = 1 then
        Dec(Last);
      Offer('Extract method', 'refactor.extract', ExtractMethod(FWorkspace, Path, FirstLine, Last, 'ExtractedMethod'));
    except
      on EArgumentException do ;
    end;
  var Offered := '';
  for var Item in Missing do
  begin
    if (Item.Line < FirstLine) or (Item.Line > LastLine) or
      (Item.Line = FirstLine) and (Item.Col + Item.Len < FirstCol) or
      (Item.Line = LastLine) and (Item.Col > LastCol) then
      Continue;
    if not Item.Member then
      try
        Offer(Format('Declare variable %s', [Item.Name]), 'quickfix',
          DeclareVariable(FWorkspace, Path, Item.Name, '', Item.Line));
      except
        on EArgumentException do ;
      end;
    for var UnitName in FImports.UnitsFor(Path, Item) do
    begin
      if Offered.Contains('|' + UnitName + '|') then
        Continue;
      Offered := Offered + '|' + UnitName + '|';
      var Edits := TJSONArray.Create;
      for var Change in FImports.Edits(Path, UnitName, Item.InInterface) do
      begin
        var Span := TJSONObject.Create;
        Span.AddPair('start', Place(Change.Line, Change.Col));
        Span.AddPair('end', Place(Change.EndLine, Change.EndCol));
        var Edit := TJSONObject.Create;
        Edit.AddPair('range', Span);
        Edit.AddPair('newText', Change.NewText);
        Edits.AddElement(Edit);
      end;
      var Changes := TJSONObject.Create;
      Changes.AddPair(Address, Edits);
      var Work := TJSONObject.Create;
      Work.AddPair('changes', Changes);
      var Action := TJSONObject.Create;
      Action.AddPair('title', Format('Add %s to uses (%s)', [UnitName, Item.Name]));
      Action.AddPair('kind', 'quickfix');
      Action.AddPair('edit', Work);
      List.AddElement(Action);
    end;
  end;
end;

function TLanguageServer.Rename(AParams: TJSONObject): TJSONValue;
var
  Path, NewName: string;
  Line, Col: Integer;
  Changes, Answer, Edit: TJSONObject;
  Item: TLocation;
  List: TJSONArray;
  Address: string;
begin
  if not Position(AParams, Path, Line, Col) then
    Exit(nil);
  NewName := JsonString(AParams, 'newName');
  Changes := TJSONObject.Create;
  try
    for Item in FFeatures.Rename(Path, Line, Col, NewName) do
    begin
      Address := Uri(Item.FileName);
      List := JsonArray(Changes, Address);
      if List = nil then
      begin
        List := TJSONArray.Create;
        Changes.AddPair(Address, List);
      end;
      Edit := TJSONObject.Create;
      Edit.AddPair('range', Range(Item.Line, Item.Col, Item.Len));
      Edit.AddPair('newText', NewName);
      List.AddElement(Edit);
    end;
  except
    on E: EArgumentException do
    begin
      Changes.Free;
      raise ERequestError.CreateCode(-32803, E.Message);
    end;
  end;
  Answer := TJSONObject.Create;
  Answer.AddPair('changes', Changes);
  Result := Answer;
end;

function TLanguageServer.Folding(AParams: TJSONObject): TJSONValue;
var
  Path: string;
  Model: TUnitModel;
  List: TJSONArray;
  Seen: TDictionary<Integer, Boolean>;

  procedure Visit(ANode: TNode);
  var
    I: Integer;
    Entry: TJSONObject;
  begin
    if (ANode.Kind in [nkInterfaceSection, nkImplementationSection, nkUses, nkTypeDecl, nkClassType, nkRecordType,
      nkRoutine, nkBlock, nkCase, nkTry, nkAsmBlock, nkAnonymousMethod]) and (ANode.FileIndex = 0) and
      (ANode.EndLine > ANode.StartLine) and not Seen.ContainsKey(ANode.StartLine) then
    begin
      Seen.Add(ANode.StartLine, True);
      Entry := TJSONObject.Create;
      Entry.AddPair('startLine', TJSONNumber.Create(ANode.StartLine - 1));
      Entry.AddPair('endLine', TJSONNumber.Create(ANode.EndLine - 1));
      List.AddElement(Entry);
    end;
    for I := 0 to ANode.Count - 1 do
      Visit(ANode[I]);
  end;

begin
  Path := PathOfUri(JsonString(JsonObject(AParams, 'textDocument'), 'uri'));
  List := TJSONArray.Create;
  Seen := TDictionary<Integer, Boolean>.Create;
  try
    Model := FWorkspace.ModelWithTree(Path);
    if Model <> nil then
      Visit(Model.Parsed.Root);
  finally
    Seen.Free;
  end;
  Result := List;
end;

function TokenType(AKind: TSymbolKind): Integer;
begin
  case AKind of
    skUnit:
      Result := 0;
    skType, skBuiltin:
      Result := 1;
    skClass, skObject, skHelper:
      Result := 2;
    skInterface:
      Result := 3;
    skRecord:
      Result := 4;
    skEnum:
      Result := 5;
    skEnumValue:
      Result := 6;
    skTypeParam:
      Result := 7;
    skParam:
      Result := 8;
    skField, skProperty:
      Result := 10;
    skRoutine, skOperator:
      Result := 11;
    skMethod, skConstructor, skDestructor:
      Result := 12;
  else
    Result := 9;
  end;
end;

function TLanguageServer.SemanticTokens(AParams: TJSONObject): TJSONValue;
var
  Path: string;
  Items: TList<TOccurrence>;
  Tokens: TDictionary<Int64, TArray<Integer>>;
  Keys: TArray<Int64>;
  Data: TJSONArray;
  Answer: TJSONObject;
  Key: Int64;
  Line, Col, LastLine, LastCol: Integer;
  Values: TArray<Integer>;
begin
  Path := PathOfUri(JsonString(JsonObject(AParams, 'textDocument'), 'uri'));
  Data := TJSONArray.Create;
  Items := FFeatures.Occurrences(Path);
  if Items <> nil then
  begin
    Tokens := TDictionary<Int64, TArray<Integer>>.Create;
    try
      for var Item in Items do
      begin
        if (Item.FileIndex <> 0) or (Item.Len <= 0) or SameText(Item.Symbol.Name, 'Self') then
          Continue;
        var Modifiers := Ord(Item.IsDeclaration);
        if Item.Symbol.Kind in [skConst, skEnumValue] then
          Modifiers := Modifiers or 2;
        if sfDeprecated in Item.Symbol.Flags then
          Modifiers := Modifiers or 4;
        Tokens.AddOrSetValue(Int64(Item.Line) * 100000 + Item.Col,
          [Item.Len, TokenType(Item.Symbol.Kind), Modifiers]);
      end;
      Keys := Tokens.Keys.ToArray;
      TArray.Sort<Int64>(Keys);
      LastLine := 0;
      LastCol := 0;
      // Each token is given relative to the one before.
      for Key in Keys do
      begin
        Line := Key div 100000 - 1;
        Col := Key mod 100000 - 1;
        Values := Tokens[Key];
        Data.Add(Line - LastLine);
        if Line = LastLine then
          Data.Add(Col - LastCol)
        else
          Data.Add(Col);
        Data.Add(Values[0]);
        Data.Add(Values[1]);
        Data.Add(Values[2]);
        LastLine := Line;
        LastCol := Col;
      end;
    finally
      Tokens.Free;
    end;
  end;
  Answer := TJSONObject.Create;
  Answer.AddPair('data', Data);
  Result := Answer;
end;

// An item of the call or type hierarchy; "data" carries what is needed to find the symbol again.
function TLanguageServer.ItemOf(const AInfo: TSymbolInfo): TJSONObject;
var
  Data: TJSONObject;
  Target: TLocation;
begin
  Result := TJSONObject.Create;
  Result.AddPair('name', AInfo.Qualified);
  Result.AddPair('kind', TJSONNumber.Create(SymbolKindNumber(AInfo.Kind)));
  Result.AddPair('detail', AInfo.UnitName);
  Target := AInfo.Declaration;
  if AInfo.Implementation_.FileName <> '' then
    Target := AInfo.Implementation_;
  Result.AddPair('uri', Uri(Target.FileName));
  Result.AddPair('range', Range(Target.Line, Target.Col, Target.Len));
  Result.AddPair('selectionRange', Range(Target.Line, Target.Col, Target.Len));
  Data := TJSONObject.Create;
  Data.AddPair('uri', Uri(AInfo.Declaration.FileName));
  Data.AddPair('line', TJSONNumber.Create(AInfo.Declaration.Line));
  Data.AddPair('col', TJSONNumber.Create(AInfo.Declaration.Col));
  Result.AddPair('data', Data);
end;

function TLanguageServer.InfoOfItem(AParams: TJSONObject; out AInfo: TSymbolInfo): Boolean;
var
  Data: TJSONObject;
begin
  Data := JsonObject(JsonObject(AParams, 'item'), 'data');
  Result := (Data <> nil) and FFeatures.SymbolAt(PathOfUri(JsonString(Data, 'uri')), JsonInt(Data, 'line'),
    JsonInt(Data, 'col'), AInfo);
end;

function TLanguageServer.Hierarchy(AParams: TJSONObject): TJSONValue;
var
  Path: string;
  Line, Col: Integer;
  Info: TSymbolInfo;
  List: TJSONArray;
begin
  List := TJSONArray.Create;
  if Position(AParams, Path, Line, Col) and FFeatures.SymbolAt(Path, Line, Col, Info) then
    List.AddElement(ItemOf(Info));
  Result := List;
end;

function TLanguageServer.Calls(AParams: TJSONObject; AIncoming: Boolean): TJSONValue;
var
  Info, Other: TSymbolInfo;
  List: TJSONArray;
  Groups: TDictionary<string, TJSONArray>;
  Items: TArray<TReference>;
  Item: TReference;
  Entry: TJSONObject;
  Ranges: TJSONArray;
  Key: string;
begin
  List := TJSONArray.Create;
  Result := List;
  if not InfoOfItem(AParams, Info) then
    Exit;
  if AIncoming then
    Items := FFeatures.Callers(Info)
  else
    Items := FFeatures.Callees(Info);
  Groups := TDictionary<string, TJSONArray>.Create;
  try
    for Item in Items do
    begin
      Key := Item.Container + '|' + Item.ContainerLocation.FileName;
      if not Groups.TryGetValue(Key, Ranges) then
      begin
        if not FFeatures.SymbolAt(Item.ContainerLocation.FileName, Item.ContainerLocation.Line,
          Item.ContainerLocation.Col, Other) then
        begin
          Other := Default(TSymbolInfo);
          Other.Qualified := Item.Container;
          Other.Declaration := Item.ContainerLocation;
        end;
        Entry := TJSONObject.Create;
        Ranges := TJSONArray.Create;
        if AIncoming then
          Entry.AddPair('from', ItemOf(Other))
        else
          Entry.AddPair('to', ItemOf(Other));
        Entry.AddPair('fromRanges', Ranges);
        List.AddElement(Entry);
        Groups.Add(Key, Ranges);
      end;
      Ranges.AddElement(Range(Item.Location.Line, Item.Location.Col, Item.Location.Len));
    end;
  finally
    Groups.Free;
  end;
end;

function TLanguageServer.Types(AParams: TJSONObject; ASupertypes: Boolean): TJSONValue;
var
  Info, Item: TSymbolInfo;
  List: TJSONArray;
  Items: TArray<TSymbolInfo>;
begin
  List := TJSONArray.Create;
  Result := List;
  if not InfoOfItem(AParams, Info) then
    Exit;
  if ASupertypes then
    Items := FFeatures.Supertypes(Info)
  else
    Items := FFeatures.Subtypes(Info);
  for Item in Items do
    List.AddElement(ItemOf(Item));
end;

function RunLanguageServer: Integer;
var
  Server: TLanguageServer;
begin
  Server := TLanguageServer.Create;
  try
    Result := Server.Run;
  finally
    Server.Free;
  end;
end;

end.
