unit Panel;

interface

uses
  System.Classes, Vcl.Forms, Vcl.StdCtrls;

type
  TPanelForm = class(TForm)
    btnApply: TButton;
    procedure ApplyClick(Sender: TObject);
  end;

var
  PanelForm: TPanelForm;

implementation

{$R *.dfm}

procedure TPanelForm.ApplyClick(Sender: TObject);
begin
  btnApply.Enabled := False;
end;

end.
