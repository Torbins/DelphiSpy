unit MainForm;

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.Types, System.JSON,
  Vcl.Controls, Vcl.Forms, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Graphics,
  Finder, InjectRunner, DelphiSpy.InjectorExe, DelphiSpy.RemoteClient;

type
  TfrmMain = class(TForm)
    pnlTop: TPanel;
    pnlFinder: TPanel;
    lblHint: TLabel;
    lblTarget: TLabel;
    chkStayOnTop: TCheckBox;
    btnCopyName: TButton;
    btnCopyJson: TButton;
    btnConnect: TButton;
    pnlSummary: TPanel;
    lblName: TLabel;
    edtName: TEdit;
    lblClass: TLabel;
    edtClass: TEdit;
    lblUnit: TLabel;
    edtUnit: TEdit;
    lblForm: TLabel;
    edtForm: TEdit;
    lblPath: TLabel;
    edtPath: TEdit;
    lblParents: TLabel;
    edtParents: TEdit;
    lblModule: TLabel;
    edtModule: TEdit;
    lblText: TLabel;
    edtText: TEdit;
    lblSelect: TLabel;
    cmbPaths: TComboBox;
    btnCopyPath: TButton;
    pgcDetails: TPageControl;
    tabProperties: TTabSheet;
    pnlPropTools: TPanel;
    edtFilter: TEdit;
    btnEdit: TButton;
    btnRefresh: TButton;
    lvProperties: TListView;
    tabEvents: TTabSheet;
    lvEvents: TListView;
    tabParents: TTabSheet;
    tvParents: TTreeView;
    tabForms: TTabSheet;
    pnlFormsTools: TPanel;
    lblFormsTarget: TLabel;
    btnFormsRefresh: TButton;
    lvForms: TListView;
    tabOwners: TTabSheet;
    tvOwners: TTreeView;
    tabClasses: TTabSheet;
    tvClasses: TTreeView;
    tabJson: TTabSheet;
    memJson: TMemo;
    tabHistory: TTabSheet;
    lbHistory: TListBox;
    sbStatus: TStatusBar;
    tmrFlash: TTimer;
    tmrSelect: TTimer;
    tmrSelectForm: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure chkStayOnTopClick(Sender: TObject);
    procedure btnCopyNameClick(Sender: TObject);
    procedure btnCopyPathClick(Sender: TObject);
    procedure cmbPathsDrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
    procedure btnCopyJsonClick(Sender: TObject);
    procedure edtFilterChange(Sender: TObject);
    procedure lbHistoryClick(Sender: TObject);
    procedure tmrFlashTimer(Sender: TObject);
    procedure btnEditClick(Sender: TObject);
    procedure btnRefreshClick(Sender: TObject);
    procedure lvPropertiesDblClick(Sender: TObject);
    procedure lvPropertiesKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure lvPropertiesSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure lvPropertiesCustomDrawItem(Sender: TCustomListView; Item: TListItem;
      State: TCustomDrawState; var DefaultDraw: Boolean);
    procedure lvPropertiesMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState;
      X, Y: Integer);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure tvParentsCreateNodeClass(Sender: TCustomTreeView; var NodeClass: TTreeNodeClass);
    procedure tvParentsExpanding(Sender: TObject; Node: TTreeNode; var AllowExpansion: Boolean);
    procedure tvParentsChange(Sender: TObject; Node: TTreeNode);
    procedure tmrSelectTimer(Sender: TObject);
    procedure btnConnectClick(Sender: TObject);
    procedure pgcDetailsChange(Sender: TObject);
    procedure btnFormsRefreshClick(Sender: TObject);
    procedure lvFormsSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
    procedure lvFormsDblClick(Sender: TObject);
    procedure lvFormsKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure tmrSelectFormTimer(Sender: TObject);
  private
    FFinder: TFinderTool;
    FFrame: THighlightFrame;
    FRunner: TRequestRunner;
    // Connects to applications that link DelphiSpy.Server; created on first use
    FClient: TRemoteClient;
    // The TRemoteServer.ManagerId of the server FReport came from, '' for a
    // local target. Requests about the report go there.
    FReportServer: string;
    FHistoryServers: TStringList; // parallel to FHistoryJson
    FDefaultHint: string;
    FHoverWnd: HWND;
    FReport: TJSONObject;
    FHistoryJson: TStringList; // parallel to lbHistory.Items, newest first
    // The edit in flight, to reopen the editor with it if the target refuses it
    FEditName, FEditText: string;
    FSelectedPath: string; // reselected when the property list is filled again
    // Paths of the object and record properties whose members are shown
    FExpanded: TStringList;
    FExpanderImages: TImageList;
    FFillingParents: Boolean; // tvParents selection changes are not the user's
    FExpandAddress: string; // the control whose children are being requested
    // The forms reply listed on the Forms tab; its forms are the Data of lvForms' items
    FFormsReply: TJSONObject;
    // The kinds of cmbPaths' paths (control.paths)
    FPathKinds: TArray<string>;
    FFormsServer: string; // the TRemoteServer.ManagerId it came from, '' for a local target
    FFormsWnd: HWND; // for a local target: the window the forms request went to
    FFillingForms: Boolean; // lvForms selection changes are not the user's
    FSelectFirstForm: Boolean; // inspect the first visible form once the forms are listed
    procedure SelectFirstForm;
    procedure FinderPickMove(Sender: TObject; Wnd: HWND; const ScreenPt: TPoint);
    procedure FinderPickDone(Sender: TObject; Wnd: HWND; const ScreenPt: TPoint);
    procedure FinderPickCancel(Sender: TObject);
    procedure RunnerDone(Sender: TObject);
    procedure RequestDone(Sender: TObject);
    procedure ChildrenDone(Sender: TObject);
    procedure SelectDone(Sender: TObject);
    procedure StartInspection(Wnd: HWND; const ScreenPt: TPoint);
    function StartRequest(Request: TJSONObject; OnDone: TNotifyEvent): Boolean;
    function StartRemoteRequest(Request: TJSONObject; OnDone: TNotifyEvent): Boolean;
    function StartInjectRequest(Wnd: HWND; Request: TJSONObject; OnDone: TNotifyEvent): Boolean;
    function RemoteConnected: Boolean;
    procedure LoadForms(Remote: Boolean = False);
    procedure FormsListDone(Sender: TObject);
    procedure FillForms(const Json, Server: string; Wnd: HWND);
    procedure MarkCurrentForm;
    function FormsMatchReport: Boolean;
    procedure InspectForm(Item: TListItem);
    procedure PickRemote;
    procedure UpdateRemoteUI;
    procedure ServerGone;
    function ReportOk: Boolean;
    function SelectedProperty: TJSONObject;
    function FindProperty(const Path: string): TJSONObject;
    procedure EditProperty(Prop: TJSONObject; const Text, Error: string);
    procedure EditOrToggle(Prop: TJSONObject);
    procedure SetExpanded(Prop: TJSONObject; Expand: Boolean);
    procedure SelectPath(const Path: string);
    procedure CreateExpanderImages;
    procedure FormAfterMonitorDpiChanged(Sender: TObject; OldDPI, NewDPI: Integer);
    procedure UpdatePropertyButtons;
    procedure ShowReport(const Json: string; AddToHistory: Boolean; const Server: string);
    procedure ShowError(const Msg: string);
    procedure ShowInfo(const Msg: string);
    procedure ClearDetails;
    procedure FillPaths(Control: TJSONObject);
    procedure FillProperties;
    procedure FillEvents(Control: TJSONObject);
    procedure FillParents(Control: TJSONObject);
    procedure FillOwners(Control: TJSONObject);
    procedure FillClasses(Control: TJSONObject);
    procedure FlashRect(const R: TRect);
  end;

var
  frmMain: TfrmMain;

implementation

{$R *.dfm}

uses
  System.Generics.Collections, System.UITypes, System.Math, Vcl.Clipbrd, PropEditor, ConnectForm;

