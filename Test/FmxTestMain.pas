unit FmxTestMain;

interface

uses
  System.SysUtils, System.Classes, System.Actions, FMX.Types, FMX.Controls, FMX.Forms, FMX.StdCtrls,
  FMX.Edit, FMX.Layouts, FMX.ListBox, FMX.Objects, FMX.ActnList, FMX.Controls.Presentation, FMX.Calendar,
  FMX.Calendar.Style, FMX.Grid, FMX.Grid.Style, FmxTestFrame;

type
  TfrmFmxTest = class(TForm)
    btnOk: TButton;
    lblInfo: TLabel;
    edtDisabled: TEdit;
    lytHost: TLayout;
    cmbChoice: TComboBox;
    btnAction: TButton;
    btnDialog: TButton;
    alMain: TActionList;
    actSave: TAction;
    rctColor: TRectangle;
    lstItems: TListBox;
    procedure FormCreate(Sender: TObject);
    procedure btnOkClick(Sender: TObject);
    procedure btnDialogClick(Sender: TObject);
    procedure actSaveExecute(Sender: TObject);
  public
    fraSample: TfraFmxSample;
    // For the FMX adapters of the tests (Adapters\Fmx\Calendar.json, Grid.json)
    calDate: TCalendar;
    sgCells: TStringGrid;
  end;

var
  frmFmxTest: TfrmFmxTest;

implementation

uses Winapi.Windows;

{$R *.fmx}

procedure TfrmFmxTest.FormCreate(Sender: TObject);
const
  Bitness = {$IFDEF WIN64}'x64'{$ELSE}'x86'{$ENDIF};
  Headers: array[0..2] of string = ('Name', 'City', 'Code');
  Names: array[0..2] of string = ('Ann', 'Bob', 'Cid');
  Cities: array[0..2] of string = ('Oslo', 'Rome', 'Lima');
  Codes: array[0..2] of string = ('A1', 'B2', 'C3');
var
  Linking: string;
  I: Integer;
  Column: TStringColumn;
begin
  // The test script finds each variant by this caption
  if FindClassHInstance(TForm) <> HInstance then
    Linking := 'packages'
  else
    Linking := 'static';
{$IFDEF SHAREMEM}
  Linking := Linking + ' ShareMem';
{$ENDIF}
{$IFDEF SIMPLESHAREMEM}
  Linking := Linking + ' SimpleShareMem';
{$ENDIF}
{$IFDEF DELPHISPY_SERVER}
  Linking := Linking + ' server';
{$ENDIF}
  Caption := Format('DelphiSpy FMX Test %d %s %s', [Trunc(CompilerVersion), Bitness, Linking]);

  fraSample := TfraFmxSample.Create(Self);
  fraSample.Name := 'fraSample';
  fraSample.Parent := lytHost;
  fraSample.Align := TAlignLayout.Client;

  cmbChoice.Items.Add('One');
  cmbChoice.Items.Add('Two');
  cmbChoice.ItemIndex := 0;
  lstItems.Items.Add('First');
  lstItems.Items.Add('Second');

  calDate := TCalendar.Create(Self);
  calDate.Name := 'calDate';
  calDate.Parent := Self;
  calDate.SetBounds(16, 330, 230, 230);
  calDate.Date := EncodeDate(2024, 5, 15);

  sgCells := TStringGrid.Create(Self);
  sgCells.Name := 'sgCells';
  sgCells.Parent := Self;
  sgCells.SetBounds(260, 330, 190, 150);
  for I := 0 to 2 do
  begin
    Column := TStringColumn.Create(sgCells);
    Column.Header := Headers[I];
    Column.Width := 60;
    Column.Parent := sgCells;
  end;
  sgCells.RowCount := 3;
  for I := 0 to 2 do
  begin
    sgCells.Cells[0, I] := Names[I];
    sgCells.Cells[1, I] := Cities[I];
    sgCells.Cells[2, I] := Codes[I];
  end;
end;

procedure TfrmFmxTest.btnOkClick(Sender: TObject);
begin
  Tag := Tag + 1;
end;

procedure TfrmFmxTest.btnDialogClick(Sender: TObject);
begin
  // A WinAPI dialog: MessageBox runs user32's own loop, which never calls
  // OnIdle, like in the VCL test target (TestMain.pas)
  MessageBox(0, 'DelphiSpy FMX dialog test', 'DelphiSpy dialog', MB_OK);
end;

procedure TfrmFmxTest.actSaveExecute(Sender: TObject);
begin
  Tag := Tag + 10;
end;

end.
