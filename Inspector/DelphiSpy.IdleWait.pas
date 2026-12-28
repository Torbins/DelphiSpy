unit DelphiSpy.IdleWait;

{ Op "idle": replies once the target has processed what it had to do and
  become idle, for UI automation, which must not send input while the
  application is still busy with the previous one. "Idle" is what the
  framework means by it: its message loop found no message waiting and
  called Application.OnIdle (VCL: TApplication.Idle, FireMonkey:
  TApplication.DoIdle) -- or, in a WinAPI dialog loop that never calls
  it, found no message waiting and waited for one (see below).

  The reply comes later, from the target's GUI thread, through DeferredReply:
  through DelphiSpyInject.exe, which gets a "pending" reply at once (a
  WM_COPYDATA with DelphiSpyCopyDataPendingMagic) and keeps waiting, or over
  the network (DelphiSpy.ServerCore), where the client waits for the reply
  with the request's id. Meanwhile:

  - A message is posted to a message-only window of the inspector. It comes
    after everything already in the queue that Windows hands out first
    (sent and posted messages), and once it is received, the next idle
    means that the queue was empty after it: input too, which comes after
    posted messages.
  - Application.OnIdle is wrapped by a link that calls the application's
    handler, then counts the idle. Only an idle that began after the message
    was received counts: one whose handler is running when the message
    arrives (handlers that call Application.ProcessMessages) does not. The
    reply is sent when that handler returns, so whatever the application
    does in OnIdle (updating actions...) is done too. Links nested in each
    other (an application that chains to the link it found) count once.
  - A timer every CheckInterval ms gives up waiters past their "timeout"
    (reply with "timeout":true), and wraps OnIdle again if the application
    assigned it anew (a TApplicationEvents created meanwhile).

  - A second idle signal, for loops that never call OnIdle: the same timer
    firing after the posted message was received. A WM_TIMER is generated
    only when the thread's queue is empty and the thread is waiting for a
    message (GetMessage/WaitMessage), so the tick means the loop reached
    that wait, with everything queued before the posted message already
    handled; in TApplication.Idle that wait follows OnIdle, so this never
    fires before the handler returned. Loops invoked through WinAPI run
    their own nested user32 loop, which dispatches our message-only
    window's messages but never calls TApplication.HandleMessage, so
    OnIdle never fires there (a VCL TForm.ShowModal loop does call
    HandleMessage, and is caught by the link above): dialogs
    (MessageBox, DialogBox, the common dialogs) and popup menus
    (TrackPopupMenu, including TPopupMenu.Popup). Such a loop that waits
    for messages is caught by the timer; one that polls the queue (a
    window being moved) is not, and neither is a loop that never waits.

  Once no one waits, OnIdle gets its handler back, unless the application
  assigned another since; a link is never freed, since the application may
  have kept it to chain to. The application object is reached by RTTI (its
  OnIdle property), so this works for the VCL with and without packages and
  for FireMonkey alike.

  Not idle in this sense: a modal loop that polls the queue without
  waiting (a window being moved), or input not delivered to the thread yet. }

interface

uses
  Winapi.Windows, System.SysUtils, System.JSON;

type
  // How the reply to a request is sent once it is ready, after the request
  // was handled: through DelphiSpyInject.exe to its reply window, or over
  // the network by DelphiSpy.ServerCore
  TDeferredReply = record
    Send: TProc<string>;
    // Tells the caller that the reply comes later; may be nil
    Pending: TProc;
    function CanDefer: Boolean;
  end;

var
  // How the request being handled can be replied to later; empty if it can't
  DeferredReply: TDeferredReply;

// The deferred reply to the reply window of DelphiSpyInject.exe
// (DelphiSpyRequest), which is told that it comes later
function WindowReply(ReplyWnd: HWND): TDeferredReply;
// Op "idle", with "timeout" in ms: starts the wait and returns '', the reply
// coming through DeferredReply; or returns an error reply. App is the
// target's TApplication, or nil.
function IdleReply(Request: TJSONObject; App: TObject): string;
// Starts a wait for Target (the TApplication) to be idle and tells Reply
// that its reply comes later, or sends it the error reply. The idle reply
// gets the pairs of Extra (owned), and its error messages start with Doing
// ('The input was posted, but t'; '' for 'T').
procedure StartIdleWait(Target: TObject; const Reply: TDeferredReply; Timeout: Int64; Extra: TJSONObject;
  const Doing: string);
// The TApplication that owns one of Forms (as Application.CreateForm makes
// it), or nil
function ApplicationOf(const Forms: TArray<TObject>): TObject;


implementation