const
  MaxHistory = 30;
  PROCESS_QUERY_LIMITED_INFORMATION = $1000;

function QueryFullProcessImageName(Process: THandle; Flags: DWORD; ExeName: PChar;
  var Size: DWORD): BOOL; stdcall; external kernel32 name 'QueryFullProcessImageNameW';

function ProcessExeName(Pid: DWORD): string;
var
  Process: THandle;
  Buffer: array[0..MAX_PATH] of Char;
  Size: DWORD;
begin
  Result := '';
  Process := OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, Pid);
  if Process = 0 then
    Exit;
  try
    Size := Length(Buffer);
    if QueryFullProcessImageName(Process, 0, Buffer, Size) then
      SetString(Result, Buffer, Size);
  finally
    CloseHandle(Process);
  end;
end;

function DescribeWindow(Wnd: HWND): string;
var
  Buffer: array[0..255] of Char;
  ClassName, Text: string;
  Pid: DWORD;
begin
  SetString(ClassName, Buffer, GetClassName(Wnd, Buffer, Length(Buffer)));
  SetString(Text, Buffer, GetWindowText(Wnd, Buffer, Length(Buffer)));
  GetWindowThreadProcessId(Wnd, Pid);
  Result := Format('HWND $%.8x   %s   "%s"   PID %d %s',
    [Wnd, ClassName, Text, Pid, ExtractFileName(ProcessExeName(Pid))]);
end;

function JStr(Obj: TJSONObject; const Path: string): string;
begin
  if Obj = nil then
    Result := ''
  else
    Result := Obj.GetValue<string>(Path, '');
end;

function JObj(Obj: TJSONObject; const Path: string): TJSONObject;
begin
  Result := nil;
  if Obj <> nil then
    Result := Obj.GetValue<TJSONObject>(Path, nil);
end;

function JArr(Obj: TJSONObject; const Path: string): TJSONArray;
begin
  Result := nil;
  if Obj <> nil then
    Result := Obj.GetValue<TJSONArray>(Path, nil);
end;

// FMX style objects have a StyleName rather than a name
function NameOrClass(Obj: TJSONObject): string;
begin
  Result := JStr(Obj, 'name');
  if (Result = '') and (JStr(Obj, 'styleName') <> '') then
    Result := '''' + JStr(Obj, 'styleName') + ''''
  else if Result = '' then
    Result := '<unnamed>';
  Result := Result + ': ' + JStr(Obj, 'className');
end;

function ControlFlags(Obj: TJSONObject): string;
begin
  Result := '';
  if not Obj.GetValue<Boolean>('visible', True) then
    Result := Result + '  [hidden]';
  if not Obj.GetValue<Boolean>('enabled', True) then
    Result := Result + '  [disabled]';
  // Part of an FMX control's style
  if Obj.GetValue<Boolean>('style', False) then
    Result := Result + '  [style]';
end;

// The reply to a request, or nil with the reason in Error
function ParseReply(const Json: string; out Error: string): TJSONObject;
var
  Value: TJSONValue;
begin
  Result := nil;
  Value := TJSONObject.ParseJSONValue(Json);
  if not (Value is TJSONObject) then
    Error := 'Unexpected output from the injector: ' + Json
  else if not TJSONObject(Value).GetValue<Boolean>('ok', False) then
    Error := JStr(TJSONObject(Value), 'error')
  else
  begin
    Error := '';
    Exit(TJSONObject(Value));
  end;
  Value.Free;
end;

type
  // A control in tvParents. Its children are added when it is first unfolded.
  TControlNode = class(TTreeNode)
  public
    Address: string;
    Loaded: Boolean; // children added
  end;

function AddControlNode(Tree: TTreeView; Parent: TTreeNode; Obj: TJSONObject): TControlNode;
begin
  Result := Tree.Items.AddChild(Parent, NameOrClass(Obj) + ControlFlags(Obj)) as TControlNode;
  Result.Address := JStr(Obj, 'address');
  Result.HasChildren := Obj.GetValue<Integer>('childCount', 0) > 0;
end;

procedure AddChildNodes(Tree: TTreeView; Node: TControlNode; Children: TJSONArray);
var
  Element: TJSONValue;
begin
  if Children <> nil then
    for Element in Children do
      AddControlNode(Tree, Node, Element as TJSONObject);
  Node.Loaded := True;
  Node.HasChildren := Node.Count > 0;
end;

function FindChildNode(Node: TTreeNode; const Address: string): TControlNode;
begin
  Node := Node.getFirstChild;
  while Node <> nil do
  begin
    if TControlNode(Node).Address = Address then
      Exit(TControlNode(Node));
    Node := Node.getNextSibling;
  end;
  Result := nil;
end;

const
  // FExpanderImages
  imgExpand = 0;
  imgCollapse = 1;
  imgNone = 2;

// "Font.Size", "Panels[0].Width". Reports of older inspectors have names only.
function PropPath(Prop: TJSONObject): string;
begin
  Result := JStr(Prop, 'path');
  if Result = '' then
    Result := JStr(Prop, 'name');
end;

// The properties of an object property, or the fields of a record property;
// nil for other properties
function PropMembers(Prop: TJSONObject): TJSONArray;
begin
  Result := JArr(Prop, 'properties');
end;

// "Font" for "Font.Size", "Panels" for "Panels[0]", '' for "Font"
function ParentPropPath(const Path: string): string;
var
  I: Integer;
begin
  for I := Length(Path) downto 1 do
    if (Path[I] = '.') or (Path[I] = '[') then
      Exit(Copy(Path, 1, I - 1));
  Result := '';
end;

function FindPropIn(Props: TJSONArray; const Path: string): TJSONObject;
var
  Element: TJSONValue;
begin
  if Props <> nil then
    for Element in Props do
    begin
      Result := Element as TJSONObject;
      if SameText(PropPath(Result), Path) then
        Exit;
      Result := FindPropIn(PropMembers(Result), Path);
      if Result <> nil then
        Exit;
    end;
  Result := nil;
end;

// Each caption becomes a child of the one before it, outermost first
procedure FillChain(Tree: TTreeView; const Captions: TArray<string>);
var
  Node: TTreeNode;
  Caption: string;
begin
  Tree.Items.BeginUpdate;
  try
    Tree.Items.Clear;
    Node := nil;
    for Caption in Captions do
      Node := Tree.Items.AddChild(Node, Caption);
    Tree.FullExpand;
  finally
    Tree.Items.EndUpdate;
  end;
  if Tree.Items.Count > 0 then
    Tree.Items[0].MakeVisible;
end;

{ TfrmMain }

procedure TfrmMain.FormCreate(Sender: TObject);
begin
  FHistoryJson := TStringList.Create;
  FHistoryServers := TStringList.Create;
  FDefaultHint := lblHint.Caption;
  FExpanded := TStringList.Create;
  FExpanded.Sorted := True;
  FExpanded.CaseSensitive := False;
  FExpanded.Duplicates := dupIgnore;
  CreateExpanderImages;
  OnAfterMonitorDpiChanged := FormAfterMonitorDpiChanged;
  FFrame := THighlightFrame.Create(Self);
  FFinder := TFinderTool.Create(Self);
  FFinder.Parent := pnlFinder;
  FFinder.Align := alClient;
  FFinder.Hint := 'Drag onto a control';
  FFinder.ShowHint := True;
  FFinder.OnPickMove := FinderPickMove;
  FFinder.OnPickDone := FinderPickDone;
  FFinder.OnPickCancel := FinderPickCancel;
  pgcDetails.ActivePage := tabProperties;
  ClearDetails;
  lblFormsTarget.Caption := 'Pick a control of an application, or connect to one, to list its forms.';

  // DelphiSpy.exe --inspect <hwnd> <x> <y>: inspect without dragging (scripting, tests)
  if (ParamCount >= 4) and SameText(ParamStr(1), '--inspect') then
    TThread.ForceQueue(nil,
      procedure
      begin
        StartInspection(HWND(StrToInt64(ParamStr(2))),
          TPoint.Create(StrToInt(ParamStr(3)), StrToInt(ParamStr(4))));
      end);
