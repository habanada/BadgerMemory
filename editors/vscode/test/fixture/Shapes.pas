unit Shapes;

interface

uses
  System.SysUtils, System.Generics.Collections;

type
  IShape = interface
    function Area: Double;
  end;

  /// <summary>Base of all shapes.</summary>
  TShape = class(TInterfacedObject, IShape)
  private
    FName: string;
  public
    constructor Create(const AName: string);
    function Area: Double; virtual; abstract;
    function Describe(APrecision: Integer = 2): string;
    property Name: string read FName;
  end;

  TCircle = class(TShape)
  private
    FRadius: Double;
  public
    constructor Create(ARadius: Double);
    function Area: Double; override;
  end;

  TSquare = class(TShape)
  private
    FSide: Double;
  public
    constructor Create(ASide: Double);
    function Area: Double; override;
  end;

function TotalArea(AShapes: TList<TShape>): Double;

implementation

constructor TShape.Create(const AName: string);
begin
  inherited Create;
  FName := AName;
end;

function TShape.Describe(APrecision: Integer): string;
begin
  Result := Format('%s %.*f', [Name, APrecision, Area]);
end;

constructor TCircle.Create(ARadius: Double);
begin
  inherited Create('circle');
  FRadius := ARadius;
end;

function TCircle.Area: Double;
begin
  Result := Pi * Sqr(FRadius);
end;

constructor TSquare.Create(ASide: Double);
begin
  inherited Create('square');
  FSide := ASide;
end;

function TSquare.Area: Double;
begin
  Result := Sqr(FSide);
end;

function TotalArea(AShapes: TList<TShape>): Double;
var
  Shape: TShape;
begin
  Result := 0;
  for Shape in AShapes do
    Result := Result + Shape.Area;
end;

end.
