{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// The Model Context Protocol over standard input and output: one JSON message per line.
unit BadgerMemory.Mcp;

interface

// Serves until the input ends.
function RunMcpServer(const ARoot, ADatabase: string; AFpc: Boolean; const APlatform, AConfig,
  AProject: string): Integer;

implementation

uses
  System.StrUtils, System.SysUtils, System.Classes, System.JSON, System.IOUtils, BadgerMemory.Stdio, BadgerMemory.Commands,
  BadgerMemory.Features, BadgerMemory.Tools, BadgerMemory.Store, BadgerMemory.Knowledge;

type
  TToolInfo = record
    Name, Description, Parameters: string;   // "name:type:required:description" separated by "|"
  end;

const
  Tools: array[0..36] of TToolInfo = (
    (Name: 'context'; Description: 'Declaration and implementation of a type, method, routine or unit: only the ' +
     'relevant lines of the sources, with base types and attached notes.';
     Parameters: 'name:string:1:Name, "TFoo", "TFoo.Bar" or a unit name'),
    (Name: 'find'; Description: 'Declarations of the project whose name or signature contains a text.';
     Parameters: 'text:string:1:At least three characters|limit:integer:0:Maximum number of results, 50'),
    (Name: 'references'; Description: 'Every place a declaration is used, resolved by type, not by text search.';
     Parameters: 'name:string:1:Name of the declaration'),
    (Name: 'callers'; Description: 'The routines that call a routine.';
     Parameters: 'name:string:1:Routine, "Name" or "TFoo.Name"'),
    (Name: 'callees'; Description: 'The routines a routine calls.';
     Parameters: 'name:string:1:Routine, "Name" or "TFoo.Name"'),
    (Name: 'impact'; Description: 'What a change affects: users of the name, their users, and derived types.';
     Parameters: 'name:string:1:Name of the declaration|depth:integer:0:Levels of callers, 3'),
    (Name: 'hierarchy'; Description: 'Ancestors and descendants of a class or interface.';
     Parameters: 'name:string:1:Type name'),
    (Name: 'dependencies'; Description: 'Units a unit uses and units that use it.';
     Parameters: 'unit:string:1:Unit name'),
    (Name: 'outline'; Description: 'All declarations of a file or unit with their lines.';
     Parameters: 'file:string:1:File path or unit name'),
    (Name: 'at'; Description: 'What the name at a position stands for.';
     Parameters: 'position:string:1:file:line:column, one based'),
    (Name: 'lint'; Description: 'Syntax errors and Delphi mistakes of a file, a folder or the whole project.';
     Parameters: 'path:string:0:File or folder; empty for the project'),
    (Name: 'missing'; Description: 'Names of a file without a declaration and the units to add to its uses clause.';
     Parameters: 'file:string:1:File path'),
    (Name: 'change_signature'; Description: 'Changes the parameters of a routine, its overrides and every call. ' +
     'Shows the changes; writes them with apply=1.'; Parameters: 'name:string:1:Qualified routine name|' +
     'parameters:string:1:New parameter list|values:string:0:name=expression for new parameters, one per line|' +
     'apply:integer:0:1 writes the files'),
    (Name: 'unused_units'; Description: 'Units of a uses clause from which nothing is taken.';
     Parameters: 'file:string:1:File path|apply:integer:0:1 removes them'),
    (Name: 'complete_code'; Description: 'Writes missing method implementations, property accessors and interface methods of a file or type. Writes only with apply=1.';
     Parameters: 'file:string:1:File path|name:string:0:Type, else all|' +
     'apply:integer:0:1 writes the file'),
    (Name: 'add_member'; Description: 'Adds a member to a class or record, with its implementation. Writes only with apply=1.';
     Parameters: 'file:string:1:File path|name:string:1:Type|text:string:1:Declaration|body:string:0:Statements or var and begin..end|' +
     'apply:integer:0:1 writes the file'),
    (Name: 'replace_routine'; Description: 'Replaces one implementation by name; no need to read the file. Writes only with apply=1.';
     Parameters: 'file:string:1:File path|name:string:1:Type.Method|text:string:1:New code with heading|' +
     'apply:integer:0:1 writes the file'),
    (Name: 'declare_variable'; Description: 'Declares a local variable, with its type taken from the code. Writes only with apply=1.';
     Parameters: 'file:string:1:File path|name:string:1:Variable|text:string:1:Line|type:string:0:Type if it cannot be told|' +
     'apply:integer:0:1 writes the file'),
    (Name: 'extract_method'; Description: 'Turns the statements of some lines into a method. Writes only with apply=1.';
     Parameters: 'file:string:1:File path|name:string:1:from-to|text:string:1:Name of the method|' +
     'apply:integer:0:1 writes the file'),
    (Name: 'remove_empty_methods'; Description: 'Removes methods that do nothing and are not used. Writes only with apply=1.';
     Parameters: 'file:string:1:File path|' +
     'apply:integer:0:1 writes the file'),
    (Name: 'add_forwards'; Description: 'Adds missing forward declarations of classes. Writes only with apply=1.';
     Parameters: 'file:string:1:File path|' +
     'apply:integer:0:1 writes the file'),
    (Name: 'api'; Description: 'What a class or interface offers, inherited members included; no file needs reading.';
     Parameters: 'name:string:1:Type name'),
    (Name: 'changed'; Description: 'Call after editing: errors of the changed files and of the units that use them.';
     Parameters: ''),
    (Name: 'tests'; Description: 'Test units that reach the changed files, or a name, through their uses clauses.';
     Parameters: 'name:string:0:Declaration, else the changed files'),
    (Name: 'add_unit'; Description: 'Adds a unit to the uses clause of a file.';
     Parameters: 'file:string:1:File path|unit:string:1:Unit name|implementation:integer:0:1 adds it to the implementation'),
    (Name: 'patch'; Description: 'Replaces exact texts in a file, keeping encoding and line breaks. Each old text must ' +
     'occur once.'; Parameters: 'file:string:1:File path|edits:string:1:Blocks of "<<<<", old, "====", new, ">>>>"'),
    (Name: 'build_project'; Description: 'Builds a Delphi project in the running IDE, records the errors and names ' +
     'earlier solutions.'; Parameters: 'project:string:1:The .dproj file'),
    (Name: 'test_project'; Description: 'Builds and runs a DUnitX project; totals and failures only.';
     Parameters: 'project:string:1:The .dproj file'),
    (Name: 'note_add'; Description: 'Records a goal, a task, a note, an architecture decision or a project rule. A ' +
     'note about a symbol or file is marked stale when that source changes. A rule with a pattern is checked.';
     Parameters: 'text:string:1:The note|kind:string:0:goal, task, handoff, note, decision or rule|target:string:0:Symbol or ' +
     'file|forbid:string:0:Rule: a line must not match this regular expression|require:string:0:Rule: a file must ' +
     'match this regular expression|files:string:0:Rule: file masks separated by ";"|area:string:0:Rule: forbid ' +
     'looks in comments, code or strings only|protect:string:0:Rule: masks of files that must not be written|' +
     'atdone:integer:0:Rule: 1 for a check before finishing|' +
     'command:string:0:Rule: shell commands matching this are refused|global:integer:0:Rule: 1 for all projects|keepgoing:integer:0:Goal: 1 ' +
     'holds the agent while it is open'),
    (Name: 'done'; Description: 'Finishes a goal or a task.'; Parameters: 'id:integer:1:Number of the entry'),
    (Name: 'status'; Description: 'Goals, open tasks, rules and decisions of the project.'; Parameters: ''),
    (Name: 'check_rules'; Description: 'What breaks the rules of the project.';
     Parameters: 'file:string:0:File path, all sources without it'),
    (Name: 'notes'; Description: 'Recorded notes, decisions and rules, with stale ones marked.';
     Parameters: 'target:string:0:Symbol or file|kind:string:0:note, decision or rule'),
    (Name: 'note_remove'; Description: 'Removes a note.'; Parameters: 'id:integer:1:Number of the note'),
    (Name: 'error_history'; Description: 'Earlier compiler errors and how they were solved.';
     Parameters: 'filter:string:0:Code such as E2003, or a part of the message or file'),
    (Name: 'error_solved'; Description: 'Records the solution of a compiler error.';
     Parameters: 'solution:string:1:What solved it|id:integer:0:Number of the entry|code:string:0:Error code for a ' +
     'new entry|message:string:0:Message of a new entry|file:string:0:File of a new entry'),
    (Name: 'error_import'; Description: 'Records the errors of a build output and marks vanished ones as fixed.';
     Parameters: 'log:string:1:Text of the compiler output')
  );

function ToolSchema(const ATool: TToolInfo): TJSONObject;
var
  Schema, Properties, Item: TJSONObject;
  Required: TJSONArray;
  Parameter: string;
  Parts: TArray<string>;
begin
  Result := TJSONObject.Create;
  Result.AddPair('name', ATool.Name);
  Result.AddPair('description', ATool.Description);
  Schema := TJSONObject.Create;
  Schema.AddPair('type', 'object');
  Properties := TJSONObject.Create;
  Required := TJSONArray.Create;
  for Parameter in ATool.Parameters.Split(['|']) do
  begin
    Parts := Parameter.Split([':'], 4);
    Item := TJSONObject.Create;
    Item.AddPair('type', Parts[1]);
    Item.AddPair('description', Parts[3]);
    Properties.AddPair(Parts[0], Item);
    if Parts[2] = '1' then
      Required.Add(Parts[0]);
  end;
  Schema.AddPair('properties', Properties);
  Schema.AddPair('required', Required);
  Result.AddPair('inputSchema', Schema);
end;

function CallTool(ASession: TSession; const AName: string; AArguments: TJSONObject): string;
var
  Found: Boolean;
  Added, Fixed: Integer;
  Kind: string;
  Id: Int64;

  function Arg(const AKey: string): string;
  begin
    Result := JsonString(AArguments, AKey);
  end;

begin
  Result := '';
  Found := True;
  if AName = 'context' then
    Found := ASession.Context(Arg('name'), Result)
  else if AName = 'find' then
    Found := ASession.Find(Arg('text'), JsonInt(AArguments, 'limit', 50), Result)
  else if AName = 'references' then
    Found := ASession.References(Arg('name'), Result)
  else if AName = 'callers' then
    Found := ASession.Callers(Arg('name'), Result)
  else if AName = 'callees' then
    Found := ASession.Callees(Arg('name'), Result)
  else if AName = 'impact' then
    Found := ASession.Impact(Arg('name'), JsonInt(AArguments, 'depth', 3), Result)
  else if AName = 'hierarchy' then
    Found := ASession.Hierarchy(Arg('name'), Result)
  else if AName = 'dependencies' then
    Found := ASession.Dependencies(Arg('unit'), Result)
  else if AName = 'outline' then
    Found := ASession.Outline(Arg('file'), Result)
  else if AName = 'at' then
    Found := ASession.At(Arg('position'), Result)
  else if AName = 'lint' then
    Found := ASession.Lint(Arg('path'), Result)
  else if AName = 'missing' then
    Found := ASession.Missing(Arg('file'), Result)
  else if AName = 'change_signature' then
  begin
    var Values := TStringList.Create;
    try
      Values.Text := Arg('values');
      Found := ASession.Signature(Arg('name'), Arg('parameters'), Values, JsonInt(AArguments, 'apply', 0) = 1, Result);
    finally
      Values.Free;
    end;
  end
  else if AName = 'unused_units' then
    Found := ASession.Unused(Arg('file'), JsonInt(AArguments, 'apply', 0) = 1, Result)
  else if MatchText(AName, ['complete_code', 'add_member', 'replace_routine', 'declare_variable', 'extract_method',
    'remove_empty_methods', 'add_forwards']) then
  begin
    var Action := AName.Split(['_'])[0];
    if AName = 'remove_empty_methods' then
      Action := 'empty'
    else if AName = 'add_forwards' then
      Action := 'forward';
    var Option := Arg('type');
    if AName = 'add_member' then
      Option := Arg('body');
    Found := ASession.Generate(Action, Arg('file'), Arg('name'), Arg('text'), Option,
      JsonInt(AArguments, 'apply', 0) = 1, Result);
  end
  else if AName = 'tests' then
    Found := ASession.Tests(Arg('name'), Result)
  else if AName = 'add_unit' then
    Found := ASession.AddUnit(Arg('file'), Arg('unit'), JsonInt(AArguments, 'implementation', 0) = 1, Result)
  else if AName = 'patch' then
    PatchFile(ASession.FullPath(Arg('file')), Arg('edits'), Result)
  else if AName = 'build_project' then
    ASession.Build(Arg('project'), '', '', 0, Result)
  else if AName = 'test_project' then
    TestProject(ASession.FullPath(Arg('project')), '', '', 0, Result)
  else if AName = 'api' then
    Found := ASession.Api(Arg('name'), Result)
  else if AName = 'changed' then
    Found := ASession.Changed(Result)
  else if AName = 'note_add' then
  begin
    Kind := Arg('kind');
    if Kind = '' then
      Kind := 'note';
    var Number: Int64;
    if Kind = 'goal' then
      Number := ASession.Store.AddGoal(Arg('text'), JsonInt(AArguments, 'keepgoing') = 1)
    else if Kind = 'rule' then
    begin
      var Spec := Default(TRuleSpec);
      Spec.Forbid := Arg('forbid');
      Spec.Require := Arg('require');
      Spec.Files := Arg('files');
      Spec.Area := Arg('area');
      Spec.Protect := Arg('protect');
      Spec.AtDone := JsonInt(AArguments, 'atdone') = 1;
      Spec.Command := Arg('command');
      if JsonInt(AArguments, 'global') = 1 then
      begin
        var Store := OpenGlobal(True);
        try
          Number := Store.AddRule(Arg('text'), Spec);
        finally
          Store.Free;
        end;
      end
      else
        Number := ASession.Store.AddRule(Arg('text'), Spec);
    end
    else
      Number := ASession.Store.AddNote(Kind, Arg('target'), Arg('text'));
    Result := 'recorded as #' + IntToStr(Number);
  end
  else if AName = 'done' then
  begin
    Found := ASession.Store.Finish(JsonInt(AArguments, 'id'));
    Result := 'done';
  end
  else if AName = 'status' then
    Found := ASession.Status(Result)
  else if AName = 'check_rules' then
    Found := ASession.Check(Arg('file'), Result)
  else if AName = 'notes' then
    Found := ASession.Notes(Arg('target'), Arg('kind'), Result)
  else if AName = 'note_remove' then
  begin
    Found := ASession.Store.RemoveNote(JsonInt(AArguments, 'id'));
    Result := 'removed';
  end
  else if AName = 'error_history' then
    Found := ASession.History(Arg('filter'), Result)
  else if AName = 'error_solved' then
  begin
    Id := JsonInt(AArguments, 'id');
    if Id = 0 then
      Id := ASession.Store.AddError(Arg('code'), Arg('message'), Arg('file'), 0, '');
    Found := ASession.Store.SolveError(Id, Arg('solution'));
    Result := 'recorded as #' + IntToStr(Id);
  end
  else if AName = 'error_import' then
  begin
    ASession.Store.ImportLog(Arg('log'), Added, Fixed);
    Result := Format('%d new errors, %d marked as fixed', [Added, Fixed]);
  end
  else
    raise EArgumentException.Create('unknown tool: ' + AName);
  if not Found then
    Result := 'nothing found';
end;

function RunMcpServer(const ARoot, ADatabase: string; AFpc: Boolean; const APlatform, AConfig,
  AProject: string): Integer;
var
  Stdio: TStdio;
  Session: TSession;
  Line, Method: string;
  Value: TJSONValue;
  Message, Params, Reply, Answer, Error: TJSONObject;
  Id: TJSONValue;

  procedure Send(AReply: TJSONObject);
  begin
    Stdio.WriteLine(AReply.ToJSON);
  end;

begin
  Stdio := TStdio.Create;
  Session := nil;
  try
    while Stdio.ReadLine(Line) do
    begin
      if Line.Trim = '' then
        Continue;
      Value := TJSONObject.ParseJSONValue(Line);
      try
        if not (Value is TJSONObject) then
          Continue;
        Message := TJSONObject(Value);
        Method := JsonString(Message, 'method');
        Id := Message.GetValue('id');
        // Notifications and responses need no answer.
        if (Id = nil) or (Method = '') then
          Continue;
        Params := JsonObject(Message, 'params');
        Reply := TJSONObject.Create;
        try
          Reply.AddPair('jsonrpc', '2.0');
          Reply.AddPair('id', Id.Clone as TJSONValue);
          if Method = 'initialize' then
          begin
            Answer := TJSONObject.Create;
            Answer.AddPair('protocolVersion', JsonString(Params, 'protocolVersion', '2025-06-18'));
            var Capabilities := TJSONObject.Create;
            Capabilities.AddPair('tools', TJSONObject.Create);
            Answer.AddPair('capabilities', Capabilities);
            var Info := TJSONObject.Create;
            Info.AddPair('name', 'BadgerMemory');
            Info.AddPair('version', '1.0');
            Answer.AddPair('serverInfo', Info);
            Reply.AddPair('result', Answer);
          end
          else if Method = 'ping' then
            Reply.AddPair('result', TJSONObject.Create)
          else if Method = 'tools/list' then
          begin
            var List := TJSONArray.Create;
            for var Tool in Tools do
              List.AddElement(ToolSchema(Tool));
            Answer := TJSONObject.Create;
            Answer.AddPair('tools', List);
            Reply.AddPair('result', Answer);
          end
          else if Method = 'tools/call' then
          begin
            var Text := '';
            var Failed := False;
            try
              if Session = nil then
                Session := TSession.Create(ARoot, ADatabase, AFpc, APlatform, AConfig, AProject);
              // New and deleted files; changed ones are read again when they are needed.
              Session.Workspace.Refresh;
              Text := CallTool(Session, JsonString(Params, 'name'), JsonObject(Params, 'arguments'));
              Session.Workspace.Collect;
            except
              on E: Exception do
              begin
                Text := E.Message;
                Failed := True;
              end;
            end;
            var Content := TJSONArray.Create;
            var Block := TJSONObject.Create;
            Block.AddPair('type', 'text');
            Block.AddPair('text', Text);
            Content.AddElement(Block);
            Answer := TJSONObject.Create;
            Answer.AddPair('content', Content);
            Answer.AddPair('isError', TJSONBool.Create(Failed));
            Reply.AddPair('result', Answer);
          end
          else
          begin
            Error := TJSONObject.Create;
            Error.AddPair('code', TJSONNumber.Create(-32601));
            Error.AddPair('message', 'method not found: ' + Method);
            Reply.AddPair('error', Error);
          end;
          Send(Reply);
        finally
          Reply.Free;
        end;
      finally
        Value.Free;
      end;
    end;
    Result := 0;
  finally
    Session.Free;
    Stdio.Free;
  end;
end;

end.