end;

procedure TfrmMain.FormDestroy(Sender: TObject);
begin
  if FRunner <> nil then
    FRunner.OnTerminate := nil; // it frees itself; just don't call back into a dead form
  if FClient <> nil then
  begin
    FClient.OnDisconnected := nil;
    // A TRemoteRunner may still use it; the process ends anyway
    if FRunner = nil then
      FClient.Free;
  end;
  FReport.Free;
  FFormsReply.Free;
  FHistoryJson.Free;
  FHistoryServers.Free;
  FExpanded.Free;
end;

// Plus and minus boxes for object and record properties, and a blank image
// that keeps the names of other properties in line
procedure TfrmMain.CreateExpanderImages;
var
  Size, Box, Line, I, MidX, MidY: Integer;
  R: TRect;
  Bmp: TBitmap;
begin
  Size := MulDiv(16, CurrentPPI, 96);
  Box := MulDiv(9, CurrentPPI, 96) or 1; // odd, to center the lines
  Line := Max(1, CurrentPPI div 96);
  if FExpanderImages = nil then
    FExpanderImages := TImageList.Create(Self);
  FExpanderImages.Clear;
  FExpanderImages.SetSize(Size, Size);
  Bmp := TBitmap.Create;
  try
    Bmp.SetSize(Size, Size);
    for I := imgExpand to imgNone do
    begin
      Bmp.Canvas.Brush.Color := clFuchsia;
      Bmp.Canvas.FillRect(Rect(0, 0, Size, Size));
      if I <> imgNone then
      begin
        R := Bounds((Size - Box) div 2, (Size - Box) div 2, Box, Box);
        Bmp.Canvas.Pen.Color := clGrayText;
        Bmp.Canvas.Brush.Color := clWindow;
        Bmp.Canvas.Rectangle(R);
        MidX := R.Left + Box div 2 - Line div 2;
        MidY := R.Top + Box div 2 - Line div 2;
        Bmp.Canvas.Brush.Color := clWindowText;
        Bmp.Canvas.FillRect(Rect(R.Left + 2 * Line, MidY, R.Right - 2 * Line, MidY + Line));
        if I = imgExpand then
          Bmp.Canvas.FillRect(Rect(MidX, R.Top + 2 * Line, MidX + Line, R.Bottom - 2 * Line));
      end;
      FExpanderImages.AddMasked(Bmp, clFuchsia);
    end;
  finally
    Bmp.Free;
  end;
  lvProperties.SmallImages := FExpanderImages;
end;

procedure TfrmMain.FormAfterMonitorDpiChanged(Sender: TObject; OldDPI, NewDPI: Integer);
begin
  CreateExpanderImages;
  FillProperties;
end;

procedure TfrmMain.FinderPickMove(Sender: TObject; Wnd: HWND; const ScreenPt: TPoint);
var
  R: TRect;
begin
  if Wnd = FHoverWnd then
    Exit;
  FHoverWnd := Wnd;
  if Wnd = 0 then
  begin
    FFrame.HideFrame;
    ShowInfo('No window under the cursor.');
    Exit;
  end;
  GetWindowRect(Wnd, R);
  FFrame.ShowAt(R);
  ShowInfo(DescribeWindow(Wnd));
end;

procedure TfrmMain.FinderPickDone(Sender: TObject; Wnd: HWND; const ScreenPt: TPoint);
begin
  FFrame.HideFrame;
  FHoverWnd := 0;
  StartInspection(Wnd, ScreenPt);
end;

procedure TfrmMain.FinderPickCancel(Sender: TObject);
begin
  FFrame.HideFrame;
  FHoverWnd := 0;
  ShowInfo('Pick cancelled.');
end;

procedure TfrmMain.StartInspection(Wnd: HWND; const ScreenPt: TPoint);
var
  Injector: string;
begin
  if FRunner <> nil then
    Exit;
  try
    Injector := InjectorFor(Wnd);
  except
    on E: Exception do
    begin
      ShowError(E.Message);
      Exit;
    end;
  end;
  ShowInfo('Inspecting ' + DescribeWindow(Wnd) + ' ...');
  Screen.Cursor := crHourGlass;
  FRunner := TInjectRunner.Create(Injector, Format('--hwnd %d --x %d --y %d',
    [NativeUInt(Wnd), ScreenPt.X, ScreenPt.Y]), nil, RunnerDone);
end;

procedure TfrmMain.RunnerDone(Sender: TObject);
begin
  Screen.Cursor := crDefault;
  FRunner := nil;
  ShowReport(TRequestRunner(Sender).Output, True, TRequestRunner(Sender).Server);
end;

procedure TfrmMain.ShowReport(const Json: string; AddToHistory: Boolean; const Server: string);
var
  Value: TJSONValue;
  Control, Form: TJSONObject;
  HistoryCaption: string;
  ScreenRect: TJSONObject;
begin
  Value := TJSONObject.ParseJSONValue(Json);
  if not (Value is TJSONObject) then
  begin
    Value.Free;
    ClearDetails;
    memJson.Text := Json;
    ShowError('Unexpected output from the injector (see the JSON tab).');
    Exit;
  end;
  FReport.Free;
  FReport := TJSONObject(Value);
  FReportServer := Server;
  ClearDetails;
  memJson.Text := FReport.Format(2);

  if not FReport.GetValue<Boolean>('ok', False) then
  begin
    ShowError(JStr(FReport, 'error'));
    Exit;
  end;

  Control := JObj(FReport, 'control');
  edtName.Text := JStr(Control, 'name');
  if edtName.Text = '' then
    edtName.Text := '(no name)';
  edtClass.Text := JStr(Control, 'className');
  edtUnit.Text := JStr(Control, 'unitName');
  Form := JObj(Control, 'form');
  if Form <> nil then
    edtForm.Text := Format('%s   (unit %s, %s)', [NameOrClass(Form), JStr(Form, 'unitName'),
      JStr(Form, 'module')]);
  edtPath.Text := JStr(Control, 'path');
  edtParents.Text := JStr(Control, 'parentPath');
  edtModule.Text := JStr(Control, 'module');
  edtText.Text := JStr(Control, 'text');
  FillPaths(Control);
  FillProperties;
  FillEvents(Control);
  FillParents(Control);
  FillOwners(Control);
  FillClasses(Control);
  // The Forms tab follows the inspected application
  if FormsMatchReport then
    MarkCurrentForm
  else if pgcDetails.ActivePage = tabForms then
    // Not from inside the runner's OnTerminate handler
    TThread.ForceQueue(nil,
      procedure
      begin
        LoadForms;
      end);

  if Server <> '' then
    lblTarget.Caption := Format('%s   PID %s   %s   on %s (remote)', [JStr(FReport, 'inspector'),
      JStr(FReport, 'process.pid'), JStr(FReport, 'process.exe'), JStr(FReport, 'process.computer')])
  else
    lblTarget.Caption := Format('%s   PID %s   %s', [JStr(FReport, 'inspector'), JStr(FReport, 'process.pid'),
      JStr(FReport, 'process.exe')]);

  // The screen of a remote target is not this one
  ScreenRect := JObj(Control, 'screenRect');
  if (ScreenRect <> nil) and (Server = '') then
    FlashRect(TRect.Create(ScreenRect.GetValue<Integer>('left'), ScreenRect.GetValue<Integer>('top'),
      ScreenRect.GetValue<Integer>('right'), ScreenRect.GetValue<Integer>('bottom')));

  if AddToHistory then
  begin
    HistoryCaption := Format('%s   %s   (%s)', [TimeToStr(Time), NameOrClass(Control),
      ExtractFileName(JStr(FReport, 'process.exe'))]);
    lbHistory.Items.Insert(0, HistoryCaption);
    FHistoryJson.Insert(0, Json);
    FHistoryServers.Insert(0, Server);
    while FHistoryJson.Count > MaxHistory do
    begin
      FHistoryJson.Delete(FHistoryJson.Count - 1);
      FHistoryServers.Delete(FHistoryServers.Count - 1);
      lbHistory.Items.Delete(lbHistory.Items.Count - 1);
    end;
  end;