uses
  Winapi.Messages, System.Classes, System.Rtti, System.TypInfo, System.Generics.Collections,
  DelphiSpy.Protocol, DelphiSpy.Target, DelphiSpy.Report;

const
  WM_DELPHISPY_IDLE = WM_APP + $5350;
  CheckTimer = 1;
  CheckInterval = 100;
  DefaultTimeout = 10000;

type
  TIdleEvent = procedure(Sender: TObject; var Done: Boolean) of object;

  // Wraps the OnIdle handler that was assigned when it was made
  TIdleLink = class
    Original: TMethod;
    procedure Idle(Sender: TObject; var Done: Boolean);
  end;

  TWaiter = class
    Id: Cardinal;
    Send: TProc<string>;
    Started, Deadline: UInt64;
    // The posted message arrived, when IdleCount was Mark
    Received: Boolean;
    Mark: Int64;
    // Added to the reply; the start of its error messages
    Extra: TJSONObject;
    Doing: string;
    destructor Destroy; override;
  end;

var
  Finalized: Boolean;
  Context: TRttiContext;
  Window: HWND;
  App: TObject;
  Waiters: TList<TWaiter>;
  Links: TList<TIdleLink>;
  // The link assigned to OnIdle, while someone waits
  Active: TIdleLink;
  // Idles begun; Depth: links running
  IdleCount: Int64;
  Depth: Integer;
  NextId: Cardinal;

destructor TWaiter.Destroy;
begin
  Extra.Free;
  inherited;
end;

{ OnIdle }

function OnIdleProperty(Obj: TObject): TRttiProperty;
var
  ObjType: TRttiType;
begin
  Result := nil;
  if Obj = nil then
    Exit;
  ObjType := Context.GetType(Obj.ClassType);
  if ObjType <> nil then
    Result := ObjType.GetProperty('OnIdle');
  if (Result <> nil) and ((Result.PropertyType = nil) or (Result.PropertyType.TypeKind <> tkMethod) or
    not Result.IsReadable or not Result.IsWritable) then
    Result := nil;
end;

function GetOnIdle: TMethod;
begin
  Result := Default(TMethod);
  OnIdleProperty(App).GetValue(App).ExtractRawData(@Result);
end;

procedure SetOnIdle(const Method: TMethod);
var
  Prop: TRttiProperty;
  Value: TValue;
begin
  Prop := OnIdleProperty(App);
  TValue.Make(@Method, Prop.PropertyType.Handle, Value);
  Prop.SetValue(App, Value);
end;

function LinkMethod(Link: TIdleLink): TMethod;
begin
  Result.Code := @TIdleLink.Idle;
  Result.Data := Link;
end;

function SameMethod(const A, B: TMethod): Boolean;
begin
  Result := (A.Code = B.Code) and (A.Data = B.Data);
end;

// Makes sure a link of ours is OnIdle
procedure Install;
var
  Current: TMethod;
  Link, Item: TIdleLink;
begin
  Current := GetOnIdle;
  if (Active <> nil) and SameMethod(Current, LinkMethod(Active)) then
    Exit;
  // A link of an earlier wait that wraps this handler, or a new one
  Link := nil;
  for Item in Links do
    if SameMethod(Item.Original, Current) then
      Link := Item;
  if Link = nil then
  begin
    Link := TIdleLink.Create;
    Link.Original := Current;
    Links.Add(Link);
  end;
  SetOnIdle(LinkMethod(Link));
  Active := Link;
end;

// Gives OnIdle back its handler, unless the application assigned another
procedure Uninstall;
begin
  if Active = nil then
    Exit;
  try
    if SameMethod(GetOnIdle, LinkMethod(Active)) then
      SetOnIdle(Active.Original);
  finally
    Active := nil;
  end;
end;

{ Waiters }

procedure Reply(Waiter: TWaiter; const Json: string);
begin
  Waiters.Remove(Waiter);
  if Waiters.Count = 0 then
  begin
    KillTimer(Window, CheckTimer);
    try
      Uninstall;
    except
      // The reply must go out anyway
    end;
  end;
  try
    Waiter.Send(Json);
  finally
    Waiter.Free;
  end;
end;

function Elapsed(Waiter: TWaiter): Int64;
begin
  Result := GetTickCount64 - Waiter.Started;
end;

procedure AddExtra(Waiter: TWaiter; Obj: TJSONObject);
var
  Pair: TJSONPair;
begin
  if Waiter.Extra <> nil then
    for Pair in Waiter.Extra do
      Obj.AddPair(Pair.Clone as TJSONPair);
end;

procedure ReplyIdle(Waiter: TWaiter);
var
  Obj: TJSONObject;
