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
  DelphiSpy.RttiAccess, DelphiSpy.VclRttiProperties, DelphiSpy.ControlPath, DelphiSpy.IdleWait, DelphiSpy.Input;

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

// GetParentForm(Ctrl, True)
function TopParentForm(Ctrl: TObject): TObject;
var
  Parent: TObject;
begin
  Parent := ParentOf(Ctrl);
  while Parent <> nil do
  begin
    Ctrl := Parent;
    Parent := ParentOf(Ctrl);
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
    var
      I: Integer;
    begin
      SetLength(Result, ChildCount(Obj));
      for I := 0 to High(Result) do
        Result[I] := ChildAt(Obj, I);
    end;
  Result.Parent :=
    function(Obj: TObject): TObject
    begin
      Result := ParentOf(Obj);
    end;
end;

{ Naming }

function DisplayName(C: TObject): string;
begin
  if TComponent(C).Name <> '' then
    Result := TComponent(C).Name
  else
    Result := '<' + C.ClassName + '>';
end;

// Visual nesting: Form.Panel.Frame.Panel.Control
function ParentPath(C: TObject): string;
begin
  Result := DisplayName(C);
  C := ParentOf(C);
  while C <> nil do
  begin
    Result := DisplayName(C) + '.' + Result;
    C := ParentOf(C);
  end;
end;

// Direct children, for DelphiSpy to browse the parent tree; their addresses
// work in requests
function ChildrenJson(C: TObject): TJSONArray;
var
  Child: TObject;
  Item: TJSONObject;
  I: Integer;
begin
  Result := TJSONArray.Create;
  for I := 0 to ChildCount(C) - 1 do
  begin
    Child := ChildAt(C, I);
    if Child = nil then
      Continue;
    Item := TJSONObject.Create;
    AddStr(Item, 'name', TComponent(Child).Name);
    AddStr(Item, 'className', Child.ClassName);
    AddStr(Item, 'address', AddressText(Child));
    AddBool(Item, 'visible', IsVisible(Child));
    AddBool(Item, 'enabled', IsEnabled(Child));
    AddInt(Item, 'childCount', ChildCount(Child));
    Result.AddElement(Item);
  end;
end;

function ParentsJson(C: TObject): TJSONArray;
var
  Item: TJSONObject;
  Handle: HWND;
begin
  Result := TJSONArray.Create;
  C := ParentOf(C);
  while C <> nil do
  begin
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
    C := ParentOf(C);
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
    Result.AddPair('process', ProcessJson(Ctrl));
    Result.AddPair('window', WindowJson(Wnd));
    Result.AddPair('control', ControlJson(Ctrl, Mapping));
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
  Report: TJSONObject;
begin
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

  function Search(Root: TObject): TObject;
  var
    I: Integer;
    Child: TObject;
  begin
    if Pointer(Root) = Address then
      Exit(Root);
    for I := 0 to ChildCount(Root) - 1 do
    begin
      Child := ChildAt(Root, I);
      if Child = nil then
        Continue;
      Result := Search(Child);
      if Result <> nil then
        Exit;
    end;
    Result := nil;
  end;

var
  Form, Parent: TObject;
begin
  if Root <> nil then
  begin
    Parent := ParentOf(Root);
    while Parent <> nil do
    begin
      Root := Parent;
      Parent := ParentOf(Root);
    end;
    Result := Search(Root);
    if Result <> nil then
      Exit;
  end;
  for Form in TargetForms do
  begin
    Result := Search(Form);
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
begin
  Result := Default(TInputTarget);
  Result.Ctrl := Ctrl;
  Result.Enabled := True;
  Result.Visible := True;
  C := Ctrl;
  while C <> nil do
  begin
    Result.Enabled := Result.Enabled and IsEnabled(C);
    Result.Visible := Result.Visible and IsVisible(C);
    C := ParentOf(C);
  end;
  // A graphic control gets the mouse through its parent's window
  C := Ctrl;
  while (C <> nil) and (WindowHandle(C) = 0) do
    C := ParentOf(C);
  if C <> nil then
  begin
    Result.MouseWnd := WindowHandle(C);
    Mapping.Init(GetAncestor(Result.MouseWnd, GA_ROOT));
    Result.Center := PhysicalScreenRect(Ctrl, Mapping).CenterPoint;
  end;
  Result.Focus :=
    procedure
    begin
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
      if Result = 0 then
        Result := GetFocus;
      if Result = 0 then
        Result := InputTarget(Ctrl).MouseWnd;
    end;
  Result.App := ApplicationOf(TargetForms);
end;

function ControlWindow(Ctrl: TObject; Fallback: HWND): HWND;
begin
  while Ctrl <> nil do
  begin
    Result := WindowHandle(Ctrl);
    if Result <> 0 then
      Exit;
    Ctrl := ParentOf(Ctrl);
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
  Root, Ctrl: TObject;
  PathMatches: Integer;
begin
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
    if SameText(Op, 'pick') then
      Exit(PickReply(Request));
    // DelphiSpyRequest handles it, if it comes through the injector
    if SameText(Op, 'idle') then
      Exit(ErrorReport(IdleOverNetworkError));
    if not SameText(Op, 'get') and not SameText(Op, 'set') and not SameText(Op, 'children') and
      not SameText(Op, 'value') and not SameText(Op, 'input') then
      Exit(ErrorReport(Format('Unknown request op "%s"; use "get", "set", "value", "children", "input", ' +
        '"idle", "forms" or "pick".', [Op])));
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

    if SameText(Op, 'input') then
      Exit(InputReply(InputTarget(Ctrl), Request));

    if SameText(Op, 'value') then
      Exit(ValueReply(Ctrl, Request));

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
      Result := SetMember(Ctrl, Request, Changed);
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
begin
  RequestReplyWnd := ReplyWnd;
  try
    // Replies later, once the target is idle
    if HandleIdleRequest(RequestText(UTF8ToString(Request)), ReplyWnd,
      function: TObject
      begin
        Result := ApplicationOf(TargetForms);
      end) then
      Exit;
    Json := HandleRequest(Wnd, RequestText(UTF8ToString(Request)));
  except
    Json := ErrorReport(ExceptionText);
  end;
  RequestReplyWnd := 0;
  // Empty if the reply comes later (op "input")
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

end.