end;

procedure TfrmMain.ShowError(const Msg: string);
begin
  sbStatus.Font.Color := clRed;
  sbStatus.SimpleText := 'Error: ' + Msg;
end;

procedure TfrmMain.ShowInfo(const Msg: string);
begin
  sbStatus.Font.Color := clWindowText;
  sbStatus.SimpleText := Msg;
end;

procedure TfrmMain.ClearDetails;
begin
  edtName.Text := '';
  edtClass.Text := '';
  edtUnit.Text := '';
  edtForm.Text := '';
  edtPath.Text := '';
  edtParents.Text := '';
  edtModule.Text := '';
  edtText.Text := '';
  cmbPaths.Items.Clear;
  FPathKinds := nil;
  btnCopyPath.Enabled := False;
  lvProperties.Items.Clear;
  lvEvents.Items.Clear;
  FFillingParents := True;
  try
    tvParents.Items.Clear;
  finally
    FFillingParents := False;
  end;
  tvOwners.Items.Clear;
  tvClasses.Items.Clear;
  UpdatePropertyButtons;
end;

// The properties as a tree: the members of object and record properties
// below them, indented, shown once unfolded. With a filter, every property
// that matches is listed by its path, also those of folded ones.
procedure TfrmMain.FillProperties;
var
  Filter: string;
  Selected: TListItem;

  procedure AddRows(Props: TJSONArray; Level: Integer);
  var
    Element: TJSONValue;
    Prop: TJSONObject;
    Members: TJSONArray;
    Path, Value: string;
    Item: TListItem;
    Unfolded: Boolean;
  begin
    for Element in Props do
    begin
      Prop := Element as TJSONObject;
      Path := PropPath(Prop);
      Value := JStr(Prop, 'value');
      Members := PropMembers(Prop);
      Unfolded := (Filter = '') and (Members <> nil) and (FExpanded.IndexOf(Path) >= 0);
      if (Filter = '') or (Pos(Filter, LowerCase(Path + ' ' + Value)) > 0) then
      begin
        Item := lvProperties.Items.Add;
        if Filter = '' then
        begin
          Item.Caption := JStr(Prop, 'name');
          Item.Indent := Level;
          if Members = nil then
            Item.ImageIndex := imgNone
          else if Unfolded then
            Item.ImageIndex := imgCollapse
          else
            Item.ImageIndex := imgExpand;
        end
        else
        begin
          Item.Caption := Path;
          Item.ImageIndex := imgNone;
        end;
        Item.SubItems.Add(Value);
        Item.SubItems.Add(JStr(Prop, 'type'));
        Item.SubItems.Add(JStr(Prop, 'scope'));
        Item.Data := Prop; // owned by FReport, which outlives the list items
        if SameText(Path, FSelectedPath) then
          Selected := Item;
      end;
      if (Members <> nil) and ((Filter <> '') or Unfolded) then
        AddRows(Members, Level + 1);
    end;
  end;

var
  Props: TJSONArray;
begin
  Props := JArr(JObj(FReport, 'control'), 'properties');
  Filter := LowerCase(Trim(edtFilter.Text));
  Selected := nil;
  lvProperties.Items.BeginUpdate;
  try
    lvProperties.Items.Clear;
    if Props <> nil then
      AddRows(Props, 0);
  finally
    lvProperties.Items.EndUpdate;
  end;
  if Selected <> nil then
  begin
    Selected.Selected := True;
    Selected.Focused := True;
    Selected.MakeVisible(False);
  end;
  UpdatePropertyButtons;
end;

function TfrmMain.ReportOk: Boolean;
begin
  Result := (FReport <> nil) and FReport.GetValue<Boolean>('ok', False);
end;

function TfrmMain.SelectedProperty: TJSONObject;
begin
  if lvProperties.Selected = nil then
    Result := nil
  else
    Result := TJSONObject(lvProperties.Selected.Data);
end;

function TfrmMain.FindProperty(const Path: string): TJSONObject;
begin
  Result := FindPropIn(JArr(JObj(FReport, 'control'), 'properties'), Path);
end;

procedure TfrmMain.SetExpanded(Prop: TJSONObject; Expand: Boolean);
var
  Path: string;
  I: Integer;
begin
  if (Prop = nil) or (PropMembers(Prop) = nil) then
    Exit;
  Path := PropPath(Prop);
  if Expand then
    FExpanded.Add(Path)
  else if FExpanded.Find(Path, I) then
    FExpanded.Delete(I);
  FSelectedPath := Path;
  FillProperties;
  // Scrolls the members into view, as far as the property itself stays in view
  if Expand and (lvProperties.Selected <> nil) then
  begin
    I := Min(lvProperties.Selected.Index + PropMembers(Prop).Count, lvProperties.Items.Count - 1);
    lvProperties.Items[I].MakeVisible(False);
    lvProperties.Selected.MakeVisible(False);
  end;
end;

procedure TfrmMain.SelectPath(const Path: string);
var
  Item: TListItem;
begin
  for Item in lvProperties.Items do
    if SameText(PropPath(TJSONObject(Item.Data)), Path) then
    begin
      Item.Selected := True;
      Item.Focused := True;
      Item.MakeVisible(False);
      Exit;
    end;
end;

// Edits a property, or folds or unfolds an object or record property
procedure TfrmMain.EditOrToggle(Prop: TJSONObject);
begin
  if Prop = nil then
    Exit;
  if Prop.GetValue<Boolean>('editable', False) then
    EditProperty(Prop, JStr(Prop, 'value'), '')
  else
    SetExpanded(Prop, FExpanded.IndexOf(PropPath(Prop)) < 0);
end;

procedure TfrmMain.UpdatePropertyButtons;
var
  Prop: TJSONObject;
begin
  Prop := SelectedProperty;
  btnEdit.Enabled := (Prop <> nil) and Prop.GetValue<Boolean>('editable', False);
  btnRefresh.Enabled := ReportOk;
end;

procedure TfrmMain.EditProperty(Prop: TJSONObject; const Text, Error: string);
var
  Info: TPropEditInfo;
  NewText: string;
  Request, Types: TJSONObject;
begin
  if (Prop = nil) or not Prop.GetValue<Boolean>('editable', False) or (FRunner <> nil) then
    Exit;
  Info.Name := PropPath(Prop);
  Info.TypeName := JStr(Prop, 'type');
  Info.Kind := JStr(Prop, 'kind');
  Info.Scope := JStr(Prop, 'scope');
  Info.Value := JStr(Prop, 'value');
  // By exact name: nested types are named like "TCustomButton.TButtonStyle",
  // which a path lookup (JArr) would split at the dot
  Info.Values := nil;
  Types := JObj(JObj(FReport, 'control'), 'types');
  if (Types <> nil) and (Types.GetValue(Info.TypeName) is TJSONArray) then
    Info.Values := TJSONArray(Types.GetValue(Info.TypeName));
  Info.Truncated := Prop.GetValue<Boolean>('truncated', False) and (Text = Info.Value);
  NewText := Text;
  if not PropEditor.EditProperty(Self, Info, NewText, Error) then
    Exit;

  Request := TJSONObject.Create;
  try
    Request.AddPair('op', 'set');
    Request.AddPair('property', Info.Name);
    Request.AddPair('value', NewText);
    if StartRequest(Request, RequestDone) then
    begin
      FEditName := Info.Name;
      FEditText := NewText;
    end;
  finally
    Request.Free;
  end;
end;

// Request goes to the reported control, unless it names another "address"
function TfrmMain.StartRequest(Request: TJSONObject; OnDone: TNotifyEvent): Boolean;
var
  Wnd: HWND;
