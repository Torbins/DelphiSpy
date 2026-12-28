unit DelphiSpy.Inspector;

{ Runs inside the target process, on the GUI thread that owns the picked
  window. The package inspector DLLs are linked with the rtl and vcl runtime
  packages only, so the VCL objects seen here are the target's own: Owner,
  Parent and RTTI can be walked directly. DelphiSpy.Server links this unit
  into the application itself, which works the same way. The inspectors for
  targets without runtime packages use DelphiSpy.VclRttiInspector instead,
  which links no VCL.

  Requests (DelphiSpyRequest) are JSON objects with "op" and "address", the
  control.address of an earlier report (or of a parent or child listed in
  one). Op "get" re-reads the control; op "set" also takes "property", a
  property's path (Caption, Font.Size, BoundsRect.Left, Panels[0].Width),
  and "value" (text, as reports show values). Both reply with a fresh report
  of the control; "set" adds "changed" with the old and new value.
  DelphiSpy.Members and DelphiSpy.Properties decide what can be edited. Op "children" replies with
  just "address" and "children", the control's direct children.
  Op "value" takes "property" too, and replies with just "address",
  "property" and "value": the whole value, which reports shorten past 300
  characters.

  Instead of "address", these ops can name their control by "path", like
  XPath: /frmMain//btnOk (DelphiSpy.ControlPath). With both, the path is
  looked for within the control of "address". The reply then has
  "pathMatches", how many controls the path selects (the first is used), and
  an error reply for a path that selects nothing has "notFound":true. Reports
  list paths that select their control in control.paths.

  Op "eval" replies with "value", the value of "expression" (DelphiSpy.Expr)
  evaluated on the control or element, for writing adapters.

  Op "idle" replies once the target is idle (DelphiSpy.IdleWait), within
  "timeout" ms.
  Op "input" posts a click, text or keys to the control (DelphiSpy.Input),
  and replies once they were processed and the target is idle again.

  Two ops need no address: "forms" replies with "forms", the target's forms
  (parentless windowed controls), and "pick" reports the control at the
  mouse cursor, or at "x" and "y" (physical screen coordinates) if given.
  DelphiSpy uses them for targets it connects to over the network (DelphiSpy.Server),
  whose windows it can't drag the finder onto. Op "windows" lists the
  target's windows (menus and dialogs included), and op "input" also
  takes a window, by "hwnd" or by "topmost": true.

  Adapters (DelphiSpy.Adapters) extend the tree: they give controls without
  a Parent their parent, add controls to the children of others, and add
  virtual elements, the parts of a control that it paints itself (the
  buttons of a DevExpress toolbar). Elements are picked, listed, selected by
  paths and clicked like controls; their reports show, and "set" edits, the
  properties of the element's object.

  DelphiSpy.Report builds what doesn't depend on the VCL; DelphiSpy.VclProperties
  registers what DelphiSpy.Properties and DelphiSpy.Members need to know about VCL
  classes. }

interface

uses
  Winapi.Windows;

procedure DelphiSpyInspect(Wnd: HWND; X, Y: Integer; ReplyWnd: HWND); stdcall;
procedure DelphiSpyRequest(Wnd: HWND; Request: PAnsiChar; ReplyWnd: HWND); stdcall;

// The reply of DelphiSpyRequest as JSON, for DelphiSpy.Server. Wnd may be 0: the
// control is then looked for in every form.
function RequestReply(Wnd: HWND; const Request: string): string;

implementation

uses
  Winapi.Messages, System.Types, System.SysUtils, System.Classes, System.TypInfo,
  System.JSON, System.Generics.Collections,
  Vcl.Controls, Vcl.Forms,
  DelphiSpy.Protocol, DelphiSpy.Properties, DelphiSpy.Members, DelphiSpy.Target, DelphiSpy.MemoryManager,
  DelphiSpy.Report, DelphiSpy.VclProperties, DelphiSpy.ControlPath, DelphiSpy.IdleWait, DelphiSpy.Input,
  DelphiSpy.Adapters, DelphiSpy.ElementReport, DelphiSpy.TargetEnd;