begin
  Obj := TJSONObject.Create;
  try
    AddBool(Obj, 'ok', True);
    AddExtra(Waiter, Obj);
    AddBool(Obj, 'idle', True);
    AddInt(Obj, 'waitedMs', Elapsed(Waiter));
    Reply(Waiter, Obj.ToJSON);
  finally
    Obj.Free;
  end;
end;

procedure ReplyTimeout(Waiter: TWaiter);
var
  Obj: TJSONObject;
begin
  Obj := TJSONObject.Create;
  try
    AddBool(Obj, 'ok', False);
    if Waiter.Received then
      AddStr(Obj, 'error', Format('%she target did not become idle within %d ms.',
        [Waiter.Doing, Waiter.Deadline - Waiter.Started]))
    else
      AddStr(Obj, 'error', Format('%she target did not become idle within %d ms: its message loop didn''t ' +
        'even get to the message DelphiSpy posted.', [Waiter.Doing, Waiter.Deadline - Waiter.Started]));
    AddExtra(Waiter, Obj);
    AddBool(Obj, 'timeout', True);
    AddBool(Obj, 'messageReceived', Waiter.Received);
    AddInt(Obj, 'waitedMs', Elapsed(Waiter));
    Reply(Waiter, Obj.ToJSON);
  finally
    Obj.Free;
  end;
end;

// An idle begun as the Seq-th has ended. Replies go out with SendMessage, and
// a request for another wait may come in meanwhile: Waiters may change.
procedure IdleEnded(Seq: Int64);
var
  Waiter: TWaiter;
begin
  for Waiter in Waiters.ToArray do
    if Waiters.Contains(Waiter) and Waiter.Received and (Seq > Waiter.Mark) then
      ReplyIdle(Waiter);
end;

procedure TIdleLink.Idle(Sender: TObject; var Done: Boolean);
var
  Outer: Boolean;
  Seq: Int64;
begin
  if Finalized then
  begin
    if Original.Code <> nil then
      TIdleEvent(Original)(Sender, Done);
    Exit;
  end;
  Outer := Depth = 0;
  Seq := 0;
  if Outer then
  begin
    Inc(IdleCount);
    Seq := IdleCount;
  end;
  Inc(Depth);
  try
    if Original.Code <> nil then
      TIdleEvent(Original)(Sender, Done);
  finally
    Dec(Depth);
    if Outer then
      try
        IdleEnded(Seq);
      except
        // Not into the application's idle handling
      end;
  end;
end;

{ The window }

function FindWaiter(Id: Cardinal): TWaiter;
begin
  for Result in Waiters do
    if Result.Id = Id then
      Exit;
  Result := nil;
end;

procedure CheckWaiters;
var
  Waiter: TWaiter;
  Now: UInt64;
begin
  Now := GetTickCount64;
  for Waiter in Waiters.ToArray do
    if Waiters.Contains(Waiter) then
    begin
      if Now >= Waiter.Deadline then
        ReplyTimeout(Waiter)
      else if Waiter.Received then
        // The timer ticked after the posted message was handled: the
        // queue was empty and the loop waited for a message, which is
        // idle even in a WinAPI dialog loop that never calls OnIdle
        // (see the header). OnIdle, where it runs, ran before that wait.
        ReplyIdle(Waiter);
    end;
  if Waiters.Count > 0 then
    Install;
end;

function IdleWndProc(Wnd: HWND; Msg: UINT; WParam: WPARAM; LParam: LPARAM): LRESULT; stdcall;
var
  Waiter: TWaiter;
begin
  if Finalized then
    Exit(DefWindowProc(Wnd, Msg, WParam, LParam));
  Result := 0;
  try
    case Msg of
      WM_DELPHISPY_IDLE:
        begin
          Waiter := FindWaiter(Cardinal(WParam));
          if Waiter <> nil then
          begin
            Waiter.Received := True;
            // An idle that is running now (its handler called
            // ProcessMessages) began before: it doesn't count
            Waiter.Mark := IdleCount;
          end;
        end;
      WM_TIMER:
        if WParam = CheckTimer then
          CheckWaiters;
    else
      Result := DefWindowProc(Wnd, Msg, WParam, LParam);
    end;
  except
    // Never into the target's message dispatch
  end;
end;

function IdleClassName: string;
begin
  Result := Format('DelphiSpyIdleWait%p', [Pointer(HInstance)]);
end;

procedure CreateIdleWindow;
var
  WndClass: TWndClass;