begin
  Result := False;
  if (FRunner <> nil) or not ReportOk then
    Exit;
  if Request.GetValue('address') = nil then
    Request.AddPair('address', JStr(FReport, 'control.address'));
  Wnd := HWND(FReport.GetValue<Int64>('window.hwnd', 0));
  if FReportServer <> '' then
  begin
    if not RemoteConnected or (FClient.Server.ManagerId <> FReportServer) then
    begin
      ShowError(Format('Not connected to the application of this report (%s on %s). Connect to it again.',
        [ExtractFileName(JStr(FReport, 'process.exe')), JStr(FReport, 'process.computer')]));
      Exit;
    end;
    // Where the inspector looks for the control first
    Request.AddPair('hwnd', TJSONNumber.Create(Int64(Wnd)));
    Exit(StartRemoteRequest(Request, OnDone));
  end;
  Result := StartInjectRequest(Wnd, Request, OnDone);
end;

// Sends Request to the local target that owns Wnd, through DelphiSpyInject.exe
function TfrmMain.StartInjectRequest(Wnd: HWND; Request: TJSONObject; OnDone: TNotifyEvent): Boolean;
var
  Injector: string;
begin
  Result := False;
  if FRunner <> nil then
    Exit;
  if not IsWindow(Wnd) then
  begin
    ShowError('The target window no longer exists. Pick the control again.');
    Exit;
  end;
  try
    Injector := InjectorFor(Wnd);
  except
    on E: Exception do
    begin
      ShowError(E.Message);
      Exit;
    end;
  end;
  Result := True;
  ShowInfo('Sending to ' + DescribeWindow(Wnd) + ' ...');
  Screen.Cursor := crHourGlass;
  FRunner := TInjectRunner.Create(Injector, Format('--hwnd %d --request -', [NativeUInt(Wnd)]),
    TEncoding.UTF8.GetBytes(Request.ToJSON), OnDone);
end;

// Sends Request to the connected DelphiSpy.Server
function TfrmMain.StartRemoteRequest(Request: TJSONObject; OnDone: TNotifyEvent): Boolean;
begin
  Result := False;
  if FRunner <> nil then
    Exit;
  if not RemoteConnected then
  begin
    ShowError('Not connected to an application. Connect to one first.');
    Exit;
  end;
  ShowInfo('Sending to ' + FClient.Server.Caption + ' ...');
  Screen.Cursor := crHourGlass;
  FRunner := TRemoteRunner.Create(FClient, Request.ToJSON, OnDone);
  Result := True;
end;

procedure TfrmMain.RequestDone(Sender: TObject);
var
  Json, Error, Name, Text: string;
  Changed: TJSONObject;
begin
  Screen.Cursor := crDefault;
  FRunner := nil;
  Json := TRequestRunner(Sender).Output;
  Name := FEditName;
  Text := FEditText;
  FEditName := '';
  FEditText := '';

  ParseReply(Json, Error).Free;
  if Error <> '' then
  begin
    // Keep showing the last good report
    ShowError(Error);
    if Name <> '' then
      // Not from inside this OnTerminate handler: the runner thread waits for it
      TThread.ForceQueue(nil,
        procedure
        begin
          EditProperty(FindProperty(Name), Text, Error);
        end);
    Exit;
  end;

  ShowReport(Json, False, TRequestRunner(Sender).Server);
  Changed := JObj(FReport, 'changed');
  if Changed <> nil then
    ShowInfo(Format('%s.%s changed from "%s" to "%s"', [JStr(FReport, 'control.path'),
      JStr(Changed, 'property'), JStr(Changed, 'oldValue'), JStr(Changed, 'newValue')]))
  else
    ShowInfo('Refreshed ' + JStr(FReport, 'control.path') + ' at ' + TimeToStr(Time));
end;

procedure TfrmMain.ChildrenDone(Sender: TObject);
var
  Address, Error: string;
  Reply: TJSONObject;
  Node: TTreeNode;
begin
  Screen.Cursor := crDefault;
  FRunner := nil;
  Address := FExpandAddress;
  FExpandAddress := '';
  Reply := ParseReply(TRequestRunner(Sender).Output, Error);
  try
    if Reply = nil then
    begin
      ShowError(Error);
      Exit;
    end;
    // By address: the tree may have been filled again meanwhile (a history click)
    Node := tvParents.Items.GetFirstNode;
    while (Node <> nil) and ((TControlNode(Node).Address <> Address) or TControlNode(Node).Loaded) do
      Node := Node.GetNext;
    if Node = nil then
      Exit;
    tvParents.Items.BeginUpdate;
    try
      AddChildNodes(tvParents, TControlNode(Node), JArr(Reply, 'children'));
    finally
      tvParents.Items.EndUpdate;
    end;
    Node.Expand(False);
    ShowInfo(Format('%s: %d children', [Node.Text, Node.Count]));
  finally
    Reply.Free;
  end;
end;

procedure TfrmMain.SelectDone(Sender: TObject);
var
  Json, Error: string;
begin
  Screen.Cursor := crDefault;
  FRunner := nil;
  Json := TRequestRunner(Sender).Output;
  ParseReply(Json, Error).Free;
  if Error <> '' then
    ShowError(Error) // keep showing the last good report
  else
  begin
    ShowReport(Json, True, TRequestRunner(Sender).Server);
    ShowInfo('Inspected ' + JStr(FReport, 'control.path'));
  end;
end;

{ Remote targets }

function TfrmMain.RemoteConnected: Boolean;
begin
  Result := (FClient <> nil) and FClient.Connected;
end;

procedure TfrmMain.UpdateRemoteUI;
begin
  if RemoteConnected then
  begin
    btnConnect.Caption := 'Disconnect';
    lblHint.Caption := Format('Connected to %s. The Forms tab lists its forms; F6 inspects the control at ' +
      'its mouse cursor.', [FClient.Server.Caption]);
  end
  else
  begin
    btnConnect.Caption := 'Connect...';
    lblHint.Caption := FDefaultHint;
  end;
  lblHint.Hint := lblHint.Caption;
end;

// On the main thread, after the server closed the connection
procedure TfrmMain.ServerGone;
begin
  UpdateRemoteUI;
  ShowError('The connection to the remote application was closed.');
end;

procedure TfrmMain.btnConnectClick(Sender: TObject);
begin
  // A TRemoteRunner uses the connection
  if FRunner <> nil then
    Exit;
  if RemoteConnected then
  begin
    FClient.Disconnect;
    UpdateRemoteUI;
    ShowInfo('Disconnected.');
    Exit;
  end;
  if FClient = nil then
    try
      FClient := TRemoteClient.Create;
      FClient.OnDisconnected :=
        procedure
        begin
          TThread.Queue(nil, ServerGone);
        end;
    except
      on E: Exception do
      begin
        ShowError('App Tethering does not start: ' + E.Message);
        Exit;
      end;
    end;
  if not ConnectRemote(Self, FClient) then
    Exit;
  UpdateRemoteUI;
  ShowInfo('Connected to ' + FClient.Server.Caption + '.');
  // Lists its forms and inspects the first visible one
  pgcDetails.ActivePage := tabForms;
  LoadForms(True);
  FSelectFirstForm := FRunner <> nil;
end;

procedure TfrmMain.PickRemote;
var
  Request: TJSONObject;
begin
  Request := TJSONObject.Create;
  try
    Request.AddPair('op', 'pick');
    StartRemoteRequest(Request, SelectDone);
  finally
    Request.Free;
  end;
end;

{ Forms tab: the forms of the inspected application, to switch between them }

// Lists the forms of the application of the shown report, or of the connected
// remote application when no local control is shown or Remote is True
procedure TfrmMain.LoadForms(Remote: Boolean);
var
  Request: TJSONObject;
  Wnd: HWND;