type
  TControlAccess = class(TControl);

{ The target's controls }

// The VCL control of Wnd, or nil
function FindTargetControl(Wnd: HWND): TWinControl;
begin
  Result := FindControl(Wnd);
end;

// The VCL control of Wnd or of its nearest parent window that has one
function WindowControl(Wnd: HWND): TWinControl;
begin
  Result := nil;
  while (Wnd <> 0) and (Result = nil) do
  begin
    Result := FindTargetControl(Wnd);
    if Result = nil then
      Wnd := GetParent(Wnd);
  end;
end;

function TargetForms: TArray<TWinControl>;
var
  I: Integer;
begin
  SetLength(Result, Screen.CustomFormCount);
  for I := 0 to Screen.CustomFormCount - 1 do
    Result[I] := Screen.CustomForms[I];
end;

const
  MaxDepth = MaxTreeDepth;

// The VCL's tree, which DelphiSpy.ElementReport extends with what adapters add
function FrameworkTree: TFrameworkTree;
begin
  Result.Parent :=
    function(Obj: TObject): TObject
    begin
      Result := TControl(Obj).Parent;
    end;
  Result.Children :=
    function(Obj: TObject): TArray<TObject>
    var
      I: Integer;
    begin
      Result := nil;
      if IsKindOf(Obj, TWinControl) then
        for I := 0 to TWinControl(Obj).ControlCount - 1 do
          Result := Result + [TObject(TWinControl(Obj).Controls[I])];
    end;
  Result.IsControl :=
    function(Obj: TObject): Boolean
    begin
      Result := IsKindOf(Obj, TControl);
    end;
end;

// The parent of Obj in the tree that reports show: a control's Parent, else
// the parent that an adapter gives it (DevExpress docks its bars into a dock
// control's window, without a Parent); an element's owner: its control, or
// the element it is nested in (a cell's row)
function NodeParent(Obj: TObject): TObject;
begin
  Result := NodeParentOf(FrameworkTree, Obj);
end;

// A control's parent control (controls' parents are controls)
function ParentControl(Ctrl: TControl): TControl;
var
  P: TObject;
begin
  P := NodeParent(Ctrl);
  if (P <> nil) and IsKindOf(P, TControl) then
    Result := TControl(P)
  else
    Result := nil;
end;

// Obj's children in the tree: a control's controls, the parentless controls
// that an adapter adds, then its virtual elements (DelphiSpy.Adapters)
function NodeChildren(Obj: TObject): TArray<TObject>;
begin
  Result := NodeChildrenOf(FrameworkTree, Obj);
end;

// GetParentForm(Ctrl, True), through the parents that adapters give
function TopParentForm(Node: TObject): TCustomForm;
var
  Depth: Integer;
begin
  Depth := 0;
  while (NodeParent(Node) <> nil) and (Depth < MaxDepth) do
  begin
    Node := NodeParent(Node);
    Inc(Depth);
  end;
  if IsKindOf(Node, TCustomForm) then
    Result := TCustomForm(Node)
  else
    Result := nil;
end;

// The forms and their controls, for paths (DelphiSpy.ControlPath)
function VclTree: TPathTree;
begin
  Result.Forms :=
    function: TArray<TObject>
    var
      Form: TWinControl;
    begin
      Result := nil;
      for Form in TargetForms do
        Result := Result + [TObject(Form)];
    end;
  Result.Children :=
    function(Obj: TObject): TArray<TObject>
    begin
      Result := NodeChildren(Obj);
    end;
  Result.Parent :=
    function(Obj: TObject): TObject
    begin
      Result := NodeParent(Obj);
    end;
end;

{ Naming }

function DisplayName(C: TComponent): string;
begin
  if C.Name <> '' then
    Result := C.Name
  else
    Result := '<' + C.ClassName + '>';
end;

function NodeDisplayName(Node: TObject): string;
begin
  if IsElement(Node) then
    Result := ElementDisplayName(TVirtualElement(Node))
  else
    Result := DisplayName(TComponent(Node));
end;

// Visual nesting: Form.Panel.Frame.Panel.Control
function ParentPath(Node: TObject): string;
var
  C: TObject;
  Depth: Integer;
begin
  Result := NodeDisplayName(Node);
  C := NodeParent(Node);
  Depth := 0;
  while (C <> nil) and (Depth < MaxDepth) do
  begin
    Result := NodeDisplayName(C) + '.' + Result;
    C := NodeParent(C);
    Inc(Depth);
  end;
end;

function ChildCount(Node: TObject): Integer;
begin
  Result := Length(NodeChildren(Node));
end;

// Direct children, for DelphiSpy to browse the parent tree; their addresses
// work in requests
function ChildrenJson(Node: TObject): TJSONArray;
var
  Child: TObject;
  Ctrl: TControl;
  Item: TJSONObject;
begin
  Result := TJSONArray.Create;
  for Child in NodeChildren(Node) do
  begin
    if IsElement(Child) then
      Item := ElementChildJson(TVirtualElement(Child), ChildCount(Child))
    else
    begin
      Item := TJSONObject.Create;
      Ctrl := TControl(Child);
      AddStr(Item, 'name', Ctrl.Name);
      AddStr(Item, 'className', Ctrl.ClassName);
      AddStr(Item, 'address', AddressText(Ctrl));
      AddBool(Item, 'visible', Ctrl.Visible);
      AddBool(Item, 'enabled', Ctrl.Enabled);
      AddInt(Item, 'childCount', ChildCount(Ctrl));
    end;
    Result.AddElement(Item);
  end;
end;

function ParentsJson(Node: TObject): TJSONArray;
var
  Item: TJSONObject;
  P: TObject;
  C: TControl;
  Depth: Integer;
begin
  Result := TJSONArray.Create;
  P := NodeParent(Node);
  Depth := 0;
  while (P <> nil) and (Depth < MaxDepth) do
  begin
    if IsElement(P) then
      // A row, for a cell
      Item := ElementParentJson(TVirtualElement(P))
    else
    begin
      Item := TJSONObject.Create;
      C := TControl(P);
      AddStr(Item, 'name', C.Name);
      AddStr(Item, 'className', C.ClassName);
      AddStr(Item, 'kind', ComponentKind(C));
      AddStr(Item, 'address', AddressText(C));
      AddBool(Item, 'visible', C.Visible);
      AddBool(Item, 'enabled', C.Enabled);
      if IsKindOf(C, TWinControl) and TWinControl(C).HandleAllocated then
        AddInt(Item, 'hwnd', TWinControl(C).Handle);
    end;
    Item.AddPair('children', ChildrenJson(P));
    Result.AddElement(Item);
    P := NodeParent(P);
    Inc(Depth);
  end;
end;

function PhysicalScreenRect(Ctrl: TControl; const Mapping: TDpiMapping): TRect;
var
  R: TRect;
begin
  if IsKindOf(Ctrl, TWinControl) and TWinControl(Ctrl).HandleAllocated then
    GetWindowRect(TWinControl(Ctrl).Handle, R)
  else if Ctrl.Parent <> nil then
  begin
    R.TopLeft := Ctrl.Parent.ClientToScreen(Ctrl.BoundsRect.TopLeft);
    R.BottomRight := Ctrl.Parent.ClientToScreen(Ctrl.BoundsRect.BottomRight);
  end
  else
    Exit(Rect(0, 0, 0, 0));
  Result.TopLeft := Mapping.ToPhysical(R.TopLeft);
  Result.BottomRight := Mapping.ToPhysical(R.BottomRight);
end;

function ControlJson(Ctrl: TControl; const Mapping: TDpiMapping): TJSONObject;
var
  Form: TCustomForm;
  FormObj, Bounds: TJSONObject;
  Action: TBasicAction;
begin
  Result := TJSONObject.Create;
  AddStr(Result, 'name', Ctrl.Name);
  AddStr(Result, 'className', Ctrl.ClassName);
  AddStr(Result, 'unitName', Ctrl.UnitName);
  AddStr(Result, 'module', ModulePath(ModuleOf(Ctrl.ClassType)));
  // Identifies the control in requests
  AddStr(Result, 'address', AddressText(Ctrl));
  AddStr(Result, 'path', ComponentPath(Ctrl));
  AddStr(Result, 'parentPath', ParentPath(Ctrl));
  Result.AddPair('paths', ControlPathsJson(VclTree, Ctrl));
  AddStr(Result, 'text', Shorten(TControlAccess(Ctrl).Text));
  AddStr(Result, 'hint', Shorten(Ctrl.Hint));
  AddBool(Result, 'visible', Ctrl.Visible);
  AddBool(Result, 'enabled', Ctrl.Enabled);
  AddInt(Result, 'tag', Ctrl.Tag);
  AddBool(Result, 'isWinControl', IsKindOf(Ctrl, TWinControl));
  if IsKindOf(Ctrl, TWinControl) and TWinControl(Ctrl).HandleAllocated then
    AddInt(Result, 'hwnd', TWinControl(Ctrl).Handle);

  Bounds := TJSONObject.Create;
  AddInt(Bounds, 'left', Ctrl.Left);
  AddInt(Bounds, 'top', Ctrl.Top);
  AddInt(Bounds, 'width', Ctrl.Width);
  AddInt(Bounds, 'height', Ctrl.Height);
  Result.AddPair('bounds', Bounds);
  Result.AddPair('screenRect', RectJson(PhysicalScreenRect(Ctrl, Mapping)));

  Form := TopParentForm(Ctrl);
  if Form <> nil then
  begin
    FormObj := ComponentJson(Form);
    AddStr(FormObj, 'caption', Form.Caption);
    AddStr(FormObj, 'module', ClassModuleName(Form.ClassType));
    Result.AddPair('form', FormObj);
  end;

  Action := TControlAccess(Ctrl).Action;
  if Action <> nil then
    Result.AddPair('action', ActionJson(Action));

  Result.AddPair('owners', OwnersJson(Ctrl));
  Result.AddPair('parents', ParentsJson(Ctrl));
  Result.AddPair('children', ChildrenJson(Ctrl));
  Result.AddPair('classHierarchy', ClassHierarchyJson(Ctrl.ClassType));
  AddProperties(Result, Ctrl);
end;

// An element's bounds on the screen, in physical coordinates; its control's
// if it has none
function ElementScreenRect(E: TVirtualElement; const Mapping: TDpiMapping): TRect;
var
  Host: TControl;
  R: TRect;
begin
  Host := TControl(E.Host);
  if not E.HasBounds then
    Exit(PhysicalScreenRect(Host, Mapping));
  R.TopLeft := Host.ClientToScreen(E.Bounds.TopLeft);
  R.BottomRight := Host.ClientToScreen(E.Bounds.BottomRight);
  Result.TopLeft := Mapping.ToPhysical(R.TopLeft);
  Result.BottomRight := Mapping.ToPhysical(R.BottomRight);
end;

// The report of a virtual element (DelphiSpy.Adapters): its own values, and
// the properties of its object (a toolbar button's TdxBarButton, a grid
// cell's column)
function ElementReportJson(E: TVirtualElement; const Mapping: TDpiMapping): TJSONObject;
var
  Parts: TElementParts;
  Form: TCustomForm;
begin
  Parts.ScreenRect := ElementScreenRect(E, Mapping);
  Parts.ParentPath := ParentPath(E);
  Parts.Paths := ControlPathsJson(VclTree, E);
  Parts.Parents := ParentsJson(E);
  Parts.Children := ChildrenJson(E);
  Parts.Form := nil;
  Form := TopParentForm(E.Host);
  if Form <> nil then
  begin
    Parts.Form := ComponentJson(Form);
    AddStr(Parts.Form, 'caption', Form.Caption);
    AddStr(Parts.Form, 'module', ClassModuleName(Form.ClassType));
  end;
  Result := ElementJson(E, Parts);
end;

// Ctrl may be nil (the forms reply)
function ProcessJson(Ctrl: TControl): TJSONObject;
begin
  Result := TJSONObject.Create;
  AddInt(Result, 'pid', GetCurrentProcessId);
  AddStr(Result, 'exe', ParamStr(0));
  if LinkedInspectorName <> '' then
    AddStr(Result, 'computer', GetEnvironmentVariable('COMPUTERNAME'));
  AddStr(Result, 'framework', 'VCL');
  if MemoryManagerMode = mmLinked then
    // Linked into a target without runtime packages
    AddStr(Result, 'vclModule', ClassModuleName(TControl))
  else
    AddStr(Result, 'vclPackage', ClassModuleName(TControl));
end;

// Wnd is reported as "window": a window on the thread that owns Ctrl, for
// DelphiSpy to send requests to
// Node is a control or a virtual element
function NewReport(Node: TObject; Wnd: HWND): TJSONObject;
var
  Mapping: TDpiMapping;
begin
  Mapping.Init(GetAncestor(Wnd, GA_ROOT));
  Result := TJSONObject.Create;
  try
    AddBool(Result, 'ok', True);
    AddStr(Result, 'inspector', InspectorText);
    Result.AddPair('process', ProcessJson(nil));
    Result.AddPair('window', WindowJson(Wnd));
    if IsElement(Node) then
      Result.AddPair('control', ElementReportJson(TVirtualElement(Node), Mapping))
    else
      Result.AddPair('control', ControlJson(TControl(Node), Mapping));
    AddAdapterErrors(Result);
  except
    Result.Free;
    raise;
  end;
end;

function BuildReport(Wnd: HWND; const ScreenPt: TPoint): string;
var
  Mapping: TDpiMapping;
  LogicalPt: TPoint;
  Found: TWinControl;
  Ctrl, Child: TControl;
  Node: TObject;
  Element: TVirtualElement;
  Report: TJSONObject;
begin
  RefreshAdapters;
  Mapping.Init(GetAncestor(Wnd, GA_ROOT));
  LogicalPt := Mapping.ToLogical(ScreenPt);

  // Child windows that aren't VCL controls (combo box edits, in-place editors)
  // belong to the nearest VCL parent
  Found := WindowControl(Wnd);
  if Found = nil then
    Exit(ErrorReport(Format('Window $%x is not a VCL control of the shared VCL (%s). It may be a ' +
      'non-VCL window, or belong to a module linked without runtime packages.',
      [NativeUInt(Wnd), ClassModuleName(TControl)])));

  // Graphic controls (TLabel, TSpeedButton, TImage...) have no window of their own
  Ctrl := Found;
  Child := Found.ControlAtPos(Found.ScreenToClient(LogicalPt), True, True, True);
  if Child <> nil then
    Ctrl := Child;

  // The part of the control that an adapter knows (a toolbar button)
  Node := Ctrl;
  if HasElements(Ctrl) then
  begin
    Element := ElementAt(Ctrl, Ctrl.ScreenToClient(LogicalPt));
    if Element <> nil then
      Node := Element;
  end;

  Report := NewReport(Node, Wnd);
  try
    if Node <> Found then
      AddStr(Report, 'resolvedFrom', ComponentPath(Found));
    Result := Report.ToJSON;
  finally
    Report.Free;
  end;
end;

{ Requests }

// Finds the control at Address among the live controls, so that an address
// from an old report is never dereferenced. Searches the window tree of Root
// (the control of the window the request was sent to) first, then every form.
// Also the virtual elements and the controls that adapters add, read again.
function FindLiveControl(Address: Pointer; Root: TControl): TObject;

  function Search(Node: TObject; Depth: Integer): TObject;
  var
    Child: TObject;
  begin
    if Pointer(Node) = Address then
      Exit(Node);
    if Depth < MaxDepth then
      for Child in NodeChildren(Node) do
      begin
        Result := Search(Child, Depth + 1);
        if Result <> nil then
          Exit;
      end;
    Result := nil;
  end;

var
  Form: TWinControl;
  Depth: Integer;
begin
  if Root <> nil then
  begin
    Depth := 0;
    while (ParentControl(Root) <> nil) and (Depth < MaxDepth) do
    begin
      Root := ParentControl(Root);
      Inc(Depth);
    end;
    Result := Search(Root, 0);
    if Result <> nil then
      Exit;
  end;
  for Form in TargetForms do
  begin
    Result := Search(Form, 0);
    if Result <> nil then
      Exit;
  end;
  Result := nil;
end;

// The control's own window, or its nearest windowed parent's. Setting some
// properties recreates windows, so the window the request came to may be gone.
// For op "input" (DelphiSpy.Input)
function InputTarget(Ctrl: TControl): TInputTarget;
var
  C: TControl;
  Mapping: TDpiMapping;
  Depth: Integer;
begin
  Result := Default(TInputTarget);
  Result.Ctrl := Ctrl;
  Result.Enabled := True;
  Result.Visible := True;
  C := Ctrl;
  Depth := 0;
  while (C <> nil) and (Depth < MaxDepth) do
  begin
    Result.Enabled := Result.Enabled and C.Enabled;
    // Some controls show their windows themselves (DevExpress' bars), with
    // Visible False
    Result.Visible := Result.Visible and (C.Visible or (IsKindOf(C, TWinControl) and
      TWinControl(C).HandleAllocated and IsWindowVisible(TWinControl(C).Handle)));
    C := ParentControl(C);
    Inc(Depth);
  end;
  // A graphic control gets the mouse through its parent's window
  C := Ctrl;
  while (C <> nil) and not (IsKindOf(C, TWinControl) and TWinControl(C).HandleAllocated) do
    C := C.Parent;
  if C <> nil then
  begin
    Result.MouseWnd := TWinControl(C).Handle;
    Mapping.Init(GetAncestor(Result.MouseWnd, GA_ROOT));
    Result.Center := PhysicalScreenRect(Ctrl, Mapping).CenterPoint;
  end;
  Result.Focus :=
    procedure
    begin
      if IsKindOf(Ctrl, TWinControl) and TWinControl(Ctrl).CanFocus then
      begin
        // Focusing the control would close the in-place editor that has the
        // focus inside it
        if TWinControl(Ctrl).HandleAllocated and ((GetFocus = TWinControl(Ctrl).Handle) or
          IsChild(TWinControl(Ctrl).Handle, GetFocus)) then
          Exit;
        TWinControl(Ctrl).SetFocus;
      end;
    end;
  Result.KeyWindow :=
    function: HWND
    var
      Target: TControl;
      Focused: HWND;
    begin
      Target := Ctrl;
      // Keys for a form go to its active control
      if IsKindOf(Target, TCustomForm) and (TCustomForm(Target).ActiveControl <> nil) then
        Target := TCustomForm(Target).ActiveControl;
      if IsKindOf(Target, TWinControl) and TWinControl(Target).HandleAllocated then
      begin
        Result := TWinControl(Target).Handle;
        // A window inside the control that has the focus: a grid's in-place
        // editor
        Focused := GetFocus;
        if (Focused <> 0) and IsChild(Result, Focused) then
          Result := Focused;
      end
      else
      begin
        Result := GetFocus;
        if Result = 0 then
          Result := InputTarget(Ctrl).MouseWnd;
      end;
    end;
  Result.App := Application;
end;

// An element gets the mouse at its center, through its control's window
function InputTargetOfElement(E: TVirtualElement): TInputTarget;
var
  Host: TInputTarget;
  Mapping: TDpiMapping;
  R: TRect;
begin
  Host := InputTarget(TControl(E.Host));
  R := Rect(0, 0, 0, 0);
  if Host.MouseWnd <> 0 then
  begin
    Mapping.Init(GetAncestor(Host.MouseWnd, GA_ROOT));
    R := ElementScreenRect(E, Mapping);
  end;
  Result := ElementInputTarget(E, Host, R);
end;

function ControlWindow(Ctrl: TControl; Fallback: HWND): HWND;
begin
  while Ctrl <> nil do
  begin
    if IsKindOf(Ctrl, TWinControl) and TWinControl(Ctrl).HandleAllocated then
      Exit(TWinControl(Ctrl).Handle);
    Ctrl := Ctrl.Parent;
  end;
  Result := Fallback;
end;

// The target's forms, to browse a target that DelphiSpy can't drag the finder onto
function FormsReply: string;
var
  Reply, Item: TJSONObject;
  List: TJSONArray;
  Form: TWinControl;
begin
  Reply := TJSONObject.Create;
  try
    AddBool(Reply, 'ok', True);
    AddStr(Reply, 'inspector', InspectorText);
    Reply.AddPair('process', ProcessJson(nil));
    List := TJSONArray.Create;
    Reply.AddPair('forms', List);
    for Form in TargetForms do
    begin
      Item := TJSONObject.Create;
      AddStr(Item, 'name', Form.Name);
      AddStr(Item, 'className', Form.ClassName);
      AddStr(Item, 'kind', ComponentKind(Form));
      AddStr(Item, 'caption', Shorten(TControlAccess(Form).Text));
      AddStr(Item, 'address', AddressText(Form));
      AddBool(Item, 'visible', Form.Visible);
      AddBool(Item, 'enabled', Form.Enabled);
      if Form.HandleAllocated then
        AddInt(Item, 'hwnd', Form.Handle);
      AddInt(Item, 'childCount', ChildCount(Form));
      List.AddElement(Item);
    end;
    Result := Reply.ToJSON;
  finally
    Reply.Free;
  end;
end;

// Reports the control at the mouse cursor, or at "x" and "y"
function PickReply(Request: TJSONObject): string;
var
  Pt: TPoint;
  Wnd: HWND;
begin
  Wnd := PickWindow(Request, Pt, Result);
  if Wnd <> 0 then
    Result := BuildReport(Wnd, Pt);
end;

function HandleRequest(Wnd: HWND; const RequestJson: string): string;
var
  Value: TJSONValue;
  Request, Report, Changed: TJSONObject;
  Op: string;
  Address: UInt64;
  Root: TWinControl;
  Found, Props: TObject;
  Element: TVirtualElement;
  PathMatches: Integer;
begin
  RefreshAdapters;
  Root := WindowControl(Wnd);

  Value := TJSONObject.ParseJSONValue(RequestJson);
  Changed := nil;
  try
    if not (Value is TJSONObject) then
      Exit(ErrorReport('The request is not a JSON object.'));
    Request := TJSONObject(Value);
    Op := Request.GetValue<string>('op', '');
    if SameText(Op, 'forms') then
      Exit(FormsReply);
    if SameText(Op, 'windows') then
      Exit(WindowsReply(Request));
    if SameText(Op, 'pick') then
      Exit(PickReply(Request));
    if SameText(Op, 'idle') then
      Exit(IdleReply(Request, Application));
    if SameText(Op, 'input') and (RequestHwnd(Request, Wnd) or Request.GetValue<Boolean>('topmost', False)) then
    begin
      if Wnd = 0 then
        Wnd := TopmostWindow;
      if (Wnd = 0) or not OwnWindow(Wnd) then
        Exit(ErrorReport('Op "input" needs a window of this process: "hwnd" of op "windows", or "topmost": true.'));
      Exit(InputReply(RawWindowInputTarget(Wnd, Application), Request));
    end;
    if not SameText(Op, 'get') and not SameText(Op, 'set') and not SameText(Op, 'children') and
      not SameText(Op, 'value') and not SameText(Op, 'input') and not SameText(Op, 'eval') then
      Exit(ErrorReport(Format('Unknown request op "%s"; use "get", "set", "value", "children", "input", ' +
        '"eval", "idle", "forms", "windows" or "pick".', [Op])));
    // With "path", "address" is optional: the control the path starts at
    Found := nil;
    if TryStrToUInt64(Request.GetValue<string>('address', ''), Address) then
    begin
      Found := FindLiveControl(Pointer(NativeUInt(Address)), Root);
      if Found = nil then
        Exit(ErrorReport('The control no longer exists (it may have been destroyed). Pick it again.'));
    end
    else if Request.GetValue<string>('path', '') = '' then
      Exit(ErrorReport('The request needs "address", the control.address of a report, or "path".'));
    if not ResolveRequestPath(VclTree, Request, Found, PathMatches, Result) then
      Exit;

    // A virtual element shows, and edits, the properties of its object
    Element := nil;
    Props := Found;
    if IsElement(Found) then
    begin
      Element := TVirtualElement(Found);
      Props := Element.Source;
    end;

    if SameText(Op, 'input') then
      if Element <> nil then
        Exit(InputReply(InputTargetOfElement(Element), Request))
      else
        Exit(InputReply(InputTarget(TControl(Found)), Request));

    if SameText(Op, 'eval') then
      Exit(EvalReply(Found, Request));

    // An element's own values: Text, and its adapter's "properties"
    if (Element <> nil) and SameText(Op, 'value') then
    begin
      Result := ElementValueReply(Element, Request);
      if Result <> '' then
        Exit;
    end;

    if (Props = nil) and (SameText(Op, 'value') or SameText(Op, 'set')) then
      Exit(ErrorReport(Format('The element %s has no object whose properties could be read.',
        [Element.ElementClass])));

    if SameText(Op, 'value') then
      Exit(ValueReply(Props, Request));

    if SameText(Op, 'children') then
    begin
      Report := TJSONObject.Create;
      try
        AddBool(Report, 'ok', True);
        AddStr(Report, 'address', AddressText(Found));
        if PathMatches > 0 then
          AddInt(Report, 'pathMatches', PathMatches);
        Report.AddPair('children', ChildrenJson(Found));
        Result := Report.ToJSON;
      finally
        Report.Free;
      end;
      Exit;
    end;

    if SameText(Op, 'set') then
    begin
      Result := SetMember(Props, Request, Changed);
      if Result <> '' then
        Exit;
    end;

    if Element <> nil then
      Report := NewReport(Element, ControlWindow(TControl(Element.Host), Wnd))
    else
      Report := NewReport(Found, ControlWindow(TControl(Found), Wnd));
    try
      if PathMatches > 0 then
        AddInt(Report, 'pathMatches', PathMatches);
      if Changed <> nil then
      begin
        Report.AddPair('changed', Changed);
        Changed := nil;
      end;
      Result := Report.ToJSON;
    finally
      Report.Free;
    end;
  finally
    Changed.Free;
    Value.Free;
  end;
end;

// The target is ending: the package inspector finalized itself before the
// target's units (DelphiSpy.TargetEnd)
function TargetEndedReply: string;
begin
  Result := ErrorReport('The application is closing.');
end;

procedure DelphiSpyInspect(Wnd: HWND; X, Y: Integer; ReplyWnd: HWND); stdcall;
var
  Json: string;
begin
  if TargetEnded then
  begin
    SendReply(ReplyWnd, TargetEndedReply);
    Exit;
  end;
  try
    Json := BuildReport(Wnd, Point(X, Y));
  except
    Json := ErrorReport(ExceptionText);
  end;
  SendReply(ReplyWnd, Json);
end;

function RequestReply(Wnd: HWND; const Request: string): string;
begin
  try
    Result := HandleRequest(Wnd, RequestText(Request));
  except
    Result := ErrorReport(ExceptionText);
  end;
end;

procedure DelphiSpyRequest(Wnd: HWND; Request: PAnsiChar; ReplyWnd: HWND); stdcall;
var
  Json: string;
  Saved: TDeferredReply;
begin
  if TargetEnded then
  begin
    SendReply(ReplyWnd, TargetEndedReply);
    Exit;
  end;
  // Ops "idle" and "input" reply later, once the target is idle
  Saved := DeferredReply;
  DeferredReply := WindowReply(ReplyWnd);
  try
    try
      Json := RequestReply(Wnd, UTF8ToString(Request));
    except
      Json := ErrorReport(ExceptionText);
    end;
  finally
    DeferredReply := Saved;
  end;
  // Empty if the reply comes later
  if Json <> '' then
    SendReply(ReplyWnd, Json);
end;

initialization
  AdapterFramework := 'Vcl';
end.