begin
  if (Window <> 0) and IsWindow(Window) then
    Exit;
  FillChar(WndClass, SizeOf(WndClass), 0);
  WndClass.lpfnWndProc := @IdleWndProc;
  WndClass.hInstance := HInstance;
  WndClass.lpszClassName := PChar(IdleClassName);
  Winapi.Windows.RegisterClass(WndClass);
  Window := CreateWindowEx(0, PChar(IdleClassName), nil, 0, 0, 0, 0, 0, HWND_MESSAGE, 0, HInstance, nil);
  if Window = 0 then
    RaiseLastOSError;
end;

{ Requests }

function TDeferredReply.CanDefer: Boolean;
begin
  Result := Assigned(Send);
end;

procedure SendPending(ReplyWnd: HWND);
var
  Data: TCopyDataStruct;
  Res: DWORD_PTR;
begin
  Data.dwData := DelphiSpyCopyDataPendingMagic;
  Data.cbData := 0;
  Data.lpData := nil;
  SendMessageTimeout(ReplyWnd, WM_COPYDATA, 0, LPARAM(@Data), SMTO_ABORTIFHUNG, DelphiSpyReplyTimeout, @Res);
end;

function WindowReply(ReplyWnd: HWND): TDeferredReply;
begin
  Result.Send :=
    procedure(Json: string)
    begin
      SendReply(ReplyWnd, Json);
    end;
  Result.Pending :=
    procedure
    begin
      SendPending(ReplyWnd);
    end;
end;

function ApplicationOf(const Forms: TArray<TObject>): TObject;
var
  Form: TObject;
  Owner: TComponent;
begin
  for Form in Forms do
    if IsKindOf(Form, TComponent) then
    begin
      Owner := TComponent(Form).Owner;
      while Owner <> nil do
      begin
        if IsKindOfName(Owner, 'TApplication') then
          Exit(Owner);
        Owner := Owner.Owner;
      end;
    end;
  Result := nil;
end;

procedure StartIdleWait(Target: TObject; const Reply: TDeferredReply; Timeout: Int64; Extra: TJSONObject;
  const Doing: string);
var
  Waiter: TWaiter;
  Prefix: string;
begin
  Waiter := nil;
  Prefix := Doing;
  if Prefix = '' then
    Prefix := 'T';
  try
    if Timeout < 0 then
      Timeout := 0;
    if Target = nil then
      raise Exception.Create('Cannot wait for the target to be idle: its Application object wasn''t found ' +
        '(no form is owned by it).');
    if OnIdleProperty(Target) = nil then
      raise Exception.CreateFmt('Cannot wait for the target to be idle: %s has no OnIdle property that RTTI ' +
        'can reach.', [Target.ClassName]);
    if (App <> Target) and (Waiters.Count > 0) then
      raise Exception.Create('Cannot wait for the target to be idle: another wait is under way for another ' +
        'Application object.');
    App := Target;
    CreateIdleWindow;

    Inc(NextId);
    Waiter := TWaiter.Create;
    Waiter.Id := NextId;
    Waiter.Send := Reply.Send;
    Waiter.Extra := Extra;
    Extra := nil;
    Waiter.Doing := Prefix;
    Waiter.Started := GetTickCount64;
    Waiter.Deadline := Waiter.Started + UInt64(Timeout);
    Waiters.Add(Waiter);
    Install;
    SetTimer(Window, CheckTimer, CheckInterval, nil);
    if not PostMessage(Window, WM_DELPHISPY_IDLE, Waiter.Id, 0) then
      RaiseLastOSError;
  except
    Extra.Free;
    if Waiter <> nil then
    begin
      Waiters.Remove(Waiter);
      Waiter.Free;
      if Waiters.Count = 0 then
        try
          Uninstall;
        except
        end;
    end;
    if Doing <> '' then
      Reply.Send(ErrorReport(Doing + ExceptionText))
    else
      Reply.Send(ErrorReport(ExceptionText));
    Exit;
  end;
  if Assigned(Reply.Pending) then
    Reply.Pending();
end;

function IdleReply(Request: TJSONObject; App: TObject): string;
begin
  if not DeferredReply.CanDefer then
    Exit(ErrorReport('Op "idle" needs a reply that can come later: through DelphiSpyInject.exe or ' +
      'DelphiSpy.Server.'));
  StartIdleWait(App, DeferredReply, Request.GetValue<Int64>('timeout', DefaultTimeout), nil, '');
  Result := '';
end;

initialization
  Context := TRttiContext.Create;
  Waiters := TList<TWaiter>.Create;
  Links := TList<TIdleLink>.Create;
finalization
  // The target ends (DelphiSpy.SelfFinalize). Links stay: the application
  // may still call them, and they only pass the call on now.
  Finalized := True;
  if Window <> 0 then
  begin
    SetWindowLongPtr(Window, GWLP_WNDPROC, LONG_PTR(@DefWindowProc));
    DestroyWindow(Window);
  end;
end.