begin
  if FRunner <> nil then
  begin
    ShowInfo('Busy with another request; click Refresh on the Forms tab in a moment.');
    Exit;
  end;
  Request := TJSONObject.Create;
  try
    Request.AddPair('op', 'forms');
    if Remote then
      StartRemoteRequest(Request, FormsListDone)
    else if ReportOk and (FReportServer = '') then
    begin
      Wnd := HWND(FReport.GetValue<Int64>('window.hwnd', 0));
      // The window of the report may be gone with its form; another listed form of the process will do
      if not IsWindow(Wnd) and (FFormsServer = '') and IsWindow(FFormsWnd) and
        (JStr(FFormsReply, 'process.pid') = JStr(FReport, 'process.pid')) then
        Wnd := FFormsWnd;
      if StartInjectRequest(Wnd, Request, FormsListDone) then
        FFormsWnd := Wnd;
    end
    else if RemoteConnected then
      StartRemoteRequest(Request, FormsListDone)
    else if ReportOk then
      ShowError(Format('Not connected to the application of this report (%s on %s). Connect to it again.',
        [ExtractFileName(JStr(FReport, 'process.exe')), JStr(FReport, 'process.computer')]))
    else
      ShowInfo('Pick a control of an application, or connect to one, to list its forms.');
  finally
    Request.Free;
  end;
end;

procedure TfrmMain.FormsListDone(Sender: TObject);
var
  Json, Error: string;
  SelectFirst: Boolean;
begin
  Screen.Cursor := crDefault;
  FRunner := nil;
  SelectFirst := FSelectFirstForm;
  FSelectFirstForm := False;
  Json := TRequestRunner(Sender).Output;
  ParseReply(Json, Error).Free;
  if Error <> '' then
  begin
    ShowError(Error);
    Exit;
  end;
  FillForms(Json, TRequestRunner(Sender).Server, FFormsWnd);
  ShowInfo(Format('%s: %d forms', [ExtractFileName(JStr(FFormsReply, 'process.exe')), lvForms.Items.Count]));
  if SelectFirst then
    // Not from inside the runner's OnTerminate handler
    TThread.ForceQueue(nil, SelectFirstForm);
end;

// Selects and inspects the first visible form, or the first form if all are hidden
procedure TfrmMain.SelectFirstForm;
var
  Item, First: TListItem;
begin
  First := nil;
  for Item in lvForms.Items do
    if TJSONObject(Item.Data).GetValue<Boolean>('visible', True) then
    begin
      First := Item;
      Break;
    end;
  if (First = nil) and (lvForms.Items.Count > 0) then
    First := lvForms.Items[0];
  if First = nil then
    Exit;
  FFillingForms := True;
  try
    lvForms.Selected := First;
    lvForms.ItemFocused := First;
  finally
    FFillingForms := False;
  end;
  First.MakeVisible(False);
  InspectForm(First);
end;

// Json is a reply to op "forms" from Server ('' for the local target that owns Wnd)
procedure TfrmMain.FillForms(const Json, Server: string; Wnd: HWND);
var
  Reply, Form: TJSONObject;
  Forms: TJSONArray;
  Element: TJSONValue;
  Item: TListItem;
  State, Where: string;
  Error: string;
begin
  Reply := ParseReply(Json, Error);
  if Reply = nil then
    Exit;
  tmrSelectForm.Enabled := False;
  FFillingForms := True;
  lvForms.Items.BeginUpdate;
  try
    lvForms.Items.Clear; // before freeing the forms its items point to
    FFormsReply.Free;
    FFormsReply := Reply;
    FFormsServer := Server;
    FFormsWnd := Wnd;
    Forms := JArr(Reply, 'forms');
    if Forms <> nil then
      for Element in Forms do
      begin
        Form := Element as TJSONObject;
        Item := lvForms.Items.Add;
        Item.Caption := NameOrClass(Form);
        Item.SubItems.Add(JStr(Form, 'className'));
        Item.SubItems.Add(JStr(Form, 'caption'));
        State := '';
        if not Form.GetValue<Boolean>('visible', True) then
          State := 'hidden';
        if not Form.GetValue<Boolean>('enabled', True) then
        begin
          if State <> '' then
            State := State + ', ';
          State := State + 'disabled';
        end;
        Item.SubItems.Add(State);
        Item.Data := Form; // owned by FFormsReply, which outlives the list items
      end;
  finally
    lvForms.Items.EndUpdate;
    FFillingForms := False;
  end;
  Where := JStr(Reply, 'process.exe');
  if Server <> '' then
    Where := Format('%s on %s (remote)', [ExtractFileName(Where), JStr(Reply, 'process.computer')]);
  lblFormsTarget.Caption := Format('%s   PID %s   %d forms, listed at %s',
    [Where, JStr(Reply, 'process.pid'), lvForms.Items.Count, TimeToStr(Time)]);
  lblFormsTarget.Hint := lblFormsTarget.Caption;
  tabForms.Caption := Format('Forms (%d)', [lvForms.Items.Count]);
  MarkCurrentForm;
end;

// Whether the Forms tab lists the forms of the application of the shown report
function TfrmMain.FormsMatchReport: Boolean;
begin
  Result := ReportOk and (FFormsReply <> nil) and (FFormsServer = FReportServer) and
    (JStr(FFormsReply, 'process.pid') = JStr(FReport, 'process.pid')) and
    (JStr(FFormsReply, 'process.computer') = JStr(FReport, 'process.computer'));
end;

// Marks the form of the inspected control with "> ", and selects it if the
// form itself is inspected
procedure TfrmMain.MarkCurrentForm;
var
  Parents: TJSONArray;
  Control: TJSONObject;
  FormAddress: string;
  Item, Current: TListItem;
begin
  FormAddress := '';
  if FormsMatchReport then
  begin
    Control := JObj(FReport, 'control');
    // The outermost parent is the form; a form has none
    Parents := JArr(Control, 'parents');
    if (Parents <> nil) and (Parents.Count > 0) then
      FormAddress := JStr(Parents.Items[Parents.Count - 1] as TJSONObject, 'address')
    else
      FormAddress := JStr(Control, 'address');
  end;
  Current := nil;
  tmrSelectForm.Enabled := False;
  FFillingForms := True;
  lvForms.Items.BeginUpdate;
  try
    for Item in lvForms.Items do
    begin
      Item.Caption := NameOrClass(TJSONObject(Item.Data));
      if (FormAddress <> '') and (JStr(TJSONObject(Item.Data), 'address') = FormAddress) then
      begin
        Item.Caption := '> ' + Item.Caption;
        Current := Item;
      end;
    end;
    // Selecting the form of a control inspects the form; a selected form that
    // is inspected already is left alone
    if (Current <> nil) and (FormAddress = JStr(FReport, 'control.address')) then
      lvForms.Selected := Current
    else
      lvForms.Selected := nil;
    if Current <> nil then
    begin
      lvForms.ItemFocused := Current;
      Current.MakeVisible(False);
    end;
  finally
    lvForms.Items.EndUpdate;
    FFillingForms := False;
  end;
end;

procedure TfrmMain.InspectForm(Item: TListItem);
var
  Form, Request: TJSONObject;
  Wnd: HWND;
begin
  if (Item = nil) or (FFormsReply = nil) then
    Exit;
  Form := TJSONObject(Item.Data);
  Wnd := HWND(Form.GetValue<Int64>('hwnd', 0));
  Request := TJSONObject.Create;
  try
    Request.AddPair('op', 'get');
    Request.AddPair('address', JStr(Form, 'address'));
    if FFormsServer <> '' then
    begin
      if not RemoteConnected or (FClient.Server.ManagerId <> FFormsServer) then
      begin
        ShowError(Format('Not connected to the application of these forms (%s on %s). Connect to it again.',
          [ExtractFileName(JStr(FFormsReply, 'process.exe')), JStr(FFormsReply, 'process.computer')]));
        Exit;
      end;
      if Wnd <> 0 then
        Request.AddPair('hwnd', TJSONNumber.Create(Int64(Wnd)));
      StartRemoteRequest(Request, SelectDone);
    end
    else
    begin
      // A form whose window isn't created is found through any window of its process
      if not IsWindow(Wnd) then
        Wnd := FFormsWnd;
      if not IsWindow(Wnd) and ReportOk and (FReportServer = '') and FormsMatchReport then
        Wnd := HWND(FReport.GetValue<Int64>('window.hwnd', 0));
      if not IsWindow(Wnd) then
      begin
        ShowError('The application of these forms no longer has the windows they were listed with. ' +
          'Click Refresh, or pick a control again.');
        Exit;
      end;
      StartInjectRequest(Wnd, Request, SelectDone);
    end;
  finally
    Request.Free;
  end;
