unit TestMain;

interface

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.Actions, Vcl.Controls, Vcl.Forms,
  Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.ActnList, Vcl.Grids, TestFrame;

type
  TfrmTest = class(TForm)
    btnOk: TButton;
    pnlLabelHost: TPanel;
    lblInfo: TLabel;
    edtDisabled: TEdit;
    pnlHost: TPanel;
    fraSample: TfraSample;
    cmbChoice: TComboBox;
    btnAction: TButton;
    alMain: TActionList;
    actSave: TAction;
    edtLabeled: TLabeledEdit;
    sbMain: TStatusBar;
    lvItems: TListView;
    tvItems: TTreeView;
    pnlImageHost: TPanel;
    imgIcon: TImage;
    hkSave: THotKey;
    sgCells: TStringGrid;
    btnDialog: TButton;
    procedure FormCreate(Sender: TObject);
    procedure btnOkClick(Sender: TObject);
    procedure btnDialogClick(Sender: TObject);
    procedure actSaveExecute(Sender: TObject);
  end;

var
  frmTest: TfrmTest;

implementation

{$R *.dfm}

procedure TfrmTest.FormCreate(Sender: TObject);
const
  Bitness = {$IFDEF WIN64}'x64'{$ELSE}'x86'{$ENDIF};
var
  Linking: string;
  Item: TListItem;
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
  Caption := Format('DelphiSpy Test %d %s %s', [Trunc(CompilerVersion), Bitness, Linking]);

  // The DFM keeps these items in binary form
  Item := lvItems.Items.Add;
  Item.Caption := 'First';
  Item.SubItems.Add('One');
  Item := lvItems.Items.Add;
  Item.Caption := 'Second';
  Item.SubItems.Add('Two');
  tvItems.Items.AddChild(tvItems.Items.Add(nil, 'Root'), 'Child');
  tvItems.Items.Add(nil, 'Other');
  // Reading Picture.Bitmap would turn it into a bitmap
  imgIcon.Picture.Assign(Application.Icon);
  // Cells for the grid adapter of the tests (Test\Adapters\Vcl\TestStringGrid.json)
  sgCells.Rows[0].CommaText := 'Name,City,Code';
  sgCells.Rows[1].CommaText := 'Ann,Oslo,A1';
  sgCells.Rows[2].CommaText := 'Bob,Rome,B2';
  sgCells.Rows[3].CommaText := 'Cid,Lima,C3';
end;

procedure TfrmTest.btnOkClick(Sender: TObject);
begin
  Tag := Tag + 1;
end;

procedure TfrmTest.btnDialogClick(Sender: TObject);
begin
  // A WinAPI dialog: user32 runs its own nested message loop, so
  // Application.HandleMessage (and OnIdle) never runs while it is open.
  // The idle tests in run-tests.ps1 wait for idle with it open.
  MessageBox(Handle, 'DelphiSpy dialog test', 'DelphiSpy dialog', MB_OK);
  Tag := Tag + 1;
end;

procedure TfrmTest.actSaveExecute(Sender: TObject);
begin
  Tag := Tag + 10;
end;

end.
