unit DelphiSpy.VclRttiInspector;

{ The inspector of VCL targets built without runtime packages, the
  counterpart of DelphiSpy.Inspector (which the package inspectors and
  DelphiSpy.Server link). It runs inside the target, on the GUI thread that
  owns the picked window, and has the same exports and requests (get, set,
  value, children, forms, pick, by address or by path) and the same
  reports.

  It links no VCL unit. The target links the VCL statically, so a VCL of the
  inspector's own would be a second copy, whose code, run on the target's
  controls, would see its own Screen, Application and styles. Instead it
  reaches the target's controls through their RTTI (DelphiSpy.RttiAccess),
  like DelphiSpy.FmxInspector does for FireMonkey, and tells their classes by
  name (DelphiSpy.Target.IsKindOfName). Getters, setters and methods are the
  target's own code.

  - A control is found from its window through the window property that the
    VCL gives every window it creates ('Delphi' + process id), forms by
    enumerating the process' windows (parentless windowed controls).
  - Parent, ControlCount, Controls[], Visible, Enabled, BoundsRect and Action
    are public properties; window handles are read from TWinControl.FHandle,
    so that no handle is created. Texts come from WM_GETTEXT, sent through
    the control's WindowProc as TControl.Perform does.
  - Graphic controls are picked with the target's TWinControl.ControlAtPos.
  - The control's members are those of the package inspector; the protected
    TControl and TWinControl properties are read-only
    (DelphiSpy.VclRttiProperties).
  - Adapters (DelphiSpy.Adapters) extend the tree as in the package
    inspector (DelphiSpy.ElementReport); their expressions run on the
    target's objects through the target's RTTI.

  CheckTarget makes sure that the target's VCL is the one of the inspector's
  Delphi version, by the sizes of TControl and TWinControl
  (ControlInstanceSize, WinControlInstanceSize), which change between
  versions. }

interface

uses
  Winapi.Windows;

procedure DelphiSpyInspect(Wnd: HWND; X, Y: Integer; ReplyWnd: HWND); stdcall;
procedure DelphiSpyRequest(Wnd: HWND; Request: PAnsiChar; ReplyWnd: HWND); stdcall;
function DelphiSpyProbe(Wnd: HWND): BOOL; stdcall;

implementation

uses
  System.Types, System.SysUtils, System.Classes, System.Rtti, System.JSON, System.Generics.Collections,
  DelphiSpy.Members, DelphiSpy.Target, DelphiSpy.MemoryManager, DelphiSpy.Report,
  DelphiSpy.RttiAccess, DelphiSpy.VclRttiProperties, DelphiSpy.ControlPath, DelphiSpy.IdleWait, DelphiSpy.Input,
  DelphiSpy.Adapters, DelphiSpy.ElementReport;

// TControl.InstanceSize and TWinControl.InstanceSize of the VCL of this
// Delphi version
{$IF CompilerVersion = 34}
const
  ControlInstanceSize = {$IFDEF WIN64}808{$ELSE}468{$ENDIF};
  WinControlInstanceSize = {$IFDEF WIN64}1192{$ELSE}684{$ENDIF};
{$ELSEIF CompilerVersion = 35}
const
  ControlInstanceSize = {$IFDEF WIN64}808{$ELSE}468{$ENDIF};
  WinControlInstanceSize = {$IFDEF WIN64}1200{$ELSE}692{$ENDIF};
{$ELSEIF CompilerVersion = 36}
const
  ControlInstanceSize = {$IFDEF WIN64}824{$ELSE}476{$ENDIF};
  WinControlInstanceSize = {$IFDEF WIN64}1240{$ELSE}716{$ENDIF};
{$ELSEIF CompilerVersion = 37}
const
  ControlInstanceSize = {$IFDEF WIN64}832{$ELSE}484{$ENDIF};
  WinControlInstanceSize = {$IFDEF WIN64}1256{$ELSE}732{$ENDIF};
{$ELSE}
  {$MESSAGE FATAL 'Add the sizes of TControl and TWinControl of this Delphi version.'}
{$IFEND}