end;

procedure TfrmMain.pgcDetailsChange(Sender: TObject);
begin
  if pgcDetails.ActivePage = tabForms then
    LoadForms;
end;

procedure TfrmMain.btnFormsRefreshClick(Sender: TObject);
begin
  LoadForms;
end;

procedure TfrmMain.lvFormsSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
begin
  if FFillingForms or not Selected then
    Exit;
  // Lets arrow keys settle before inspecting
  tmrSelectForm.Enabled := False;
  tmrSelectForm.Enabled := True;
end;

procedure TfrmMain.tmrSelectFormTimer(Sender: TObject);
begin
  if FRunner <> nil then
    Exit; // tries again on the next tick
  tmrSelectForm.Enabled := False;
  if (lvForms.Selected <> nil) and
    (JStr(TJSONObject(lvForms.Selected.Data), 'address') <> JStr(FReport, 'control.address')) then
    InspectForm(lvForms.Selected);
end;

// Inspects the selected form again, also when it is inspected already
procedure TfrmMain.lvFormsDblClick(Sender: TObject);
begin
  tmrSelectForm.Enabled := False;
  InspectForm(lvForms.Selected);
end;

procedure TfrmMain.lvFormsKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_RETURN then
  begin
    Key := 0;
    tmrSelectForm.Enabled := False;
    InspectForm(lvForms.Selected);
  end;
end;

procedure TfrmMain.FillEvents(Control: TJSONObject);

  procedure AddEvent(const Caption: string; Event: TJSONObject);
  var
    Item: TListItem;
  begin
    Item := lvEvents.Items.Add;
    Item.Caption := Caption;
    Item.SubItems.Add(JStr(Event, 'handler'));
    Item.SubItems.Add(JStr(Event, 'unitName'));
    Item.SubItems.Add(JStr(Event, 'instance'));
    Item.SubItems.Add(JStr(Event, 'address'));
    Item.SubItems.Add(JStr(Event, 'module'));
  end;

var
  Events: TJSONArray;
  Element: TJSONValue;
  OnExecute: TJSONObject;
begin
  lvEvents.Items.BeginUpdate;
  try
    Events := JArr(Control, 'events');
    if Events <> nil then
      for Element in Events do
        AddEvent(JStr(Element as TJSONObject, 'name'), Element as TJSONObject);
    OnExecute := JObj(Control, 'action.onExecute');
    if OnExecute <> nil then
      AddEvent(JStr(Control, 'action.name') + '.OnExecute', OnExecute);
  finally
    lvEvents.Items.EndUpdate;
  end;
  tabEvents.Caption := Format('Events (%d)', [lvEvents.Items.Count]);
end;

// The chain down to the control is unfolded, listing every child on the way.
// The rest, the control included, is unfolded on demand.
procedure TfrmMain.FillParents(Control: TJSONObject);
var
  List: TJSONArray;
  Next: TJSONObject;
  Node, Found: TControlNode;
  I: Integer;
begin
  List := JArr(Control, 'parents');
  FFillingParents := True;
  tvParents.Items.BeginUpdate;
  try
    tvParents.Items.Clear;
    if (List = nil) or (List.Count = 0) then
      Node := AddControlNode(tvParents, nil, Control)
    else
    begin
      Node := AddControlNode(tvParents, nil, List.Items[List.Count - 1] as TJSONObject);
      for I := List.Count - 1 downto 0 do
      begin
        if I > 0 then
          Next := List.Items[I - 1] as TJSONObject
        else
          Next := Control;
        AddChildNodes(tvParents, Node, JArr(List.Items[I] as TJSONObject, 'children'));
        Found := FindChildNode(Node, JStr(Next, 'address'));
        if Found = nil then
          Found := AddControlNode(tvParents, Node, Next);
        Node.Expand(False);
        Node := Found;
      end;
    end;
    AddChildNodes(tvParents, Node, JArr(Control, 'children'));
    Node.Text := '> ' + Node.Text;
    tvParents.Selected := Node;
  finally
    tvParents.Items.EndUpdate;
    FFillingParents := False;
  end;
  Node.MakeVisible;
end;

procedure TfrmMain.FillOwners(Control: TJSONObject);
var
  Captions: TArray<string>;
  List: TJSONArray;
  Obj, Action: TJSONObject;
  I: Integer;
begin
  List := JArr(Control, 'owners');
  if List <> nil then
    for I := List.Count - 1 downto 0 do
    begin
      Obj := List.Items[I] as TJSONObject;
      Captions := Captions + [Format('%s   (%s, unit %s)', [NameOrClass(Obj), JStr(Obj, 'kind'),
        JStr(Obj, 'unitName')])];
    end;
  FillChain(tvOwners, Captions + ['> ' + NameOrClass(Control)]);

  // Not part of the Owner chain, but it is also found by owner path
  Action := JObj(Control, 'action');
  if Action <> nil then
    tvOwners.Items.Add(nil, Format('Action: %s: %s', [JStr(Action, 'path'), JStr(Action, 'className')]));
end;

procedure TfrmMain.FillClasses(Control: TJSONObject);
var
  Captions: TArray<string>;
  List: TJSONArray;
  Obj: TJSONObject;
  I: Integer;
begin
  List := JArr(Control, 'classHierarchy');
  if List <> nil then
    for I := List.Count - 1 downto 0 do
    begin
      Obj := List.Items[I] as TJSONObject;
      Captions := Captions + [Format('%s   (unit %s, %s)', [JStr(Obj, 'className'),
        JStr(Obj, 'unitName'), JStr(Obj, 'module')])];
    end;
  FillChain(tvClasses, Captions);
end;

procedure TfrmMain.FlashRect(const R: TRect);
begin
  tmrFlash.Enabled := False;
  FFrame.ShowAt(R);
  tmrFlash.Enabled := True;
end;

procedure TfrmMain.tmrFlashTimer(Sender: TObject);
begin
  tmrFlash.Enabled := False;
  if not FFinder.IsDragging then
    FFrame.HideFrame;
end;

procedure TfrmMain.chkStayOnTopClick(Sender: TObject);
begin
  if chkStayOnTop.Checked then
    FormStyle := fsStayOnTop
  else
    FormStyle := fsNormal;
end;

procedure TfrmMain.btnCopyNameClick(Sender: TObject);
begin
  if edtName.Text <> '' then
    Clipboard.AsText := edtName.Text;
end;

procedure TfrmMain.btnCopyPathClick(Sender: TObject);
begin
  if cmbPaths.ItemIndex >= 0 then
    Clipboard.AsText := cmbPaths.Items[cmbPaths.ItemIndex];
end;

// The control's paths (control.paths), the first one selected
procedure TfrmMain.FillPaths(Control: TJSONObject);
var
  Element: TJSONValue;
  Item: TJSONObject;
begin
  cmbPaths.Items.BeginUpdate;
  try
    cmbPaths.Items.Clear;
    FPathKinds := nil;
    if Control.GetValue('paths') is TJSONArray then
      for Element in TJSONArray(Control.GetValue('paths')) do
        if Element is TJSONObject then
        begin
          Item := TJSONObject(Element);
          cmbPaths.Items.Add(JStr(Item, 'path'));
          FPathKinds := FPathKinds + [JStr(Item, 'kind')];
        end;
  finally
    cmbPaths.Items.EndUpdate;
  end;
  if cmbPaths.Items.Count > 0 then
    cmbPaths.ItemIndex := 0;
  btnCopyPath.Enabled := cmbPaths.Items.Count > 0;
