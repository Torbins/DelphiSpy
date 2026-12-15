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

  Op "idle" replies once the target is idle (DelphiSpy.IdleWait), within
  "timeout" ms, through DelphiSpyInject.exe only.
  Op "input" posts a click, text or keys to the control (DelphiSpy.Input),
  and replies once they were processed and the target is idle again.

  Two ops need no address: "forms" replies with "forms", the target's forms
  (parentless windowed controls), and "pick" reports the control at the
  mouse cursor, or at "x" and "y" (physical screen coordinates) if given.
  DelphiSpy uses them for targets it connects to over the network (DelphiSpy.Server),
  whose windows it can't drag the finder onto.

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
  DelphiSpy.Report, DelphiSpy.VclProperties, DelphiSpy.ControlPath, DelphiSpy.IdleWait, DelphiSpy.Input;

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

// GetParentForm(Ctrl, True)
function TopParentForm(Ctrl: TControl): TCustomForm;
begin
  while Ctrl.Parent <> nil do
    Ctrl := Ctrl.Parent;
  if IsKindOf(Ctrl, TCustomForm) then
    Result := TCustomForm(Ctrl)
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
    var
      I: Integer;
    begin
      Result := nil;
      if IsKindOf(Obj, TWinControl) then
      begin
        SetLength(Result, TWinControl(Obj).ControlCount);
        for I := 0 to High(Result) do
          Result[I] := TWinControl(Obj).Controls[I];
      end;
    end;
  Result.Parent :=
    function(Obj: TObject): TObject
    begin
      if IsKindOf(Obj, TControl) then
        Result := TControl(Obj).Parent
      else
        Result := nil;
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

// Visual nesting: Form.Panel.Frame.Panel.Control
function ParentPath(C: TControl): string;
begin
  Result := DisplayName(C);
  while C.Parent <> nil do
  begin
    C := C.Parent;
    Result := DisplayName(C) + '.' + Result;
  end;
end;

function ChildCount(C: TControl): Integer;
begin
  if IsKindOf(C, TWinControl) then
    Result := TWinControl(C).ControlCount
  else
    Result := 0;
end;

// Direct children, for DelphiSpy to browse the parent tree; their addresses
// work in requests
function ChildrenJson(C: TControl): TJSONArray;
var
  Child: TControl;
  Item: TJSONObject;
  I: Integer;
begin
  Result := TJSONArray.Create;
  for I := 0 to ChildCount(C) - 1 do
  begin
    Child := TWinControl(C).Controls[I];
    Item := TJSONObject.Create;
    AddStr(Item, 'name', Child.Name);
    AddStr(Item, 'className', Child.ClassName);
    AddStr(Item, 'address', AddressText(Child));
    AddBool(Item, 'visible', Child.Visible);
    AddBool(Item, 'enabled', Child.Enabled);
    AddInt(Item, 'childCount', ChildCount(Child));
    Result.AddElement(Item);
  end;
end;

function ParentsJson(C: TControl): TJSONArray;
var
  Item: TJSONObject;
begin
  Result := TJSONArray.Create;
  C := C.Parent;
  while C <> nil do
  begin
    Item := TJSONObject.Create;
    AddStr(Item, 'name', C.Name);
    AddStr(Item, 'className', C.ClassName);
    AddStr(Item, 'kind', ComponentKind(C));
    AddStr(Item, 'address', AddressText(C));
    AddBool(Item, 'visible', C.Visible);
    AddBool(Item, 'enabled', C.Enabled);
    if TWinControl(C).HandleAllocated then
      AddInt(Item, 'hwnd', TWinControl(C).Handle);
    Item.AddPair('children', ChildrenJson(C));
    Result.AddElement(Item);
    C := C.Parent;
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
function NewReport(Ctrl: TControl; Wnd: HWND): TJSONObject;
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

function BuildReport(Wnd: HWND; const ScreenPt: TPoint): string;
var
  Mapping: TDpiMapping;
  LogicalPt: TPoint;
  Found: TWinControl;
  Ctrl, Child: TControl;
  Report: TJSONObject;
begin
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

  Report := NewReport(Ctrl, Wnd);
  try
    if Ctrl <> Found then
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
function FindLiveControl(Address: Pointer; Root: TControl): TControl;

  function Search(Root: TControl): TControl;
  var
    I: Integer;
  begin
    if Pointer(Root) = Address then
      Exit(Root);
    if IsKindOf(Root, TWinControl) then
      for I := 0 to TWinControl(Root).ControlCount - 1 do
      begin
        Result := Search(TWinControl(Root).Controls[I]);
        if Result <> nil then
          Exit;
      end;
    Result := nil;
  end;

var
  Form: TWinControl;
begin
  if Root <> nil then
  begin
    while Root.Parent <> nil do
      Root := Root.Parent;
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
function InputTarget(Ctrl: TControl): TInputTarget;
var
  C: TControl;
  Mapping: TDpiMapping;
begin
  Result := Default(TInputTarget);
  Result.Ctrl := Ctrl;
  Result.Enabled := True;
  Result.Visible := True;
  C := Ctrl;
  while C <> nil do
  begin
    Result.Enabled := Result.Enabled and C.Enabled;
    Result.Visible := Result.Visible and C.Visible;
    C := C.Parent;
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
        TWinControl(Ctrl).SetFocus;
    end;
  Result.KeyWindow :=
    function: HWND
    var
      Target: TControl;
    begin
      Target := Ctrl;
      // Keys for a form go to its active control
      if IsKindOf(Target, TCustomForm) and (TCustomForm(Target).ActiveControl <> nil) then
        Target := TCustomForm(Target).ActiveControl;
      if IsKindOf(Target, TWinControl) and TWinControl(Target).HandleAllocated then
        Result := TWinControl(Target).Handle
      else
      begin
        Result := GetFocus;
        if Result = 0 then
          Result := InputTarget(Ctrl).MouseWnd;
      end;
    end;
  Result.App := Application;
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
  Ctrl: TControl;
  Found: TObject;
  PathMatches: Integer;
begin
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
    Found := Ctrl;
    if not ResolveRequestPath(VclTree, Request, Found, PathMatches, Result) then
      Exit;
    Ctrl := TControl(Found);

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
begin
  RequestReplyWnd := ReplyWnd;
  try
    // Replies later, once the target is idle
    if HandleIdleRequest(RequestText(UTF8ToString(Request)), ReplyWnd,
      function: TObject
      begin
        Result := Application;
      end) then
      Exit;
    Json := RequestReply(Wnd, UTF8ToString(Request));
  except
    Json := ErrorReport(ExceptionText);
  end;
  RequestReplyWnd := 0;
  // Empty if the reply comes later (op "input")
  if Json <> '' then
    SendReply(ReplyWnd, Json);
end;

end.
