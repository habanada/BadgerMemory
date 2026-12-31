{
  SPDX-FileCopyrightText: 2026 Selahattin Erkoc
  SPDX-License-Identifier: MIT
}
// Byte streams on standard input and output, shared by the two servers, and small JSON helpers.
unit BadgerMemory.Stdio;

interface

uses
  System.SysUtils, System.Classes, System.JSON;

type
  TStdio = class
  private
    FInput: THandleStream;
    FOutput: THandleStream;
    FBuffer: TBytes;
    FUsed, FPosition: Integer;
    function ReadByte(out AByte: Byte): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    // One line without its end; False at the end of the input.
    function ReadLine(out ALine: string): Boolean;
    // Exactly ACount bytes as UTF-8 text.
    function ReadText(ACount: Integer; out AText: string): Boolean;
    procedure Write(const ABytes: TBytes);
    procedure WriteLine(const AText: string);
  end;

function JsonString(AObject: TJSONObject; const AName: string; const ADefault: string = ''): string;
function JsonInt(AObject: TJSONObject; const AName: string; ADefault: Integer = 0): Integer;
function JsonBool(AObject: TJSONObject; const AName: string; ADefault: Boolean = False): Boolean;
function JsonObject(AObject: TJSONObject; const AName: string): TJSONObject;
function JsonArray(AObject: TJSONObject; const AName: string): TJSONArray;

implementation

uses
  Winapi.Windows;

constructor TStdio.Create;
begin
  inherited Create;
  FInput := THandleStream.Create(GetStdHandle(STD_INPUT_HANDLE));
  FOutput := THandleStream.Create(GetStdHandle(STD_OUTPUT_HANDLE));
  SetLength(FBuffer, 65536);
end;

destructor TStdio.Destroy;
begin
  FInput.Free;
  FOutput.Free;
  inherited;
end;

function TStdio.ReadByte(out AByte: Byte): Boolean;
var
  Count: Integer;
begin
  if FPosition >= FUsed then
  begin
    Count := FInput.Read(FBuffer[0], Length(FBuffer));
    if Count <= 0 then
      Exit(False);
    FUsed := Count;
    FPosition := 0;
  end;
  AByte := FBuffer[FPosition];
  Inc(FPosition);
  Result := True;
end;

function TStdio.ReadLine(out ALine: string): Boolean;
var
  Bytes: TBytesStream;
  Value: Byte;
begin
  Bytes := TBytesStream.Create;
  try
    Result := False;
    while ReadByte(Value) do
    begin
      Result := True;
      if Value = 10 then
        Break;
      if Value <> 13 then
        Bytes.Write(Value, 1);
    end;
    ALine := TEncoding.UTF8.GetString(Bytes.Bytes, 0, Bytes.Size);
  finally
    Bytes.Free;
  end;
end;

function TStdio.ReadText(ACount: Integer; out AText: string): Boolean;
var
  Bytes: TBytes;
  I: Integer;
begin
  SetLength(Bytes, ACount);
  for I := 0 to ACount - 1 do
    if not ReadByte(Bytes[I]) then
      Exit(False);
  AText := TEncoding.UTF8.GetString(Bytes);
  Result := True;
end;

procedure TStdio.Write(const ABytes: TBytes);
begin
  if Length(ABytes) > 0 then
    FOutput.WriteBuffer(ABytes[0], Length(ABytes));
end;

procedure TStdio.WriteLine(const AText: string);
begin
  Write(TEncoding.UTF8.GetBytes(AText + #10));
end;

function JsonString(AObject: TJSONObject; const AName, ADefault: string): string;
var
  Value: TJSONValue;
begin
  Result := ADefault;
  if AObject = nil then
    Exit;
  Value := AObject.GetValue(AName);
  if (Value is TJSONString) or (Value is TJSONNumber) then
    Result := Value.Value;
end;

function JsonInt(AObject: TJSONObject; const AName: string; ADefault: Integer): Integer;
begin
  Result := StrToIntDef(JsonString(AObject, AName), ADefault);
end;

function JsonBool(AObject: TJSONObject; const AName: string; ADefault: Boolean): Boolean;
var
  Value: TJSONValue;
begin
  Result := ADefault;
  if AObject = nil then
    Exit;
  Value := AObject.GetValue(AName);
  if Value is TJSONBool then
    Result := TJSONBool(Value).AsBoolean;
end;

function JsonObject(AObject: TJSONObject; const AName: string): TJSONObject;
var
  Value: TJSONValue;
begin
  Result := nil;
  if AObject = nil then
    Exit;
  Value := AObject.GetValue(AName);
  if Value is TJSONObject then
    Result := TJSONObject(Value);
end;

function JsonArray(AObject: TJSONObject; const AName: string): TJSONArray;
var
  Value: TJSONValue;
begin
  Result := nil;
  if AObject = nil then
    Exit;
  Value := AObject.GetValue(AName);
  if Value is TJSONArray then
    Result := TJSONArray(Value);
end;

end.