end;

// The path, and what it selects by, grayed, on the right
procedure TfrmMain.cmbPathsDrawItem(Control: TWinControl; Index: Integer; Rect: TRect; State: TOwnerDrawState);
const
  KindTexts: array[0..4, 0..1] of string = (('name', 'by name'), ('names', 'by parent names'),
    ('classes', 'by classes'), ('text', 'by text'), ('property', 'by property'));
var
  Canvas: TCanvas;
  Kind: string;
  I, KindWidth: Integer;
  TextRect: TRect;
begin
  Canvas := cmbPaths.Canvas;
  Canvas.FillRect(Rect);
  if (Index < 0) or (Index >= cmbPaths.Items.Count) then
    Exit;
  Kind := '';
  if Index < Length(FPathKinds) then
  begin
    Kind := FPathKinds[Index];
    for I := Low(KindTexts) to High(KindTexts) do
      if KindTexts[I, 0] = Kind then
        Kind := KindTexts[I, 1];
  end;
  KindWidth := 0;
  if Kind <> '' then
  begin
    KindWidth := Canvas.TextWidth(Kind) + 12;
    if not (odSelected in State) then
      Canvas.Font.Color := clGrayText;
    TextRect := Rect;
    TextRect.Left := TextRect.Right - KindWidth;
    DrawText(Canvas.Handle, PChar(Kind), -1, TextRect, DT_SINGLELINE or DT_VCENTER or DT_RIGHT or DT_NOPREFIX);
    Canvas.Font.Color := cmbPaths.Font.Color;
    if odSelected in State then
      Canvas.Font.Color := clHighlightText;
  end;
  TextRect := Rect;
  Inc(TextRect.Left, 3);
  Dec(TextRect.Right, KindWidth + 4);
  DrawText(Canvas.Handle, PChar(cmbPaths.Items[Index]), -1, TextRect,
    DT_SINGLELINE or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
end;

procedure TfrmMain.btnCopyJsonClick(Sender: TObject);
begin
  if memJson.Text <> '' then
    Clipboard.AsText := memJson.Text;
end;

procedure TfrmMain.edtFilterChange(Sender: TObject);
begin
  FillProperties;
end;

procedure TfrmMain.btnEditClick(Sender: TObject);
var
  Prop: TJSONObject;
begin
  Prop := SelectedProperty;
  if Prop <> nil then
    EditProperty(Prop, JStr(Prop, 'value'), '');
end;

procedure TfrmMain.btnRefreshClick(Sender: TObject);
var
  Request: TJSONObject;
begin
  Request := TJSONObject.Create;
  try
    Request.AddPair('op', 'get');
    StartRequest(Request, RequestDone);
  finally
    Request.Free;
  end;
end;

procedure TfrmMain.lvPropertiesDblClick(Sender: TObject);
var
  P: TPoint;
begin
  // The clicks on a plus or minus box folded or unfolded it already
  P := lvProperties.ScreenToClient(Mouse.CursorPos);
  if htOnIcon in lvProperties.GetHitTestInfoAt(P.X, P.Y) then
    Exit;
  EditOrToggle(SelectedProperty);
end;

procedure TfrmMain.lvPropertiesKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
var
  Prop: TJSONObject;
  Unfolded: Boolean;
begin
  Prop := SelectedProperty;
  case Key of
    VK_RETURN, VK_F2:
      begin
        Key := 0;
        EditOrToggle(Prop);
      end;
    // Unfold, fold, or go to the object or record a member belongs to
    VK_RIGHT, VK_ADD, VK_LEFT, VK_SUBTRACT:
      if (Prop <> nil) and (Trim(edtFilter.Text) = '') then
      begin
        Unfolded := FExpanded.IndexOf(PropPath(Prop)) >= 0;
        if (Key = VK_RIGHT) or (Key = VK_ADD) then
        begin
          if (PropMembers(Prop) <> nil) and not Unfolded then
            SetExpanded(Prop, True);
        end
        else if (PropMembers(Prop) <> nil) and Unfolded then
          SetExpanded(Prop, False)
        else if ParentPropPath(PropPath(Prop)) <> '' then
          SelectPath(ParentPropPath(PropPath(Prop)));
        Key := 0;
      end;
  end;
end;

procedure TfrmMain.lvPropertiesMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
var
  Item: TListItem;
  Path: string;
begin
  if (Button <> mbLeft) or (ssDouble in Shift) or not (htOnIcon in lvProperties.GetHitTestInfoAt(X, Y)) then
    Exit;
  Item := lvProperties.GetItemAt(X, Y);
  if (Item = nil) or (PropMembers(TJSONObject(Item.Data)) = nil) then
    Exit;
  Path := PropPath(TJSONObject(Item.Data));
  // Not while the list view handles the click: this fills it again
  TThread.ForceQueue(nil,
    procedure
    begin
      SetExpanded(FindProperty(Path), FExpanded.IndexOf(Path) < 0);
    end);
end;

procedure TfrmMain.lvPropertiesSelectItem(Sender: TObject; Item: TListItem; Selected: Boolean);
begin
  if Selected then
    FSelectedPath := PropPath(TJSONObject(Item.Data));
  UpdatePropertyButtons;
end;

procedure TfrmMain.lvPropertiesCustomDrawItem(Sender: TCustomListView; Item: TListItem;
  State: TCustomDrawState; var DefaultDraw: Boolean);
begin
  if (Item.Data <> nil) and not TJSONObject(Item.Data).GetValue<Boolean>('editable', False) then
    Sender.Canvas.Font.Color := clGrayText;
end;

procedure TfrmMain.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_F5) and (Shift = []) then
  begin
    Key := 0;
    btnRefreshClick(nil);
  end
  else if (Key = VK_F6) and (Shift = []) and RemoteConnected then
  begin
    Key := 0;
    PickRemote;
  end;
end;

procedure TfrmMain.tvParentsCreateNodeClass(Sender: TCustomTreeView;
  var NodeClass: TTreeNodeClass);
begin
  NodeClass := TControlNode;
end;

procedure TfrmMain.tvParentsExpanding(Sender: TObject; Node: TTreeNode;
  var AllowExpansion: Boolean);
var
  Request: TJSONObject;
begin
  if FFillingParents or TControlNode(Node).Loaded then
    Exit;
  // ChildrenDone unfolds it once the children are added
  AllowExpansion := False;
  if FRunner <> nil then
  begin
    ShowInfo('Busy with another request; unfold it again in a moment.');
    Exit;
  end;
  Request := TJSONObject.Create;
  try
    Request.AddPair('op', 'children');
    Request.AddPair('address', TControlNode(Node).Address);
    if StartRequest(Request, ChildrenDone) then
      FExpandAddress := TControlNode(Node).Address;
  finally
    Request.Free;
  end;
end;

procedure TfrmMain.tvParentsChange(Sender: TObject; Node: TTreeNode);
begin
  if FFillingParents then
    Exit;
  // Lets arrow keys settle before inspecting
  tmrSelect.Enabled := False;
  tmrSelect.Enabled := Node <> nil;
end;

procedure TfrmMain.tmrSelectTimer(Sender: TObject);
var
  Node: TControlNode;
  Request: TJSONObject;
begin
  if FRunner <> nil then
    Exit; // tries again on the next tick
  tmrSelect.Enabled := False;
  Node := TControlNode(tvParents.Selected);
  if (Node = nil) or (Node.Address = JStr(FReport, 'control.address')) then
    Exit;
  Request := TJSONObject.Create;
  try
    Request.AddPair('op', 'get');
    Request.AddPair('address', Node.Address);
    StartRequest(Request, SelectDone);
  finally
    Request.Free;
  end;
end;

procedure TfrmMain.lbHistoryClick(Sender: TObject);
begin
  if lbHistory.ItemIndex >= 0 then
    ShowReport(FHistoryJson[lbHistory.ItemIndex], False, FHistoryServers[lbHistory.ItemIndex]);
end;

end.