{ The target's controls }

function IsWinControl(Obj: TObject): Boolean;
begin
  Result := IsKindOfName(Obj, 'TWinControl');
end;

function ParentOf(C: TObject): TObject;
begin
  Result := PropObject(C, 'Parent');
end;

function ChildCount(C: TObject): Integer;
begin
  if IsWinControl(C) then
    Result := PropInt(C, 'ControlCount', 0)
  else
    Result := 0;
end;

function ChildAt(C: TObject; Index: Integer): TObject;
begin
  Result := IndexedObject(C, 'Controls', Index);
end;

// TWinControl.WindowHandle: 0 if the control has no window (yet), or isn't
// windowed
function WindowHandle(C: TObject): HWND;
var
  P: Pointer;
begin
  Result := 0;
  if (C <> nil) and IsWinControl(C) then
  begin
    P := FieldPtr(C, 'FHandle');
    if P <> nil then
      Result := HWND(PNativeUInt(P)^);
  end;
end;

function IsVisible(C: TObject): Boolean;
begin
  Result := PropBool(C, 'Visible', True);
end;

function IsEnabled(C: TObject): Boolean;
begin
  Result := PropBool(C, 'Enabled', True);
end;

// False, with a message, when Ctrl isn't a VCL control of this inspector's
// Delphi version. Registers the protected properties with the target's types.
function CheckTarget(Ctrl: TObject; out Error: string): Boolean;
var
  Control, WinControl: TClass;
begin
  if not CheckRtl(Ctrl, Error) then
    Exit(False);
  Control := AncestorNamed(Ctrl, 'TControl');
  if Control = nil then
  begin
    Error := Format('%s is not a VCL control: it doesn''t inherit from TControl.', [Ctrl.ClassName]);
    Exit(False);
  end;
  WinControl := AncestorNamed(Ctrl, 'TWinControl');
  if OwnRtl and ((Control.InstanceSize <> ControlInstanceSize) or
    ((WinControl <> nil) and (WinControl.InstanceSize <> WinControlInstanceSize))) then
  begin
    if WinControl = nil then
      Error := Format('The target''s VCL doesn''t match the inspector''s (Delphi %.1f): its TControl has %d ' +
        'bytes, the inspector''s %d. The target may be built with another Delphi version.',
        [CompilerVersion, Control.InstanceSize, ControlInstanceSize])
    else
      Error := Format('The target''s VCL doesn''t match the inspector''s (Delphi %.1f): its TControl and ' +
        'TWinControl have %d and %d bytes, the inspector''s %d and %d. The target may be built with another ' +
        'Delphi version.', [CompilerVersion, Control.InstanceSize, WinControl.InstanceSize, ControlInstanceSize,
        WinControlInstanceSize]);
    Exit(False);
  end;
  if WinControl <> nil then
    RegisterTargetProps(Ctrl);
  Result := True;
end;

// The VCL control of Wnd, or nil. Check it with CheckTarget before use.
function FindTargetControl(Wnd: HWND): TObject;
var
  Atom: TAtom;
  Pid: DWORD;
  P: Pointer;
begin
  Result := nil;
  if (Wnd = 0) or (GetWindowThreadProcessId(Wnd, Pid) = 0) or (Pid <> GetCurrentProcessId) then
    Exit;
  // Vcl.Controls sets this property for every window it creates, in every module
  Atom := GlobalFindAtom(PChar(Format('Delphi%.8X', [GetCurrentProcessId])));
  if Atom = 0 then
    Exit;
  P := Pointer(GetProp(Wnd, MakeIntAtom(Atom)));
  if (P <> nil) and LooksLikeObject(P) and IsWinControl(TObject(P)) then
    Result := TObject(P);
end;

// The VCL control of Wnd or of its nearest parent window that has one
function WindowControl(Wnd: HWND): TObject;
begin
  Result := nil;
  while (Wnd <> 0) and (Result = nil) do
  begin
    Result := FindTargetControl(Wnd);
    if Result = nil then
      Wnd := GetParent(Wnd);
  end;
end;

function CollectForm(Wnd: HWND; List: TList<TObject>): BOOL; stdcall;
var
  Ctrl: TObject;
  Error: string;
begin
  try
    Ctrl := FindTargetControl(Wnd);
    if (Ctrl <> nil) and CheckTarget(Ctrl, Error) and (ParentOf(Ctrl) = nil) then
      List.Add(Ctrl);
  except
    // Not into EnumWindows
  end;
  Result := True;
end;

// The target's forms: all parentless windowed controls that pass CheckTarget
function TargetForms: TArray<TObject>;
var
  List: TList<TObject>;
begin
  List := TList<TObject>.Create;
  try
    EnumWindows(@CollectForm, LPARAM(List));
    Result := List.ToArray;
  finally
    List.Free;
  end;
end;

// The target's tree, which DelphiSpy.ElementReport extends with what adapters
// add
function FrameworkTree: TFrameworkTree;
begin
  Result.Parent :=
    function(Obj: TObject): TObject
    begin
      Result := ParentOf(Obj);
    end;
  Result.Children :=
    function(Obj: TObject): TArray<TObject>
    var
      I: Integer;
      Child: TObject;
    begin
      Result := nil;
      for I := 0 to ChildCount(Obj) - 1 do
      begin
        Child := ChildAt(Obj, I);
        if Child <> nil then
          Result := Result + [Child];
      end;
    end;
  Result.IsControl :=
    function(Obj: TObject): Boolean
    begin
      Result := IsKindOfName(Obj, 'TControl');
    end;
end;

// The parent in the tree that reports show: a control's Parent, else the one
// an adapter gives it; an element's owner
function NodeParent(Obj: TObject): TObject;
begin
  Result := NodeParentOf(FrameworkTree, Obj);
end;

// A control's parent control
function ParentControl(Ctrl: TObject): TObject;
begin
  Result := NodeParent(Ctrl);
  if IsElement(Result) then
    Result := nil;
end;

// The children in the tree that reports show: with the controls and the
// virtual elements that adapters add
function NodeChildren(Obj: TObject): TArray<TObject>;
begin
  Result := NodeChildrenOf(FrameworkTree, Obj);
end;

function NodeChildCount(Obj: TObject): Integer;
begin
  Result := Length(NodeChildren(Obj));
end;

// GetParentForm(Ctrl, True), through the parents that adapters give
function TopParentForm(Ctrl: TObject): TObject;
var
  Parent: TObject;
  Depth: Integer;
begin
  Parent := NodeParent(Ctrl);
  Depth := 0;
  while (Parent <> nil) and (Depth < MaxTreeDepth) do
  begin
    Ctrl := Parent;
    Parent := NodeParent(Ctrl);
    Inc(Depth);
  end;
  if IsKindOfName(Ctrl, 'TCustomForm') then
    Result := Ctrl
  else
    Result := nil;
end;

// The forms and their controls, for paths (DelphiSpy.ControlPath)
function VclTree: TPathTree;
begin
  Result.Forms :=
    function: TArray<TObject>
    begin
      Result := TargetForms;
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

function DisplayName(C: TObject): string;
begin
  if IsElement(C) then
    Result := ElementDisplayName(TVirtualElement(C))
  else if TComponent(C).Name <> '' then
    Result := TComponent(C).Name
  else
    Result := '<' + C.ClassName + '>';
end;

// Visual nesting: Form.Panel.Frame.Panel.Control
function ParentPath(C: TObject): string;
var
  Depth: Integer;
begin
  Result := DisplayName(C);
  C := NodeParent(C);
  Depth := 0;
  while (C <> nil) and (Depth < MaxTreeDepth) do
  begin
    Result := DisplayName(C) + '.' + Result;
    C := NodeParent(C);
    Inc(Depth);
  end;
end;

// Direct children, for DelphiSpy to browse the parent tree; their addresses
// work in requests
function ChildrenJson(C: TObject): TJSONArray;
var
  Child: TObject;
  Item: TJSONObject;
begin
  Result := TJSONArray.Create;
  for Child in NodeChildren(C) do
  begin
    if IsElement(Child) then
    begin
      Result.AddElement(ElementChildJson(TVirtualElement(Child), NodeChildCount(Child)));
      Continue;
    end;
    Item := TJSONObject.Create;
    AddStr(Item, 'name', TComponent(Child).Name);
    AddStr(Item, 'className', Child.ClassName);
    AddStr(Item, 'address', AddressText(Child));
    AddBool(Item, 'visible', IsVisible(Child));
    AddBool(Item, 'enabled', IsEnabled(Child));
    AddInt(Item, 'childCount', NodeChildCount(Child));
    Result.AddElement(Item);
  end;
end;

function ParentsJson(C: TObject): TJSONArray;
var
  Item: TJSONObject;
  Handle: HWND;
  Depth: Integer;
begin
  Result := TJSONArray.Create;
  C := NodeParent(C);
  Depth := 0;
  while (C <> nil) and (Depth < MaxTreeDepth) do
  begin
    Inc(Depth);
    if IsElement(C) then
    begin
      // A row, for a cell
      Item := ElementParentJson(TVirtualElement(C));
      Item.AddPair('children', ChildrenJson(C));
      Result.AddElement(Item);
      C := NodeParent(C);
      Continue;
    end;
    Item := TJSONObject.Create;
    AddStr(Item, 'name', TComponent(C).Name);
    AddStr(Item, 'className', C.ClassName);
    AddStr(Item, 'kind', ComponentKind(TComponent(C)));
    AddStr(Item, 'address', AddressText(C));
    AddBool(Item, 'visible', IsVisible(C));
    AddBool(Item, 'enabled', IsEnabled(C));
    Handle := WindowHandle(C);
    if Handle <> 0 then
      AddInt(Item, 'hwnd', Handle);
    Item.AddPair('children', ChildrenJson(C));
    Result.AddElement(Item);
    C := NodeParent(C);
  end;
end;

function PhysicalScreenRect(Ctrl: TObject; const Mapping: TDpiMapping): TRect;
var
  R: TRect;
  Handle, ParentHandle: HWND;
begin
  Handle := WindowHandle(Ctrl);
  ParentHandle := WindowHandle(ParentOf(Ctrl));
  if Handle <> 0 then
    GetWindowRect(Handle, R)
  else if (ParentHandle <> 0) and PropRect(Ctrl, 'BoundsRect', R) then
  begin
    ClientToScreen(ParentHandle, R.TopLeft);
    ClientToScreen(ParentHandle, R.BottomRight);
  end
  else
    Exit(Rect(0, 0, 0, 0));
  Result.TopLeft := Mapping.ToPhysical(R.TopLeft);
  Result.BottomRight := Mapping.ToPhysical(R.BottomRight);
end;

// A point of a control's client area in logical screen coordinates, and back:
// through its window, or for a graphic control its parent's
function HostToScreen(Host: TObject; P: TPoint): TPoint;
var
  R: TRect;
begin
  if (WindowHandle(Host) = 0) and PropRect(Host, 'BoundsRect', R) then
  begin
    P.Offset(R.Left, R.Top);
    Host := ParentOf(Host);
  end;
  Result := P;
  ClientToScreen(WindowHandle(Host), Result);
end;

function ScreenToHost(Host: TObject; P: TPoint): TPoint;
var
  R: TRect;
begin
  if (WindowHandle(Host) = 0) and PropRect(Host, 'BoundsRect', R) then
  begin
    ScreenToClient(WindowHandle(ParentOf(Host)), P);
    P.Offset(-R.Left, -R.Top);
  end
  else
    ScreenToClient(WindowHandle(Host), P);
  Result := P;
end;

// An element's bounds on the screen, in physical coordinates; its control's
// if it has none
function ElementScreenRect(E: TVirtualElement; const Mapping: TDpiMapping): TRect;
begin
  if not E.HasBounds then
    Exit(PhysicalScreenRect(E.Host, Mapping));
  Result.TopLeft := Mapping.ToPhysical(HostToScreen(E.Host, E.Bounds.TopLeft));
  Result.BottomRight := Mapping.ToPhysical(HostToScreen(E.Host, E.Bounds.BottomRight));
end;

// The report of a virtual element (DelphiSpy.Adapters)
function ElementReportJson(E: TVirtualElement; const Mapping: TDpiMapping): TJSONObject;
var
  Parts: TElementParts;
  Form: TObject;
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
    Parts.Form := ComponentJson(TComponent(Form));
    AddStr(Parts.Form, 'caption', ControlText(Form));
    AddStr(Parts.Form, 'module', ClassModuleName(Form.ClassType));
  end;
  Result := ElementJson(E, Parts);
end;

function ControlJson(Ctrl: TObject; const Mapping: TDpiMapping): TJSONObject;
var
  Form, Action: TObject;
  FormObj, Bounds: TJSONObject;
  Hint: string;
  Handle: HWND;
begin
  Result := TJSONObject.Create;
  AddStr(Result, 'name', TComponent(Ctrl).Name);
  AddStr(Result, 'className', Ctrl.ClassName);
  AddStr(Result, 'unitName', Ctrl.UnitName);
  AddStr(Result, 'module', ModulePath(ModuleOf(Ctrl.ClassType)));
  // Identifies the control in requests
  AddStr(Result, 'address', AddressText(Ctrl));
  AddStr(Result, 'path', ComponentPath(TComponent(Ctrl)));
  AddStr(Result, 'parentPath', ParentPath(Ctrl));
  Result.AddPair('paths', ControlPathsJson(VclTree, Ctrl));
  AddStr(Result, 'text', Shorten(ControlText(Ctrl)));
  if not PropString(Ctrl, 'Hint', Hint) then
    Hint := '';
  AddStr(Result, 'hint', Shorten(Hint));
  AddBool(Result, 'visible', IsVisible(Ctrl));
  AddBool(Result, 'enabled', IsEnabled(Ctrl));
  AddInt(Result, 'tag', TComponent(Ctrl).Tag);
  AddBool(Result, 'isWinControl', IsWinControl(Ctrl));
  Handle := WindowHandle(Ctrl);
  if Handle <> 0 then
    AddInt(Result, 'hwnd', Handle);

  Bounds := TJSONObject.Create;
  AddInt(Bounds, 'left', PropInt(Ctrl, 'Left', 0));
  AddInt(Bounds, 'top', PropInt(Ctrl, 'Top', 0));
  AddInt(Bounds, 'width', PropInt(Ctrl, 'Width', 0));
  AddInt(Bounds, 'height', PropInt(Ctrl, 'Height', 0));
  Result.AddPair('bounds', Bounds);
  Result.AddPair('screenRect', RectJson(PhysicalScreenRect(Ctrl, Mapping)));

  Form := TopParentForm(Ctrl);
  if Form <> nil then
  begin
    FormObj := ComponentJson(TComponent(Form));
    AddStr(FormObj, 'caption', ControlText(Form));
    AddStr(FormObj, 'module', ClassModuleName(Form.ClassType));
    Result.AddPair('form', FormObj);
  end;

  Action := PropObject(Ctrl, 'Action');
  if IsKindOf(Action, TBasicAction) then
    Result.AddPair('action', ActionJson(TBasicAction(Action)));

  Result.AddPair('owners', OwnersJson(TComponent(Ctrl)));
  Result.AddPair('parents', ParentsJson(Ctrl));
  Result.AddPair('children', ChildrenJson(Ctrl));
  Result.AddPair('classHierarchy', ClassHierarchyJson(Ctrl.ClassType));
  AddProperties(Result, Ctrl);
end;

// Ctrl may be nil (the forms reply)
function ProcessJson(Ctrl: TObject): TJSONObject;
begin
  Result := TJSONObject.Create;
  AddInt(Result, 'pid', GetCurrentProcessId);
  AddStr(Result, 'exe', ParamStr(0));
  AddStr(Result, 'framework', 'VCL');
  // The module that links the target's VCL: the exe, or a DLL with its own VCL
  if Ctrl <> nil then
    AddStr(Result, 'vclModule', ClassModuleName(AncestorNamed(Ctrl, 'TControl')));
  AddStr(Result, 'memoryManager', MemoryManagerText);
end;

// Wnd is reported as "window": a window on the thread that owns Ctrl, for
// DelphiSpy to send requests to
function NewReport(Ctrl: TObject; Wnd: HWND): TJSONObject;
var
  Mapping: TDpiMapping;
begin
  Mapping.Init(GetAncestor(Wnd, GA_ROOT));
  Result := TJSONObject.Create;
  try
    AddBool(Result, 'ok', True);
    AddStr(Result, 'inspector', InspectorText);
    if IsElement(Ctrl) then
      Result.AddPair('process', ProcessJson(TVirtualElement(Ctrl).Host))
    else
      Result.AddPair('process', ProcessJson(Ctrl));
    Result.AddPair('window', WindowJson(Wnd));
    if IsElement(Ctrl) then
      Result.AddPair('control', ElementReportJson(TVirtualElement(Ctrl), Mapping))
    else
      Result.AddPair('control', ControlJson(Ctrl, Mapping));
    AddAdapterErrors(Result);
  except
    Result.Free;
    raise;
  end;
end;

// The control at P (Parent's client coordinates) among Parent's children, last
// first, visible ones only; for when ControlAtPos can't be called
function ChildAtPos(Parent: TObject; const P: TPoint): TObject;
var
  I: Integer;
  Child, Deeper: TObject;
  R: TRect;
begin
  for I := ChildCount(Parent) - 1 downto 0 do
  begin
    Child := ChildAt(Parent, I);
    if (Child = nil) or not IsVisible(Child) or not PropRect(Child, 'BoundsRect', R) or not R.Contains(P) then
      Continue;
    Deeper := ChildAtPos(Child, Point(P.X - R.Left, P.Y - R.Top));
    if Deeper <> nil then
      Exit(Deeper);
    Exit(Child);
  end;
  Result := nil;
end;

// TWinControl.ControlAtPos(Pos, True, True, True) of the target, at the
// logical screen point Pt
function ControlAtPoint(Found: TObject; Pt: TPoint): TObject;
var
  Value: TValue;
begin
  ScreenToClient(WindowHandle(Found), Pt);
  try
    Value := InvokeMethod(Found, 'ControlAtPos', [TValue.From<TPoint>(Pt), True, True, True]);
    if Value.IsObject then
      Result := Value.AsObject
    else
      Result := nil;
  except
    Result := ChildAtPos(Found, Pt);
  end;
end;

function BuildReport(Wnd: HWND; const ScreenPt: TPoint): string;
var
  Mapping: TDpiMapping;
  Found, Ctrl, Child: TObject;
  Element: TVirtualElement;
  Report: TJSONObject;
begin
  RefreshAdapters;
  Mapping.Init(GetAncestor(Wnd, GA_ROOT));

  // Child windows that aren't VCL controls (combo box edits, in-place editors)
  // belong to the nearest VCL parent
  Found := WindowControl(Wnd);
  if Found = nil then
    Exit(ErrorReport(Format('Window $%x is not a VCL control.', [NativeUInt(Wnd)])));
  if not CheckTarget(Found, Result) then
    Exit(ErrorReport(Result));

  // Graphic controls (TLabel, TSpeedButton, TImage...) have no window of their own
  Ctrl := Found;
  Child := ControlAtPoint(Found, Mapping.ToLogical(ScreenPt));
  if Child <> nil then
    Ctrl := Child;

  // The part of the control that an adapter knows (a toolbar button)
  if HasElements(Ctrl) then
  begin
    Element := ElementAt(Ctrl, ScreenToHost(Ctrl, Mapping.ToLogical(ScreenPt)));
    if Element <> nil then
      Ctrl := Element;
  end;

  Report := NewReport(Ctrl, Wnd);
  try
    if Ctrl <> Found then
      AddStr(Report, 'resolvedFrom', ComponentPath(TComponent(Found)));
    Result := Report.ToJSON;
  finally
    Report.Free;
  end;
end;

{ Requests }

// Finds the control at Address among the live controls, so that an address
// from an old report is never dereferenced. Searches the window tree of Root
// (the control of the window the request was sent to) first, then every form.
function FindLiveControl(Address: Pointer; Root: TObject): TObject;

  // Also the virtual elements and the controls that adapters add, read again
  function Search(Root: TObject; Depth: Integer): TObject;
  var
    Child: TObject;
  begin
    if Pointer(Root) = Address then
      Exit(Root);
    if Depth < MaxTreeDepth then
      for Child in NodeChildren(Root) do
      begin
        Result := Search(Child, Depth + 1);
        if Result <> nil then
          Exit;
      end;
    Result := nil;
  end;

var
  Form, Parent: TObject;
  Depth: Integer;
begin
  if Root <> nil then
  begin
    Parent := ParentControl(Root);
    Depth := 0;
    while (Parent <> nil) and (Depth < MaxTreeDepth) do
    begin
      Root := Parent;
      Parent := ParentControl(Root);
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
function InputTarget(Ctrl: TObject): TInputTarget;
var
  C: TObject;
  Mapping: TDpiMapping;
  Depth: Integer;
begin
  Result := Default(TInputTarget);
  Result.Ctrl := Ctrl;
  Result.Enabled := True;
  Result.Visible := True;
  C := Ctrl;
  Depth := 0;
  while (C <> nil) and (Depth < MaxTreeDepth) do
  begin
    Result.Enabled := Result.Enabled and IsEnabled(C);
    // Some controls show their windows themselves (DevExpress' bars), with
    // Visible False
    Result.Visible := Result.Visible and (IsVisible(C) or ((WindowHandle(C) <> 0) and
      IsWindowVisible(WindowHandle(C))));
    C := ParentControl(C);
    Inc(Depth);
  end;
  // A graphic control gets the mouse through its parent's window
  C := Ctrl;
  while (C <> nil) and (WindowHandle(C) = 0) do
    C := ParentControl(C);
  if C <> nil then
  begin
    Result.MouseWnd := WindowHandle(C);
    Mapping.Init(GetAncestor(Result.MouseWnd, GA_ROOT));
    Result.Center := PhysicalScreenRect(Ctrl, Mapping).CenterPoint;
  end;
  Result.Focus :=
    procedure
    var
      Handle: HWND;
    begin
      // Focusing the control would close the in-place editor that has the
      // focus inside it
      Handle := WindowHandle(Ctrl);
      if (Handle <> 0) and ((GetFocus = Handle) or IsChild(Handle, GetFocus)) then
        Exit;
      // AsBoolean would compare with the inspector's own Boolean type
      if IsWinControl(Ctrl) and (InvokeMethod(Ctrl, 'CanFocus', []).AsOrdinal <> 0) then
        InvokeMethod(Ctrl, 'SetFocus', []);
    end;
  Result.KeyWindow :=
    function: HWND
    var
      Target, Active: TObject;
    begin
      Target := Ctrl;
      // Keys for a form go to its active control
      if IsKindOfName(Target, 'TCustomForm') then
      begin
        Active := PropObject(Target, 'ActiveControl');
        if Active <> nil then
          Target := Active;
      end;
      Result := WindowHandle(Target);
      // A window inside the control that has the focus: a grid's in-place
      // editor
      if (Result <> 0) and IsChild(Result, GetFocus) then
        Result := GetFocus;
      if Result = 0 then
        Result := GetFocus;
      if Result = 0 then
        Result := InputTarget(Ctrl).MouseWnd;
    end;
  Result.App := ApplicationOf(TargetForms);
end;

// An element gets the mouse at its center, through its control's window
function InputTargetOfElement(E: TVirtualElement): TInputTarget;
var
  Host: TInputTarget;
  Mapping: TDpiMapping;
  R: TRect;
begin
  Host := InputTarget(E.Host);
  R := Rect(0, 0, 0, 0);
  if Host.MouseWnd <> 0 then
  begin
    Mapping.Init(GetAncestor(Host.MouseWnd, GA_ROOT));
    R := ElementScreenRect(E, Mapping);
  end;
  Result := ElementInputTarget(E, Host, R);
end;

function ControlWindow(Ctrl: TObject; Fallback: HWND): HWND;
begin
  if IsElement(Ctrl) then
    Ctrl := TVirtualElement(Ctrl).Host;
  while Ctrl <> nil do
  begin
    Result := WindowHandle(Ctrl);
    if Result <> 0 then
      Exit;
    Ctrl := ParentControl(Ctrl);
  end;
  Result := Fallback;
end;

// The target's forms, to browse a target that DelphiSpy can't drag the finder onto
function FormsReply: string;
var
  Reply, Item: TJSONObject;
  List: TJSONArray;
  Form: TObject;
  Handle: HWND;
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
      AddStr(Item, 'name', TComponent(Form).Name);
      AddStr(Item, 'className', Form.ClassName);
      AddStr(Item, 'kind', ComponentKind(TComponent(Form)));
      AddStr(Item, 'caption', Shorten(ControlText(Form)));
      AddStr(Item, 'address', AddressText(Form));
      AddBool(Item, 'visible', IsVisible(Form));
      AddBool(Item, 'enabled', IsEnabled(Form));
      Handle := WindowHandle(Form);
      if Handle <> 0 then
        AddInt(Item, 'hwnd', Handle);
      AddInt(Item, 'childCount', NodeChildCount(Form));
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
  Root, Ctrl, Props: TObject;
  Element: TVirtualElement;
  PathMatches: Integer;
begin
  RefreshAdapters;
  Root := WindowControl(Wnd);
  if (Root <> nil) and not CheckTarget(Root, Result) then
    Exit(ErrorReport(Result));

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
      Exit(IdleReply(Request, ApplicationOf(TargetForms)));
    if SameText(Op, 'input') and (RequestHwnd(Request, Wnd) or Request.GetValue<Boolean>('topmost', False)) then
    begin
      if Wnd = 0 then
        Wnd := TopmostWindow;
      if (Wnd = 0) or not OwnWindow(Wnd) then
        Exit(ErrorReport('Op "input" needs a window of this process: "hwnd" of op "windows", or "topmost": true.'));
      Exit(InputReply(RawWindowInputTarget(Wnd, ApplicationOf(TargetForms)), Request));
    end;
    if not SameText(Op, 'get') and not SameText(Op, 'set') and not SameText(Op, 'children') and
      not SameText(Op, 'value') and not SameText(Op, 'input') and not SameText(Op, 'eval') then
      Exit(ErrorReport(Format('Unknown request op "%s"; use "get", "set", "value", "children", "input", ' +
        '"eval", "idle", "forms", "windows" or "pick".', [Op])));
    // With "path", "address" is optional: the control the path starts at
    Ctrl := nil;
    if TryStrToUInt64(Request.GetValue<string>('address', ''), Address) then
    begin
      Ctrl := FindLiveControl(Pointer(NativeUInt(Address)), Root);
      if Ctrl = nil then
        Exit(ErrorReport('The control no longer exists (it may have been destroyed). Pick it again.'));
    end
    else if Request.GetValue<string>('path', '') = '' then
      Exit(ErrorReport('The request needs "address", the control.address of a report, or "path".'));
    if not ResolveRequestPath(VclTree, Request, Ctrl, PathMatches, Result) then
      Exit;

    // A virtual element shows, and edits, the properties of its object
    Element := nil;
    Props := Ctrl;
    if IsElement(Ctrl) then
    begin
      Element := TVirtualElement(Ctrl);
      Props := Element.Source;
    end;

    if SameText(Op, 'input') then
      if Element <> nil then
        Exit(InputReply(InputTargetOfElement(Element), Request))
      else
        Exit(InputReply(InputTarget(Ctrl), Request));

    if SameText(Op, 'eval') then
      Exit(EvalReply(Ctrl, Request));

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
        AddStr(Report, 'address', AddressText(Ctrl));
        if PathMatches > 0 then
          AddInt(Report, 'pathMatches', PathMatches);
        Report.AddPair('children', ChildrenJson(Ctrl));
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

    Report := NewReport(Ctrl, ControlWindow(Ctrl, Wnd));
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

{ Exports }

procedure DelphiSpyInspect(Wnd: HWND; X, Y: Integer; ReplyWnd: HWND); stdcall;
var
  Json: string;
begin
  try
    Json := BuildReport(Wnd, Point(X, Y));
  except
    Json := ErrorReport(ExceptionText);
  end;
  SendReply(ReplyWnd, Json);
end;

procedure DelphiSpyRequest(Wnd: HWND; Request: PAnsiChar; ReplyWnd: HWND); stdcall;
var
  Json: string;
  Saved: TDeferredReply;
begin
  // Ops "idle" and "input" reply later, once the target is idle
  Saved := DeferredReply;
  DeferredReply := WindowReply(ReplyWnd);
  try
    try
      Json := HandleRequest(Wnd, RequestText(UTF8ToString(Request)));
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

function DelphiSpyProbe(Wnd: HWND): BOOL; stdcall;
var
  Ctrl: TObject;
  Error: string;
begin
  try
    Ctrl := WindowControl(Wnd);
    Result := (Ctrl <> nil) and CheckTarget(Ctrl, Error);
  except
    Result := False;
  end;
end;

initialization
  AdapterFramework := 'Vcl';
end.
