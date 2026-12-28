unit DelphiSpy.Input;

{ Op "input": simple input to a control, for UI automation. Runs in the
  target, on its GUI thread, and posts to the control's window the messages
  that real input would bring:

    "click": "left" | "right" | "middle" | "double"
             WM_MOUSEMOVE, then the button's down and up messages (for
             "double" also WM_LBUTTONDBLCLK and up), at the control's center
             or at "x", "y" (physical screen coordinates). A graphic control
             (TLabel, TSpeedButton) gets them through its parent's window, a
             FireMonkey control through its form's. FireMonkey of Delphi
             10.4 takes the point of mouse messages from the cursor, so its
             inspector has the form's MouseMove, MouseDown and MouseUp called
             instead, in order with the other input (TInputTarget.MouseCall).
    "text":  "..."  WM_CHAR for each character (line breaks as Enter), to
             the control, which is focused first, or to the window inside
             it that has the focus (a grid's in-place editor).
    "keys":  "Ctrl+S", "Tab Tab Enter", "Alt+F4", "Shift+Home Delete"
             WM_KEYDOWN and WM_KEYUP (WM_SYSKEYDOWN, WM_SYSKEYUP with Alt) for
             each key of a chord, chords separated by spaces; to the focused
             control, as TranslateMessage turns them into characters.

  Posted messages need neither the foreground nor the mouse, so this works
  while the target is in the background, and on a locked or disconnected
  session. Modifier and mouse button states are what GetKeyState returns
  while the messages are processed: steps posted to a window of the
  inspector, in order with the input, set them (SetKeyboardState) and clear
  them again.

  A control that is hidden or disabled (or whose parent is) gets no input,
  as with real input; "force": true sends it anyway. With "wait" (true by
  default), the reply comes once the input has been processed and the target
  is idle again (DelphiSpy.IdleWait, "timeout" in ms); with "wait": false, as
  soon as the messages are posted.

  Op "input" also takes a window, not a control: "hwnd" of op "windows",
  or "topmost": true for the topmost window of the process
  (RawWindowInputTarget). That reaches WinAPI dialogs (#32770) and popup
  menus (#32768), which are not VCL or FMX controls. }

interface

uses
  Winapi.Windows, System.SysUtils, System.Types, System.JSON;

type
  // What an inspector knows of the control to send input to
  TInputTarget = record
    Ctrl: TObject;
    // How messages name the target; its class name if empty
    Name: string;
    // Gets the mouse messages
    MouseWnd: HWND;
    // The control's center, in physical screen coordinates
    Center: TPoint;
    Enabled, Visible: Boolean;
    // Focuses the control; may be nil
    Focus: TProc;
    // Gets the keys and characters, once focused
    KeyWindow: TFunc<HWND>;
    // The TApplication, for waiting until idle
    App: TObject;
    // Mouse input goes to the child window at the point instead of MouseWnd
    // (a dialog's buttons are children; DefDlgProc does not forward mouse
    // messages to them)
    ResolveChild: Boolean;
    // Instead of posting mouse messages to MouseWnd, posted steps call it with
    // each message and the point in MouseWnd's client coordinates, in order
    // with the other input; may be nil. For frameworks that don't take the
    // point from the messages (FireMonkey of Delphi 10.4 reads the cursor).
    MouseCall: TProc<UINT, TPoint>;
  end;

// A target that is a window, not a VCL or FMX control: a WinAPI dialog
// (#32770), a popup menu (#32768), or any other window of the process.
// Mouse input goes to the window at the given point; keys and text go to
// the focused window inside it, if there is one, else to the window
// itself, which its modal loop routes to the right place
function RawWindowInputTarget(Wnd: HWND; App: TObject): TInputTarget;

// Op "input": posts the input and returns the reply, or '' if the reply
// comes later (DelphiSpy.IdleWait.DeferredReply)
function InputReply(const Target: TInputTarget; Request: TJSONObject): string;

implementation

uses
  Winapi.Messages, System.Classes, System.Generics.Collections, DelphiSpy.Report, DelphiSpy.IdleWait,
  DelphiSpy.Target;

const
  // WParam: a virtual key, LParam: 1 down, 0 up
  WM_DELPHISPY_KEYSTATE = WM_APP + $5351;
  WM_DELPHISPY_MOUSECALL = WM_APP + $5352;
  DefaultTimeout = 10000;
  DpiAwarenessPerMonitorV2 = THandle(-4);

type
  TSetThreadDpiAwarenessContext = function(Context: THandle): THandle; stdcall;

type
  TModifier = (mdCtrl, mdShift, mdAlt, mdWin);
  TModifiers = set of TModifier;

  TChord = record
    Modifiers: TModifiers;
    Key: Word;
  end;

  TKeyName = record
    Name: string;
    Key: Word;
  end;

const
  ModifierKeys: array[TModifier] of Word = (VK_CONTROL, VK_SHIFT, VK_MENU, VK_LWIN);
  KeyNames: array[0..42] of TKeyName = (
    (Name: 'Enter'; Key: VK_RETURN), (Name: 'Return'; Key: VK_RETURN), (Name: 'Tab'; Key: VK_TAB),
    (Name: 'Esc'; Key: VK_ESCAPE), (Name: 'Escape'; Key: VK_ESCAPE), (Name: 'Space'; Key: VK_SPACE),
    (Name: 'Backspace'; Key: VK_BACK), (Name: 'Back'; Key: VK_BACK), (Name: 'Delete'; Key: VK_DELETE),
    (Name: 'Del'; Key: VK_DELETE), (Name: 'Insert'; Key: VK_INSERT), (Name: 'Ins'; Key: VK_INSERT),
    (Name: 'Home'; Key: VK_HOME), (Name: 'End'; Key: VK_END), (Name: 'PageUp'; Key: VK_PRIOR),
    (Name: 'PgUp'; Key: VK_PRIOR), (Name: 'PageDown'; Key: VK_NEXT), (Name: 'PgDn'; Key: VK_NEXT),
    (Name: 'Left'; Key: VK_LEFT), (Name: 'Right'; Key: VK_RIGHT), (Name: 'Up'; Key: VK_UP),
    (Name: 'Down'; Key: VK_DOWN), (Name: 'Apps'; Key: VK_APPS), (Name: 'Menu'; Key: VK_APPS),
    (Name: 'Pause'; Key: VK_PAUSE), (Name: 'PrintScreen'; Key: VK_SNAPSHOT), (Name: 'CapsLock'; Key: VK_CAPITAL),
    (Name: 'NumLock'; Key: VK_NUMLOCK), (Name: 'ScrollLock'; Key: VK_SCROLL), (Name: 'Plus'; Key: VK_ADD),
    (Name: 'Minus'; Key: VK_SUBTRACT), (Name: 'Multiply'; Key: VK_MULTIPLY), (Name: 'Divide'; Key: VK_DIVIDE),
    (Name: 'Decimal'; Key: VK_DECIMAL), (Name: 'Num0'; Key: VK_NUMPAD0), (Name: 'Num1'; Key: VK_NUMPAD1),
    (Name: 'Num2'; Key: VK_NUMPAD2), (Name: 'Num3'; Key: VK_NUMPAD3), (Name: 'Num4'; Key: VK_NUMPAD4),
    (Name: 'Num5'; Key: VK_NUMPAD5), (Name: 'Num6'; Key: VK_NUMPAD6), (Name: 'Num7'; Key: VK_NUMPAD7),
    (Name: 'Num8'; Key: VK_NUMPAD8));

type
  TMouseCallStep = record
    Call: TProc<UINT, TPoint>;
    Msg: UINT;
    Point: TPoint;
  end;

var
  Finalized: Boolean;
  StateWindow: HWND;
  // The steps of MouseCall, by the id their messages carry
  MouseCallSteps: TDictionary<NativeUInt, TMouseCallStep>;
  NextMouseCallId: NativeUInt;

{ Key states }

// Sets the state of Key (and of its left-hand key, for the modifiers) in the
// thread's keyboard state, which GetKeyState reads
procedure SetKeyState(Key: Word; Down: Boolean);

  procedure SetOne(Keys: PByte; K: Word);
  begin
    if Down then
      PByte(NativeUInt(Keys) + K)^ := PByte(NativeUInt(Keys) + K)^ or $80
    else
      PByte(NativeUInt(Keys) + K)^ := PByte(NativeUInt(Keys) + K)^ and not $80;
  end;

var
  Keys: TKeyboardState;
begin
  if not GetKeyboardState(Keys) then
    Exit;
  SetOne(@Keys, Key);
  case Key of
    VK_CONTROL: SetOne(@Keys, VK_LCONTROL);
    VK_SHIFT: SetOne(@Keys, VK_LSHIFT);
    VK_MENU: SetOne(@Keys, VK_LMENU);
  end;
  SetKeyboardState(Keys);
end;

function StateWndProc(Wnd: HWND; Msg: UINT; WParam: WPARAM; LParam: LPARAM): LRESULT; stdcall;
var
  Step: TMouseCallStep;
begin
  if not Finalized and (Msg = WM_DELPHISPY_KEYSTATE) then
  begin
    SetKeyState(Word(WParam), LParam <> 0);
    Exit(0);
  end;
  if not Finalized and (Msg = WM_DELPHISPY_MOUSECALL) then
  begin
    if MouseCallSteps.TryGetValue(NativeUInt(WParam), Step) then
    begin
      MouseCallSteps.Remove(NativeUInt(WParam));
      try
        Step.Call(Step.Msg, Step.Point);
      except
        // As a window would swallow a message it can't handle
      end;
    end;
    Exit(0);
  end;
  Result := DefWindowProc(Wnd, Msg, WParam, LParam);
end;

function StateClassName: string;
begin
  Result := Format('DelphiSpyInputState%p', [Pointer(HInstance)]);
end;

procedure CreateStateWindow;
var
  WndClass: TWndClass;
begin
  if (StateWindow <> 0) and IsWindow(StateWindow) then
    Exit;
  FillChar(WndClass, SizeOf(WndClass), 0);
  WndClass.lpfnWndProc := @StateWndProc;
  WndClass.hInstance := HInstance;
  WndClass.lpszClassName := PChar(StateClassName);
  Winapi.Windows.RegisterClass(WndClass);
  StateWindow := CreateWindowEx(0, PChar(StateClassName), nil, 0, 0, 0, 0, 0, HWND_MESSAGE, 0, HInstance, nil);
  if StateWindow = 0 then
    RaiseLastOSError;
end;

{ Posting }

type
  TPoster = record
    Count: Integer;
    procedure Post(Wnd: HWND; Msg: UINT; WParam: WPARAM; LParam: LPARAM);
    // Takes effect when the messages posted before it have been processed
    procedure KeyState(Key: Word; Down: Boolean);
    // Calls Call(Msg, Point) when the messages posted before it have been
    // processed
    procedure MouseCall(const Call: TProc<UINT, TPoint>; Msg: UINT; const Point: TPoint);
  end;

procedure TPoster.Post(Wnd: HWND; Msg: UINT; WParam: WPARAM; LParam: LPARAM);
begin
  if not PostMessage(Wnd, Msg, WParam, LParam) then
    RaiseLastOSError;
  Inc(Count);
end;

procedure TPoster.KeyState(Key: Word; Down: Boolean);
begin
  if not PostMessage(StateWindow, WM_DELPHISPY_KEYSTATE, Key, Ord(Down)) then
    RaiseLastOSError;
end;

procedure TPoster.MouseCall(const Call: TProc<UINT, TPoint>; Msg: UINT; const Point: TPoint);
var
  Step: TMouseCallStep;
begin
  Step.Call := Call;
  Step.Msg := Msg;
  Step.Point := Point;
  Inc(NextMouseCallId);
  MouseCallSteps.Add(NextMouseCallId, Step);
  if not PostMessage(StateWindow, WM_DELPHISPY_MOUSECALL, NextMouseCallId, 0) then
  begin
    MouseCallSteps.Remove(NextMouseCallId);
    RaiseLastOSError;
  end;
  Inc(Count);
end;

function PointParam(const P: TPoint): LPARAM;
begin
  Result := LPARAM(Cardinal(Word(SmallInt(P.X))) or (Cardinal(Word(SmallInt(P.Y))) shl 16));
end;

// The window's client coordinates of a physical screen point
function ClientPoint(Wnd: HWND; const ScreenPt: TPoint): TPoint;
var
  Mapping: TDpiMapping;
begin
  Mapping.Init(GetAncestor(Wnd, GA_ROOT));
  Result := Mapping.ToLogical(ScreenPt);
  Winapi.Windows.ScreenToClient(Wnd, Result);
end;

procedure PostClick(var Poster: TPoster; Wnd: HWND; const ScreenPt: TPoint; const Button: string;
  const MouseCall: TProc<UINT, TPoint>);
var
  P: LPARAM;
  Pt: TPoint;
  Down, Up, Dbl, Flag: UINT;
  Key: Word;

  procedure Send(Msg: UINT; WParam: WPARAM);
  begin
    if Assigned(MouseCall) then
      Poster.MouseCall(MouseCall, Msg, Pt)
    else
      Poster.Post(Wnd, Msg, WParam, P);
  end;

begin
  if SameText(Button, 'left') or SameText(Button, 'double') or (Button = '') then
  begin
    Down := WM_LBUTTONDOWN; Up := WM_LBUTTONUP; Dbl := WM_LBUTTONDBLCLK; Flag := MK_LBUTTON; Key := VK_LBUTTON;
  end
  else if SameText(Button, 'right') then
  begin
    Down := WM_RBUTTONDOWN; Up := WM_RBUTTONUP; Dbl := 0; Flag := MK_RBUTTON; Key := VK_RBUTTON;
  end
  else if SameText(Button, 'middle') then
  begin
    Down := WM_MBUTTONDOWN; Up := WM_MBUTTONUP; Dbl := 0; Flag := MK_MBUTTON; Key := VK_MBUTTON;
  end
  else
    raise EArgumentException.CreateFmt('Unknown "click": "%s"; use "left", "right", "middle" or "double".',
      [Button]);
  Pt := ClientPoint(Wnd, ScreenPt);
  P := PointParam(Pt);
  Send(WM_MOUSEMOVE, 0);
  Poster.KeyState(Key, True);
  Send(Down, Flag);
  Poster.KeyState(Key, False);
  Send(Up, 0);
  if SameText(Button, 'double') then
  begin
    Poster.KeyState(Key, True);
    Send(Dbl, Flag);
    Poster.KeyState(Key, False);
    Send(Up, 0);
  end;
end;

procedure PostText(var Poster: TPoster; Wnd: HWND; const Text: string);
var
  I: Integer;
begin
  I := 1;
  while I <= Length(Text) do
  begin
    if Text[I] = #13 then
    begin
      Poster.Post(Wnd, WM_CHAR, 13, 1);
      if (I < Length(Text)) and (Text[I + 1] = #10) then
        Inc(I);
    end
    else if Text[I] = #10 then
      Poster.Post(Wnd, WM_CHAR, 13, 1)
    else
      Poster.Post(Wnd, WM_CHAR, Ord(Text[I]), 1);
    Inc(I);
  end;
end;

function KeyByName(const Name: string; out Key: Word; out Shifted: Boolean): Boolean;
var
  Item: TKeyName;
  N: Integer;
  Scan: SmallInt;
begin
  Shifted := False;
  for Item in KeyNames do
    if SameText(Item.Name, Name) then
    begin
      Key := Item.Key;
      Exit(True);
    end;
  // F1..F24
  if (Length(Name) >= 2) and CharInSet(Name[1], ['F', 'f']) and TryStrToInt(Copy(Name, 2, 2), N) and
    (N >= 1) and (N <= 24) then
  begin
    Key := VK_F1 + N - 1;
    Exit(True);
  end;
  if Length(Name) = 1 then
  begin
    if CharInSet(Name[1], ['A'..'Z', 'a'..'z', '0'..'9']) then
    begin
      Key := Ord(UpCase(Name[1]));
      Exit(True);
    end;
    // Punctuation, by the keyboard layout
    Scan := VkKeyScan(Name[1]);
    if Scan <> -1 then
    begin
      Key := Scan and $FF;
      Shifted := (Scan shr 8) and 1 <> 0;
      Exit(True);
    end;
  end;
  Result := False;
end;

function ParseKeys(const Keys: string): TArray<TChord>;
var
  Token, Part: string;
  Parts: TArray<string>;
  Chord: TChord;
  I: Integer;
  Shifted: Boolean;
begin
  Result := nil;
  for Token in Keys.Split([' '], TStringSplitOptions.ExcludeEmpty) do
  begin
    Chord := Default(TChord);
    // "Ctrl++" is Ctrl and the + key
    if Token = '+' then
      Parts := ['+']
    else if Token.EndsWith('++') then
      Parts := Copy(Token, 1, Length(Token) - 2).Split(['+']) + ['+']
    else
      Parts := Token.Split(['+']);
    for I := 0 to High(Parts) do
    begin
      Part := Trim(Parts[I]);
      if I < High(Parts) then
      begin
        if SameText(Part, 'Ctrl') or SameText(Part, 'Control') then
          Include(Chord.Modifiers, mdCtrl)
        else if SameText(Part, 'Shift') then
          Include(Chord.Modifiers, mdShift)
        else if SameText(Part, 'Alt') then
          Include(Chord.Modifiers, mdAlt)
        else if SameText(Part, 'Win') then
          Include(Chord.Modifiers, mdWin)
        else
          raise EArgumentException.CreateFmt('Unknown modifier "%s" in "%s"; use Ctrl, Shift, Alt or Win.',
            [Part, Token]);
      end
      else
      begin
        if not KeyByName(Part, Chord.Key, Shifted) then
          raise EArgumentException.CreateFmt('Unknown key "%s" in "%s". Keys are letters, digits, F1..F24, ' +
            'Enter, Tab, Esc, Space, Backspace, Delete, Insert, Home, End, PageUp, PageDown, Left, Right, Up, ' +
            'Down, Apps, or a character.', [Part, Token]);
        if Shifted then
          Include(Chord.Modifiers, mdShift);
      end;
    end;
    Result := Result + [Chord];
  end;
  if Result = nil then
    raise EArgumentException.Create('"keys" names no key.');
end;

function IsExtendedKey(Key: Word): Boolean;
begin
  Result := Key in [VK_INSERT, VK_DELETE, VK_HOME, VK_END, VK_PRIOR, VK_NEXT, VK_LEFT, VK_RIGHT, VK_UP,
    VK_DOWN, VK_DIVIDE, VK_NUMLOCK, VK_APPS, VK_LWIN, VK_RWIN, VK_SNAPSHOT];
end;

// The LParam of a key message
function KeyParam(Key: Word; Up, AltDown: Boolean): LPARAM;
var
  Value: Cardinal;
begin
  Value := 1 or ((MapVirtualKey(Key, MAPVK_VK_TO_VSC) and $FF) shl 16);
  if IsExtendedKey(Key) then
    Value := Value or (1 shl 24);
  if AltDown then
    Value := Value or (1 shl 29);
  if Up then
    Value := Value or $C0000000;
  Result := LPARAM(Value);
end;

procedure PostKeys(var Poster: TPoster; Wnd: HWND; const Keys: string);

  procedure PostKey(Key: Word; Up: Boolean; Modifiers: TModifiers);
  var
    Sys: Boolean;
    Msg: UINT;
  begin
    // Windows sends WM_SYSKEY* while Alt is down without Ctrl, and for Alt itself
    Sys := ((mdAlt in Modifiers) or (Key = VK_MENU)) and not (mdCtrl in Modifiers);
    if Up then
      if Sys then Msg := WM_SYSKEYUP else Msg := WM_KEYUP
    else
      if Sys then Msg := WM_SYSKEYDOWN else Msg := WM_KEYDOWN;
    Poster.KeyState(Key, not Up);
    Poster.Post(Wnd, Msg, Key, KeyParam(Key, Up, (mdAlt in Modifiers) and (Key <> VK_MENU) or
      (not Up and (Key = VK_MENU))));
  end;

var
  Chord: TChord;
  Modifier: TModifier;
  Held: TModifiers;
begin
  for Chord in ParseKeys(Keys) do
  begin
    Held := [];
    for Modifier := Low(TModifier) to High(TModifier) do
      if Modifier in Chord.Modifiers then
      begin
        PostKey(ModifierKeys[Modifier], False, Held);
        Include(Held, Modifier);
      end;
    PostKey(Chord.Key, False, Held);
    PostKey(Chord.Key, True, Held);
    for Modifier := High(TModifier) downto Low(TModifier) do
      if Modifier in Chord.Modifiers then
      begin
        Exclude(Held, Modifier);
        PostKey(ModifierKeys[Modifier], True, Held);
      end;
  end;
end;

{ The request }

function TargetName(const Target: TInputTarget): string;
begin
  if Target.Name <> '' then
    Result := Target.Name
  else
    Result := Target.Ctrl.ClassName;
end;

function RawWindowInputTarget(Wnd: HWND; App: TObject): TInputTarget;
var
  Buffer: array[0..255] of Char;
  ClassName: string;
  R: TRect;
  SetContext: TSetThreadDpiAwarenessContext;
  Old: THandle;
begin
  Result := Default(TInputTarget);
  Result.MouseWnd := Wnd;
  Result.ResolveChild := True;
  SetString(ClassName, Buffer, GetClassName(Wnd, Buffer, Length(Buffer)));
  Result.Name := ClassName;
  // The window itself only: a modal dialog's owner is disabled, which is
  // what makes it modal, and must not count against the dialog
  Result.Visible := IsWindowVisible(Wnd);
  Result.Enabled := IsWindowEnabled(Wnd);
  // The window's center in physical screen coordinates
  @SetContext := GetProcAddress(GetModuleHandle(user32), 'SetThreadDpiAwarenessContext');
  Old := 0;
  if Assigned(SetContext) then
    Old := SetContext(DpiAwarenessPerMonitorV2);
  try
    if GetWindowRect(Wnd, R) then
      Result.Center := Point((R.Left + R.Right) div 2, (R.Top + R.Bottom) div 2)
    else
      Result.Center := Point(0, 0);
  finally
    if Old <> 0 then
      SetContext(Old);
  end;
  Result.KeyWindow :=
    function: HWND
    begin
      Result := GetFocus;
      if (Result = 0) or not ((IsWindow(Wnd) and (Result = Wnd)) or IsChild(Wnd, Result)) then
        Result := Wnd;
    end;
  Result.App := App;
end;

function InputReply(const Target: TInputTarget; Request: TJSONObject): string;
var
  Poster: TPoster;
  Click, Text, Keys, Kind: string;
  HasClick, HasText, HasKeys, Force, Wait: Boolean;
  ScreenPt: TPoint;
  MouseTarget, Child, KeyWnd: HWND;
  Reply, Final: TJSONObject;
  FocusError: string;
  Pair: TJSONPair;
  Timeout: Int64;
begin
  HasClick := Request.TryGetValue<string>('click', Click);
  HasText := Request.TryGetValue<string>('text', Text);
  HasKeys := Request.TryGetValue<string>('keys', Keys);
  if Ord(HasClick) + Ord(HasText) + Ord(HasKeys) <> 1 then
    Exit(ErrorReport('Op "input" takes one of "click", "text" or "keys".'));
  Force := Request.GetValue<Boolean>('force', False);
  Wait := Request.GetValue<Boolean>('wait', True);
  Timeout := Request.GetValue<Int64>('timeout', DefaultTimeout);

  if not Force and not Target.Visible then
    Exit(ErrorReport(Format('%s is not visible (or a parent isn''t), so it gets no input; "force": true sends ' +
      'it anyway.', [TargetName(Target)])));
  if not Force and not Target.Enabled then
    Exit(ErrorReport(Format('%s is disabled (or a parent is), so it gets no input; "force": true sends it ' +
      'anyway.', [TargetName(Target)])));

  try
    CreateStateWindow;
    Poster := Default(TPoster);
    if HasClick then
    begin
      Kind := 'click';
      if Target.MouseWnd = 0 then
        Exit(ErrorReport(Format('%s has no window to send the mouse input to.', [TargetName(Target)])));
      ScreenPt := Target.Center;
      if Request.GetValue('x') <> nil then
        ScreenPt := Point(Request.GetValue<Integer>('x'), Request.GetValue<Integer>('y', ScreenPt.Y));
      MouseTarget := Target.MouseWnd;
      if Target.ResolveChild and (MouseTarget <> 0) then
      begin
        Child := ChildWindowFromPointEx(MouseTarget, ClientPoint(MouseTarget, ScreenPt),
          CWP_SKIPINVISIBLE or CWP_SKIPTRANSPARENT);
        if (Child <> 0) and (Child <> MouseTarget) then
          MouseTarget := Child;
      end;
      PostClick(Poster, MouseTarget, ScreenPt, Click, Target.MouseCall);
    end
    else
    begin
      if HasText then
        Kind := 'text'
      else
      begin
        Kind := 'keys';
        // Before anything is posted: a mistake in the keys posts nothing
        ParseKeys(Keys);
      end;
      // A control that can't be focused now still gets the keys
      FocusError := '';
      if Assigned(Target.Focus) then
        try
          Target.Focus();
        except
          FocusError := ExceptionText;
        end;
      KeyWnd := Target.KeyWindow();
      if KeyWnd = 0 then
        Exit(ErrorReport(Format('%s has no window to send the keys to.', [TargetName(Target)])));
      if HasText then
        PostText(Poster, KeyWnd, Text)
      else
        PostKeys(Poster, KeyWnd, Keys);
    end;
  except
    on E: EArgumentException do
      Exit(ErrorReport(E.Message));
  end;

  Reply := TJSONObject.Create;
  try
    AddStr(Reply, 'input', Kind);
    if Target.Ctrl <> nil then
      AddStr(Reply, 'address', AddressText(Target.Ctrl));
    if Target.MouseWnd <> 0 then
      AddInt(Reply, 'hwnd', Target.MouseWnd);
    AddInt(Reply, 'posted', Poster.Count);
    if FocusError <> '' then
      AddStr(Reply, 'focusError', FocusError);
    if Wait and DeferredReply.CanDefer then
    begin
      // The wait's message comes after the input: the reply, after the input
      // was processed and the target is idle again
      StartIdleWait(Target.App, DeferredReply, Timeout, Reply, 'The input was posted, but t');
      Reply := nil;
      Exit('');
    end;
    Final := TJSONObject.Create;
    try
      AddBool(Final, 'ok', True);
      for Pair in Reply do
        Final.AddPair(Pair.Clone as TJSONPair);
      Result := Final.ToJSON;
    finally
      Final.Free;
    end;
  finally
    Reply.Free;
  end;
end;

initialization
  MouseCallSteps := TDictionary<NativeUInt, TMouseCallStep>.Create;
finalization
  Finalized := True;
  if StateWindow <> 0 then
  begin
    SetWindowLongPtr(StateWindow, GWLP_WNDPROC, LONG_PTR(@DefWindowProc));
    DestroyWindow(StateWindow);
  end;
  MouseCallSteps.Free;
end.
