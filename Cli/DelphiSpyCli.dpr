program DelphiSpyCli;

{ Command-line client of DelphiSpy: finds the target by process, form
  caption or class, process ID or screen point, runs the DelphiSpyInject.exe
  that matches the target's bitness (bin\x86 or bin\x64), and prints its JSON
  reply. Built as Win32.

  Usage: DelphiSpyCli.exe <target> [<action>] [<options>]

  Target:
    --process <name>          exe name of the process, with or without .exe
    --pid <id>                process ID
    --caption <text>          caption of a form
    --class <name>            class name of a form (TfrmMain)
    --at <x>,<y>              the control at a point, in physical screen pixels
    --select <path>           a control by a path like XPath (/frmMain//btnOk,
                              //TButton[@Caption='OK']; see
                              Inspector\DelphiSpy.ControlPath.pas): within the
                              form that --caption or --class choose, else
                              within every form of the process; within the
                              control of --address or --at if given. It needs
                              one of the other target options. Reports list paths that select
                              their control in control.paths.
  Names, captions and classes take the wildcards * and ? and are not case
  sensitive. --process, --caption and --class, or --pid, --caption and --class,
  can be combined; the target is the first form that matches all of them,
  visible forms first. --at stands alone, but for --select. If a path selects
  nothing in the first form or process, the next one is tried; if it selects
  more than one control, the first is the target and the reply has
  "pathMatches".

  Action (one; without one, the target's report is printed):
    --get <property>          prints the value of a property (Caption,
                              Font.Size, Panels[0].Text) as plain text, whole,
                              not as JSON; errors go to stderr
    --eval <expression>       prints the value of an expression on the
                              target, as adapters evaluate them (see
                              Inspector\DelphiSpy.Expr.pas), like --get:
                              "ViewInfo.RecordsViewInfo.Count"; Self is the
                              target (an element's item, with Object, Parent
                              and Host)
    --set <property>=<value>  sets a property
    --list                    the forms that match, in "forms"
    --children                the target's direct children
    --click, --right-click, --double-click
                              clicks the target (the center of the control,
                              or the point of --at)
    --type <text>             types text into the target
    --keys <keys>             presses keys: chords separated by spaces, keys
                              of a chord by +: "Ctrl+S", "Tab Tab Enter",
                              "Alt+F4", "Shift+Home Delete"
                              Input is posted as window messages from inside
                              the target (see Inspector\DelphiSpy.Input.pas):
                              no foreground or mouse needed. The reply comes
                              once the target processed it and is idle again
                              (within --wait-idle, or 10 s; exit code 3 if
                              not), or at once with --no-wait. A hidden or
                              disabled target gets no input, unless --force.
                              With --topmost, input goes to the target
                              process's topmost window instead of a control
                              (a WinAPI dialog or popup menu, not a control).
    --request <file | ->      each line of a UTF-8 file, or of stdin, is a JSON
                              request (see DelphiSpyRequest in
                              Inspector\DelphiSpy.Inspector.pas); "address" is
                              the target's unless the request names one. Each
                              reply is printed on a line.

  Options:
    --address <address>       acts on another control of the target's process:
                              the address of a control in an earlier report
                              (control.address, parents, children)
    --filter <text>           keeps, in the reports printed, the properties
                              whose path or value contains <text> (not case
                              sensitive), as the filter of DelphiSpy.exe does:
                              control.properties becomes a flat list of them,
                              members of object and record properties included
                              (Font.Size), and control.propertyFilter is <text>
    --wait-idle <ms>          first waits, up to <ms>, until the target has
                              processed its pending messages and input and
                              its Application.OnIdle ran (op "idle", see
                              Inspector\DelphiSpy.IdleWait.pas); then does the
                              action. Without an action, prints the reply of
                              the wait ("idle":true and "waitedMs").
    --pretty                  indents the JSON
    --timeout <ms>            how long the injector waits for the reply

  Exit code 0 means every reply has "ok":true; with --get, that the value was
  read. Exit code 3 means that the target didn't become idle within
  --wait-idle (the action is not done then), 2 that no arguments were given,
  1 any other error. }

{$APPTYPE CONSOLE}

uses
  Winapi.Windows,
  Winapi.TlHelp32,
  System.SysUtils,
  System.Classes,
  System.Types,
  System.IOUtils,
  System.JSON,
  System.Generics.Collections,
  System.Generics.Defaults,
  DelphiSpy.Protocol in '..\Common\DelphiSpy.Protocol.pas',
  DelphiSpy.InjectorExe in '..\Common\DelphiSpy.InjectorExe.pas';

const
  Usage =
    'Usage: DelphiSpyCli.exe <target> [<action>] [<options>]'#13#10 +
    ''#13#10 +
    'Target:'#13#10 +
    '  --process <name>          exe name of the process, with or without .exe'#13#10 +
    '  --pid <id>                process ID'#13#10 +
    '  --caption <text>          caption of a form'#13#10 +
    '  --class <name>            class name of a form'#13#10 +
    '  --at <x>,<y>              the control at a point, in physical screen pixels'#13#10 +
    '  --select <path>           a control on the form, by a path like XPath:'#13#10 +
    '                              /frmMain//btnOk            by name'#13#10 +
    '                              /frmMain/pnlBottom/btnOk   by the names of its parents'#13#10 +
    '                              /TfrmMain/TPanel[2]/TButton  by classes, [n] from 1'#13#10 +
    '                              //TButton[@Caption=''OK'']   by a property'#13#10 +
    '                            a step matches a Name or class (* and ? work), / a child,'#13#10 +
    '                            // any descendant; also [last()], [@Prop!=''x''],'#13#10 +
    '                            [contains(@Prop,''x'')], starts-with(), and, or, not().'#13#10 +
    '                            Reports list paths for their control in control.paths.'#13#10 +
    'Names, captions and classes take the wildcards * and ?, and are not case sensitive.'#13#10 +
    '--process, --caption and --class, or --pid, --caption and --class, combine; the'#13#10 +
    'target is the first form that matches all of them, visible forms first. --select'#13#10 +
    'looks within that form (within every form of the process without --caption and'#13#10 +
    '--class), or within the control of --at or --address.'#13#10 +
    ''#13#10 +
    'Action (without one, the report of the target is printed):'#13#10 +
    '  --get <property>          print the value of a property as plain text, not JSON'#13#10 +
    '  --eval <expression>       print the value of an expression (as adapters write them)'#13#10 +
    '  --set <property>=<value>  set a property: Caption, Font.Size, Panels[0].Text'#13#10 +
    '  --list                    the forms that match'#13#10 +
    '  --children                the direct children of the target'#13#10 +
    '  --click                   click the target; also --right-click, --double-click'#13#10 +
    '  --type <text>             type text into the target'#13#10 +
    '  --keys <keys>             press keys: "Ctrl+S", "Tab Tab Enter", "Alt+F4", "Shift+End Delete"'#13#10 +
    '                            Input is posted to the target''s windows: it needs no foreground.'#13#10 +
    '                            The reply comes once the target has processed it and is idle'#13#10 +
    '                            (within --wait-idle or 10 s, else exit code 3), or at once with'#13#10 +
    '                            --no-wait. Hidden or disabled targets get none, unless --force.'#13#10 +
    '  --request <file | ->      JSON requests, one per line; "address" defaults to the target'#13#10 +
    ''#13#10 +
    'Options:'#13#10 +
    '  --address <address>       act on another control of the process, from an earlier report'#13#10 +
    '  --filter <text>           keep the properties whose path or value contains <text>, as a'#13#10 +
    '                            flat list (Font.Size included), like the filter of DelphiSpy.exe'#13#10 +
    '  --wait-idle <ms>          first wait until the target has processed its messages and input'#13#10 +
    '                            and Application.OnIdle ran; exit code 3 if not within <ms>. Then'#13#10 +
    '                            the action, if any; without one, prints {"ok":true,"idle":true,...}'#13#10 +
    '  --topmost                 with an input action, send it to the topmost'#13#10 +
    '                            window of the process (a WinAPI dialog or popup'#13#10 +
    '                            menu), not to a control'#13#10 +
    '  --pretty                  indent the JSON'#13#10 +
    '  --timeout <ms>            how long to wait for the reply'#13#10 +
    ''#13#10 +
    'Examples:'#13#10 +
    '  DelphiSpyCli.exe --process MyApp'#13#10 +
    '  DelphiSpyCli.exe --process MyApp --class TfrmMain --get Caption'#13#10 +
    '  DelphiSpyCli.exe --pid 1234 --class TfrmOptions --set Caption=Options'#13#10 +
    '  DelphiSpyCli.exe --process MyApp --caption "Customer*" --list --pretty'#13#10 +
    '  DelphiSpyCli.exe --at 800,600'#13#10 +
    '  DelphiSpyCli.exe --process MyApp --caption "Customer*" --select "//btnSave" --get Enabled'#13#10 +
    '  DelphiSpyCli.exe --process MyApp --select "/frmMain//TButton[@Caption=''OK'']" --set Enabled=True'#13#10 +
    '  DelphiSpyCli.exe --process MyApp --class TfrmMain --filter font --pretty'#13#10 +
    '  DelphiSpyCli.exe --process MyApp --wait-idle 10000 --select "//lblStatus" --get Caption'#13#10 +
    '  DelphiSpyCli.exe --process MyApp --select "//edtName" --type "John Smith"'#13#10 +
    '  DelphiSpyCli.exe --process MyApp --select "//TButton[@Caption=''OK'']" --click'#13#10 +
    '  DelphiSpyCli.exe --process MyApp --keys "Ctrl+S"'#13#10 +
    '  DelphiSpyCli.exe --process MyApp --topmost --keys "Esc"'#13#10 +
    ''#13#10 +
    'Exit code: 0 ok, 1 error, 2 no arguments, 3 not idle within --wait-idle.'#13#10;

type
  // A top-level window of a Delphi form
  TFormWindow = record
    Wnd: HWND;
    Pid: DWORD;
    ClassName, Caption: string;
    Visible: Boolean;
  end;

  TFormWindowList = TList<TFormWindow>;

  // A form found in a target, with the window its requests go through
  TFoundForm = record
    Form: TJSONObject; // owned by FoundForms
    Via: HWND;
    Order: Integer;
  end;

  ECliError = class(Exception);

const
  ExitNotIdle = 3;

var
  Timeout: string;
  FoundForms: TObjectList<TJSONObject>;
  // --wait-idle ran out of time
  NotIdle: Boolean;

{ Arguments }

function FindArg(const Name: string; out Value: string): Boolean;
var
  I: Integer;
begin
  for I := 1 to ParamCount - 1 do
    if SameText(ParamStr(I), '--' + Name) then
    begin
      Value := ParamStr(I + 1);
      Exit(True);
    end;
  Result := False;
end;

function HasFlag(const Name: string): Boolean;
var
  I: Integer;
begin
  for I := 1 to ParamCount do
    if SameText(ParamStr(I), '--' + Name) then
      Exit(True);
  Result := False;
end;

// The options this client knows, to catch typos
procedure CheckArgs;
const
  WithValue: array[0..15] of string = ('process', 'pid', 'caption', 'class', 'at', 'get', 'set',
    'request', 'address', 'timeout', 'filter', 'select', 'wait-idle', 'type', 'keys', 'eval');
  Flags: array[0..9] of string = ('list', 'children', 'pretty', 'help', 'click', 'right-click', 'double-click',
    'no-wait', 'force', 'topmost');
var
  I: Integer;
  Name, S: string;
  Known: Boolean;
begin
  I := 1;
  while I <= ParamCount do
  begin
    if not ParamStr(I).StartsWith('--') then
      raise ECliError.CreateFmt('Unexpected argument "%s". Run with --help for the options.', [ParamStr(I)]);
    Name := Copy(ParamStr(I), 3, MaxInt);
    Known := False;
    for S in WithValue do
      if SameText(Name, S) then
      begin
        if I = ParamCount then
          raise ECliError.CreateFmt('--%s needs a value.', [S]);
        Known := True;
        Inc(I);
      end;
    for S in Flags do
      Known := Known or SameText(Name, S);
    if not Known then
      raise ECliError.CreateFmt('Unknown option --%s. Run with --help for the options.', [Name]);
    Inc(I);
  end;
end;

{ Matching }

// Mask with * and ?, not case sensitive
function MatchesWild(const Mask, Text: string): Boolean;
var
  M, T: string;

  function Match(Mi, Ti: Integer): Boolean;
  var
    I: Integer;
  begin
    while Mi <= Length(M) do
    begin
      if M[Mi] = '*' then
      begin
        while (Mi <= Length(M)) and (M[Mi] = '*') do
          Inc(Mi);
        if Mi > Length(M) then
          Exit(True);
        for I := Ti to Length(T) do
          if Match(Mi, I) then
            Exit(True);
        Exit(False);
      end;
      if (Ti > Length(T)) or ((M[Mi] <> '?') and (M[Mi] <> T[Ti])) then
        Exit(False);
      Inc(Mi);
      Inc(Ti);
    end;
    Result := Ti > Length(T);
  end;

begin
  M := AnsiUpperCase(Mask);
  T := AnsiUpperCase(Text);
  Result := Match(1, 1);
end;

function MatchesProcess(const Mask, ExeName: string): Boolean;
begin
  Result := MatchesWild(Mask, ExeName) or MatchesWild(Mask, ChangeFileExt(ExeName, ''));
end;

{ Windows and processes }

function WindowClass(Wnd: HWND): string;
var
  Buffer: array[0..255] of Char;
begin
  SetString(Result, Buffer, GetClassName(Wnd, Buffer, Length(Buffer)));
end;

function WindowCaption(Wnd: HWND): string;
var
  Len: Integer;
begin
  Len := GetWindowTextLength(Wnd);
  SetLength(Result, Len + 1);
  SetLength(Result, GetWindowText(Wnd, PChar(Result), Len + 1));
end;

// Vcl.Controls gives each of its windows the property 'Delphi' + process id,
// FireMonkey each form's window 'FIREMONKEY' + process id (from Delphi 13 on
// + '_' + thread id). They are what DelphiSpyHook can inspect.
function IsDelphiFormWindow(Wnd: HWND; Pid, Tid: DWORD): Boolean;
begin
  Result := (GetProp(Wnd, PChar(Format('Delphi%.8X', [Pid]))) <> 0) or
    (GetProp(Wnd, PChar(Format('FIREMONKEY%.8X', [Pid]))) <> 0) or
    (GetProp(Wnd, PChar(Format('FIREMONKEY%.8X_%.8X', [Pid, Tid]))) <> 0);
end;

function CollectWindow(Wnd: HWND; Param: LPARAM): BOOL; stdcall;
var
  Item: TFormWindow;
  Tid: DWORD;
begin
  Tid := GetWindowThreadProcessId(Wnd, Item.Pid);
  if (Item.Pid <> GetCurrentProcessId) and IsDelphiFormWindow(Wnd, Item.Pid, Tid) then
  begin
    Item.Wnd := Wnd;
    Item.ClassName := WindowClass(Wnd);
    Item.Caption := WindowCaption(Wnd);
    Item.Visible := IsWindowVisible(Wnd);
    TFormWindowList(Param).Add(Item);
  end;
  Result := True;
end;

// The top-level windows of Delphi forms of all processes, topmost first
function DelphiFormWindows: TArray<TFormWindow>;
var
  List: TList<TFormWindow>;
begin
  List := TList<TFormWindow>.Create;
  try
    EnumWindows(@CollectWindow, LPARAM(List));
    Result := List.ToArray;
  finally
    List.Free;
  end;
end;

function ProcessNames: TDictionary<DWORD, string>;
var
  Snapshot: THandle;
  Entry: TProcessEntry32;
begin
  Result := TDictionary<DWORD, string>.Create;
  Snapshot := CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if Snapshot = INVALID_HANDLE_VALUE then
    RaiseLastOSError;
  try
    Entry.dwSize := SizeOf(Entry);
    if Process32First(Snapshot, Entry) then
      repeat
        Result.AddOrSetValue(Entry.th32ProcessID, Entry.szExeFile);
      until not Process32Next(Snapshot, Entry);
  finally
    CloseHandle(Snapshot);
  end;
end;

{ Requests }

// Sends Request to the inspector in the process of Wnd. The injector waits
// InjectorTimeout ms for the reply, or --timeout, or its default.
function SendRequest(Wnd: HWND; const Request: string; const InjectorTimeout: string = ''): string;
var
  Args: string;
begin
  try
    Args := Format('--hwnd %d --request -', [NativeUInt(Wnd)]);
    if InjectorTimeout <> '' then
      Args := Args + ' --timeout ' + InjectorTimeout
    else if Timeout <> '' then
      Args := Args + ' --timeout ' + Timeout;
    Result := RunInjector(InjectorFor(Wnd), Args, TEncoding.UTF8.GetBytes(Request));
  except
    on E: Exception do
      Result := ErrorJson(E.Message);
  end;
end;

function ParseObject(const Json: string): TJSONObject;
var
  Value: TJSONValue;
begin
  Value := TJSONObject.ParseJSONValue(Json);
  if Value is TJSONObject then
    Exit(TJSONObject(Value));
  Value.Free;
  raise ECliError.Create('Unexpected output from ' + DelphiSpyInjectExeName + ': ' + Json);
end;

function IsOk(Obj: TJSONObject): Boolean;
begin
  Result := Obj.GetValue<Boolean>('ok', False);
end;

{ Finding the target }

type
  TFilter = record
    HasPid: Boolean;
    Pid: DWORD;
    Process, Caption, ClassName: string;
    function Describe: string;
    function WindowMatches(const Window: TFormWindow): Boolean;
    function FormMatches(Form: TJSONObject): Boolean;
  end;

function TFilter.Describe: string;
begin
  Result := '';
  if HasPid then
    Result := Result + Format(', process ID %d', [Pid]);
  if Process <> '' then
    Result := Result + Format(', process "%s"', [Process]);
  if Caption <> '' then
    Result := Result + Format(', caption "%s"', [Caption]);
  if ClassName <> '' then
    Result := Result + Format(', class "%s"', [ClassName]);
  Delete(Result, 1, 2);
end;

// Without a process, only processes with a window like the form are asked for
// their forms. FireMonkey names a form's window class 'FM' + the form's class.
function TFilter.WindowMatches(const Window: TFormWindow): Boolean;
begin
  Result := ((Caption = '') or MatchesWild(Caption, Window.Caption)) and
    ((ClassName = '') or MatchesWild(ClassName, Window.ClassName) or
     (Window.ClassName.StartsWith('FM') and MatchesWild(ClassName, Copy(Window.ClassName, 3, MaxInt))));
end;

function TFilter.FormMatches(Form: TJSONObject): Boolean;
begin
  Result := ((Caption = '') or MatchesWild(Caption, Form.GetValue<string>('caption', ''))) and
    ((ClassName = '') or MatchesWild(ClassName, Form.GetValue<string>('className', '')));
end;

function ReadFilter: TFilter;
var
  S: string;
begin
  Result := Default(TFilter);
  Result.HasPid := FindArg('pid', S);
  if Result.HasPid then
    Result.Pid := StrToUInt(S);
  FindArg('process', Result.Process);
  FindArg('caption', Result.Caption);
  FindArg('class', Result.ClassName);
  if Result.HasPid and (Result.Process <> '') then
    raise ECliError.Create('Give --pid or --process, not both.');
  // Not every Delphi process, nor the IDE, is to be asked about a path
  if not Result.HasPid and (Result.Process = '') and (Result.Caption = '') and (Result.ClassName = '') then
    raise ECliError.Create('Name a target: --process, --pid, --caption, --class or --at. Run with --help ' +
      'for the options.');
end;

// The forms that match Filter, visible ones first. The error of the last
// process that could not be asked goes to Error.
function FindForms(const Filter: TFilter; out Error: string): TArray<TFoundForm>;
const
  VisibleFirst: array[0..1] of Boolean = (True, False);
var
  Windows: TArray<TFormWindow>;
  Window: TFormWindow;
  Names: TDictionary<DWORD, string>;
  Pids: TList<DWORD>;
  Pid: DWORD;
  ExeName: string;
  Found: TList<TFoundForm>;
  Item: TFoundForm;
  Reply, Form: TJSONObject;
  Element: TJSONValue;
  Tried: Integer;
  Pass, Visible: Boolean;
begin
  Error := '';
  Windows := DelphiFormWindows;
  Pids := TList<DWORD>.Create;
  Found := TList<TFoundForm>.Create;
  Names := ProcessNames;
  try
    // The processes to ask, the one with the topmost window first
    for Window in Windows do
    begin
      if Pids.Contains(Window.Pid) then
        Continue;
      if not Names.TryGetValue(Window.Pid, ExeName) then
        ExeName := '';
      if Filter.HasPid then
        Pass := Window.Pid = Filter.Pid
      else if Filter.Process <> '' then
        Pass := MatchesProcess(Filter.Process, ExeName)
      else
        Pass := Filter.WindowMatches(Window);
      if Pass then
        Pids.Add(Window.Pid);
    end;

    for Pid in Pids do
    begin
      if not Names.TryGetValue(Pid, ExeName) then
        ExeName := '';
      // Any form window of the process will do; visible ones first
      Tried := 0;
      Reply := nil;
      for Visible in VisibleFirst do
        for Window in Windows do
          if (Reply = nil) and (Window.Pid = Pid) and (Window.Visible = Visible) and (Tried < 3) then
          begin
            Inc(Tried);
            Reply := ParseObject(SendRequest(Window.Wnd, '{"op":"forms"}'));
            if not IsOk(Reply) then
            begin
              Error := Format('%s (PID %d): %s', [ExeName, Pid, Reply.GetValue<string>('error', '')]);
              FreeAndNil(Reply);
            end
            else
              Item.Via := Window.Wnd;
          end;
      if Reply = nil then
        Continue;
      try
        if Reply.GetValue('forms') is TJSONArray then
          for Element in TJSONArray(Reply.GetValue('forms')) do
          begin
            Form := Element as TJSONObject;
            if not Filter.FormMatches(Form) then
              Continue;
            Form := Form.Clone as TJSONObject;
            FoundForms.Add(Form);
            Form.AddPair('pid', TJSONNumber.Create(Pid));
            Form.AddPair('process', Reply.GetValue<string>('process.exe', ExeName));
            Item.Form := Form;
            Item.Order := Found.Count;
            Found.Add(Item);
          end;
      finally
        Reply.Free;
      end;
    end;

    Found.Sort(TComparer<TFoundForm>.Construct(
      function(const A, B: TFoundForm): Integer
      begin
        Result := Ord(not A.Form.GetValue<Boolean>('visible', True)) -
          Ord(not B.Form.GetValue<Boolean>('visible', True));
        if Result = 0 then
          Result := A.Order - B.Order;
      end));
    Result := Found.ToArray;
  finally
    Names.Free;
    Found.Free;
    Pids.Free;
  end;
end;

{ Main }

type
  // Where a path is looked for: within the control of Address, or within
  // every form of the process of Wnd if Address is empty
  TScope = record
    Wnd: HWND;
    Address: string;
  end;

  TTarget = record
    Wnd: HWND; // where requests go
    Address: string;
    Report: string; // the report of the target, if it was read already
    Matches: Integer; // forms that matched
    Path: string; // --select
    Scopes: TArray<TScope>; // where Path is looked for, in turn
  end;

procedure WriteTo(Handle: DWORD; const Text: string);
var
  Bytes: TBytes;
  Written: DWORD;
begin
  Bytes := TEncoding.UTF8.GetBytes(Text + sLineBreak);
  WriteFile(GetStdHandle(Handle), Bytes[0], Length(Bytes), Written, nil);
end;

procedure WriteOut(const Text: string);
begin
  WriteTo(STD_OUTPUT_HANDLE, Text);
end;

// Keeps the properties of a report's control whose path or value contains
// Filter, as DelphiSpy.exe's filter does: every one that matches, members of
// object and record properties included, in a flat list, each without its
// members
procedure FilterProperties(Control: TJSONObject; const Filter: string);
var
  Kept: TJSONArray;
  Text: string;

  procedure Collect(Props: TJSONArray);
  var
    Element: TJSONValue;
    Prop, Copied: TJSONObject;
    Path: string;
  begin
    for Element in Props do
    begin
      if not (Element is TJSONObject) then
        Continue;
      Prop := TJSONObject(Element);
      // Reports of older inspectors have names only
      Path := Prop.GetValue<string>('path', Prop.GetValue<string>('name', ''));
      if Pos(Text, AnsiLowerCase(Path + ' ' + Prop.GetValue<string>('value', ''))) > 0 then
      begin
        Copied := Prop.Clone as TJSONObject;
        Copied.RemovePair('properties').Free;
        Kept.AddElement(Copied);
      end;
      if Prop.GetValue('properties') is TJSONArray then
        Collect(TJSONArray(Prop.GetValue('properties')));
    end;
  end;

begin
  if not (Control.GetValue('properties') is TJSONArray) then
    Exit;
  Text := AnsiLowerCase(Trim(Filter));
  Kept := TJSONArray.Create;
  try
    Collect(TJSONArray(Control.GetValue('properties')));
  except
    Kept.Free;
    raise;
  end;
  Control.RemovePair('properties').Free;
  Control.AddPair('properties', Kept);
  Control.AddPair('propertyFilter', Filter);
end;

// Prints a JSON reply, its properties filtered by --filter; returns whether
// it has "ok":true
function Print(const Json: string): Boolean;
var
  Value: TJSONValue;
  Filter: string;
  Text: string;
begin
  Value := TJSONObject.ParseJSONValue(Json);
  try
    Result := (Value is TJSONObject) and IsOk(TJSONObject(Value));
    Text := Json;
    if FindArg('filter', Filter) and (Trim(Filter) <> '') and (Value is TJSONObject) and
      (TJSONObject(Value).GetValue('control') is TJSONObject) then
    begin
      FilterProperties(TJSONObject(TJSONObject(Value).GetValue('control')), Filter);
      Text := Value.ToJSON;
    end;
    if HasFlag('pretty') and (Value <> nil) then
      WriteOut(Value.Format(2))
    else
      WriteOut(Text);
  finally
    Value.Free;
  end;
end;

function ReadInput(const Source: string): string;
var
  Input: THandle;
  Buffer: array[0..4095] of Byte;
  Count: DWORD;
  Bytes: TBytes;
begin
  if Source <> '-' then
    Bytes := TFile.ReadAllBytes(Source)
  else
  begin
    // stdin may be a pipe, which has no size to ask for
    Input := GetStdHandle(STD_INPUT_HANDLE);
    while ReadFile(Input, Buffer, SizeOf(Buffer), Count, nil) and (Count > 0) do
    begin
      SetLength(Bytes, Length(Bytes) + Integer(Count));
      Move(Buffer, Bytes[Length(Bytes) - Integer(Count)], Count);
    end;
  end;
  Result := TEncoding.UTF8.GetString(Bytes);
  if Result.StartsWith(#$FEFF) then
    Delete(Result, 1, 1);
end;

// Physical screen coordinates: this process must not be scaled by Windows
procedure BecomeDpiAware;
type
  TSetProcessDpiAwarenessContext = function(Value: THandle): BOOL; stdcall;
const
  DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = THandle(-4);
var
  SetContext: TSetProcessDpiAwarenessContext;
begin
  @SetContext := GetProcAddress(GetModuleHandle(user32), 'SetProcessDpiAwarenessContext');
  if Assigned(SetContext) then
    SetContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)
  else
    SetProcessDPIAware;
end;

function TargetAtPoint(const Text: string): TTarget;
var
  Parts: TArray<string>;
  Pt: TPoint;
  Wnd: HWND;
  Args: string;
  Reply: TJSONObject;
begin
  Parts := Text.Split([',']);
  if (Length(Parts) <> 2) or not TryStrToInt(Trim(Parts[0]), Pt.X) or not TryStrToInt(Trim(Parts[1]), Pt.Y) then
    raise ECliError.CreateFmt('--at takes <x>,<y>, e.g. --at 800,600, not "%s".', [Text]);
  Wnd := WindowAtPoint(Pt);
  if Wnd = 0 then
    raise ECliError.CreateFmt('There is no window at %d,%d.', [Pt.X, Pt.Y]);
  Args := Format('--hwnd %d --x %d --y %d', [NativeUInt(Wnd), Pt.X, Pt.Y]);
  if Timeout <> '' then
    Args := Args + ' --timeout ' + Timeout;
  Result.Report := RunInjector(InjectorFor(Wnd), Args, nil);
  Reply := ParseObject(Result.Report);
  try
    if not IsOk(Reply) then
      raise ECliError.Create(Reply.GetValue<string>('error', ''));
    Result.Wnd := HWND(Reply.GetValue<Int64>('window.hwnd', Wnd));
    Result.Address := Reply.GetValue<string>('control.address', '');
    Result.Matches := 1;
  finally
    Reply.Free;
  end;
end;

// The form's own window, unless it has none yet
function FormWindow(const Found: TFoundForm): HWND;
begin
  Result := HWND(Found.Form.GetValue<Int64>('hwnd', 0));
  if (Result = 0) or not IsWindow(Result) then
    Result := Found.Via;
end;

function Scope(Wnd: HWND; const Address: string): TScope;
begin
  Result.Wnd := Wnd;
  Result.Address := Address;
end;

// Sends Request to the target: with --select, with its path, to each scope
// in turn until the path selects a control there
function SendToTarget(var Target: TTarget; Request: TJSONObject; const InjectorTimeout: string = ''): string;
var
  S: TScope;
  Reply: TJSONObject;
  I: Integer;
begin
  if Target.Path = '' then
  begin
    if Request.GetValue('address') = nil then
      Request.AddPair('address', Target.Address);
    Exit(SendRequest(Target.Wnd, Request.ToJSON, InjectorTimeout));
  end;
  Result := '';
  for I := 0 to High(Target.Scopes) do
  begin
    S := Target.Scopes[I];
    Request.RemovePair('address').Free;
    Request.RemovePair('path').Free;
    if S.Address <> '' then
      Request.AddPair('address', S.Address);
    Request.AddPair('path', Target.Path);
    Result := SendRequest(S.Wnd, Request.ToJSON, InjectorTimeout);
    Reply := ParseObject(Result);
    try
      if IsOk(Reply) or not Reply.GetValue<Boolean>('notFound', False) then
      begin
        // Where the requests that follow go
        Target.Wnd := S.Wnd;
        Target.Scopes := [S];
        Exit;
      end;
    finally
      Reply.Free;
    end;
  end;
end;

// The address of the control that --select selects, for requests that don't
// take the path themselves
procedure ResolveSelect(var Target: TTarget);
var
  Request, Reply: TJSONObject;
begin
  Request := TJSONObject.Create;
  try
    Request.AddPair('op', 'children');
    Reply := ParseObject(SendToTarget(Target, Request));
  finally
    Request.Free;
  end;
  try
    if not IsOk(Reply) then
      raise ECliError.Create(Reply.GetValue<string>('error', ''));
    Target.Address := Reply.GetValue<string>('address', '');
    Target.Path := '';
  finally
    Reply.Free;
  end;
end;

// Op "idle": replies once the target is idle, or after Ms. The injector waits
// a little longer, so that the inspector's own timeout reply gets through.
function WaitIdle(Wnd: HWND; Ms: Integer): string;
begin
  Result := SendRequest(Wnd, Format('{"op":"idle","timeout":%d}', [Ms]), IntToStr(Int64(Ms) + 5000));
end;

function Run: Boolean;
var
  Filter: TFilter;
  Forms: TArray<TFoundForm>;
  Found: TFoundForm;
  Target: TTarget;
  Error, Text, Line, Prop, Expression, Address: string;
  List: TJSONArray;
  Reply, Request: TJSONObject;
  Actions, Eq: Integer;
  Pids: TList<Int64>;
  Pid: Int64;
  IdleMs: Integer;
  Parts: TArray<string>;
begin
  Target := Default(TTarget);
  Actions := Ord(HasFlag('list')) + Ord(FindArg('get', Text)) + Ord(FindArg('set', Text)) +
    Ord(HasFlag('children')) + Ord(FindArg('request', Text)) + Ord(HasFlag('click')) +
    Ord(HasFlag('right-click')) + Ord(HasFlag('double-click')) + Ord(FindArg('type', Text)) +
    Ord(FindArg('keys', Text)) + Ord(FindArg('eval', Text));
  if Actions > 1 then
    raise ECliError.Create('Give one action: --get, --set, --eval, --list, --children, --click, --right-click, ' +
      '--double-click, --type, --keys or --request.');
  if HasFlag('list') and FindArg('wait-idle', Text) then
    raise ECliError.Create('--list doesn''t take --wait-idle.');
  if HasFlag('topmost') then
  begin
    if not (HasFlag('click') or HasFlag('right-click') or HasFlag('double-click') or
      FindArg('type', Text) or FindArg('keys', Text)) then
      raise ECliError.Create('--topmost needs an input action: --click, --right-click, ' +
        '--double-click, --type or --keys.');
    if FindArg('at', Text) or FindArg('select', Text) or FindArg('address', Text) or
      FindArg('request', Text) then
      raise ECliError.Create('--topmost takes no --at, --select, --address or --request: ' +
        'input goes to the topmost window, not to a control.');
  end;

  if FindArg('at', Text) then
  begin
    if FindArg('pid', Line) or FindArg('process', Line) or FindArg('caption', Line) or FindArg('class', Line) then
      raise ECliError.Create('--at can''t be combined with --process, --pid, --caption or --class.');
    if HasFlag('list') then
      raise ECliError.Create('--list lists forms; it doesn''t take --at.');
    Target := TargetAtPoint(Text);
  end
  else
  begin
    Filter := ReadFilter;
    Forms := FindForms(Filter, Error);
    if HasFlag('list') then
    begin
      Reply := TJSONObject.Create;
      try
        Reply.AddPair('ok', TJSONBool.Create(True));
        List := TJSONArray.Create;
        Reply.AddPair('forms', List);
        for Found in Forms do
          List.AddElement(Found.Form.Clone as TJSONObject);
        if (Forms = nil) and (Error <> '') then
          Reply.AddPair('error', Error);
        Exit(Print(Reply.ToJSON));
      finally
        Reply.Free;
      end;
    end;
    if Forms = nil then
    begin
      Text := 'No form found for ' + Filter.Describe + '.';
      if Error <> '' then
        Text := Text + ' ' + Error;
      raise ECliError.Create(Text);
    end;
    Found := Forms[0];
    Target.Wnd := FormWindow(Found);
    Target.Address := Found.Form.GetValue<string>('address', '');
    Target.Report := '';
    Target.Matches := Length(Forms);

    // A path is looked for within each form that --caption or --class
    // chose, else within all forms of each process
    if (Filter.Caption <> '') or (Filter.ClassName <> '') then
      for Found in Forms do
        Target.Scopes := Target.Scopes + [Scope(FormWindow(Found), Found.Form.GetValue<string>('address', ''))]
    else
    begin
      Pids := TList<Int64>.Create;
      try
        for Found in Forms do
        begin
          Pid := Found.Form.GetValue<Int64>('pid', 0);
          if not Pids.Contains(Pid) then
          begin
            Pids.Add(Pid);
            Target.Scopes := Target.Scopes + [Scope(FormWindow(Found), '')];
          end;
        end;
      finally
        Pids.Free;
      end;
    end;
  end;

  if FindArg('address', Address) then
  begin
    Target.Address := Address;
    Target.Report := '';
  end;

  if FindArg('select', Target.Path) then
  begin
    if Trim(Target.Path) = '' then
      raise ECliError.Create('--select needs a path, e.g. --select "/frmMain//btnOk".');
    // Within the control of --at or --address
    if (Target.Scopes = nil) or (Address <> '') then
      Target.Scopes := [Scope(Target.Wnd, Target.Address)];
    Target.Report := '';
    // The forms that matched are a choice no longer: "pathMatches" tells
    Target.Matches := 1;
  end;

  // Before the action: what it reads or does must not race the target
  if FindArg('wait-idle', Text) then
  begin
    if not TryStrToInt(Text, IdleMs) or (IdleMs < 0) then
      raise ECliError.CreateFmt('--wait-idle takes a time in ms, e.g. --wait-idle 10000, not "%s".', [Text]);
    Text := WaitIdle(Target.Wnd, IdleMs);
    Reply := ParseObject(Text);
    try
      if not IsOk(Reply) then
      begin
        NotIdle := Reply.GetValue<Boolean>('timeout', False);
        if FindArg('get', Line) or FindArg('eval', Line) then
          raise ECliError.Create(Reply.GetValue<string>('error', ''));
        Exit(Print(Text));
      end;
    finally
      Reply.Free;
    end;
    if Actions = 0 then
      Exit(Print(Text));
  end;

  if FindArg('request', Text) then
  begin
    if Target.Path <> '' then
      ResolveSelect(Target);
    Result := True;
    for Line in ReadInput(Text).Split([#10]) do
    begin
      if Trim(Line) = '' then
        Continue;
      Request := ParseObject(Trim(Line));
      try
        if Request.GetValue('address') = nil then
          Request.AddPair('address', Target.Address);
        Result := Print(SendRequest(Target.Wnd, Request.ToJSON)) and Result;
      finally
        Request.Free;
      end;
    end;
    Exit;
  end;

  // Op "value" gives the whole value; reports shorten long ones. Op "eval"
  // the value of an expression, as adapters evaluate them.
  if FindArg('get', Prop) or FindArg('eval', Expression) then
  begin
    Request := TJSONObject.Create;
    try
      if Expression <> '' then
      begin
        Request.AddPair('op', 'eval');
        Request.AddPair('expression', Expression);
      end
      else
      begin
        Request.AddPair('op', 'value');
        Request.AddPair('property', Prop);
      end;
      Text := SendToTarget(Target, Request);
    finally
      Request.Free;
    end;
    Reply := ParseObject(Text);
    try
      if not IsOk(Reply) then
        raise ECliError.Create(Reply.GetValue<string>('error', ''));
      WriteOut(Reply.GetValue<string>('value', ''));
    finally
      Reply.Free;
    end;
    Exit(True);
  end;

  // Input, posted inside the target; the reply comes once it was processed
  if HasFlag('click') or HasFlag('right-click') or HasFlag('double-click') or FindArg('type', Text) or
    FindArg('keys', Text) then
  begin
    if not FindArg('wait-idle', Line) or not TryStrToInt(Line, IdleMs) then
      IdleMs := 10000;
    Request := TJSONObject.Create;
    try
      Request.AddPair('op', 'input');
      if HasFlag('click') then
        Request.AddPair('click', 'left')
      else if HasFlag('right-click') then
        Request.AddPair('click', 'right')
      else if HasFlag('double-click') then
        Request.AddPair('click', 'double')
      else if FindArg('type', Text) then
        Request.AddPair('text', Text)
      else if FindArg('keys', Text) then
        Request.AddPair('keys', Text);
      // The topmost window of the process, not a control (see the inspector's
      // "topmost" branch); a click takes its center
      if HasFlag('topmost') then
        Request.AddPair('topmost', TJSONBool.Create(True));
      // The point of --at, not the center of the control there
      if (Request.GetValue('click') <> nil) and FindArg('at', Line) then
      begin
        Parts := Line.Split([',']);
        Request.AddPair('x', TJSONNumber.Create(StrToInt(Trim(Parts[0]))));
        Request.AddPair('y', TJSONNumber.Create(StrToInt(Trim(Parts[1]))));
      end;
      Request.AddPair('timeout', TJSONNumber.Create(IdleMs));
      if HasFlag('no-wait') then
        Request.AddPair('wait', TJSONBool.Create(False));
      if HasFlag('force') then
        Request.AddPair('force', TJSONBool.Create(True));
      // With "topmost" there is no control to resolve: any window of the
      // process reaches the inspector, which takes its topmost window
      if HasFlag('topmost') then
        Text := SendRequest(Target.Wnd, Request.ToJSON, IntToStr(Int64(IdleMs) + 5000))
      else
        Text := SendToTarget(Target, Request, IntToStr(Int64(IdleMs) + 5000));
    finally
      Request.Free;
    end;
    Reply := ParseObject(Text);
    try
      NotIdle := not IsOk(Reply) and Reply.GetValue<Boolean>('timeout', False);
    finally
      Reply.Free;
    end;
    Exit(Print(Text));
  end;

  Request := TJSONObject.Create;
  try
    if FindArg('set', Text) then
    begin
      Eq := Pos('=', Text);
      if Eq < 2 then
        raise ECliError.CreateFmt('--set takes <property>=<value>, e.g. --set Caption=Save, not "%s".', [Text]);
      Prop := Copy(Text, 1, Eq - 1);
      Request.AddPair('op', 'set');
      Request.AddPair('property', Prop);
      Request.AddPair('value', Copy(Text, Eq + 1, MaxInt));
    end
    else if HasFlag('children') then
      Request.AddPair('op', 'children')
    else if Target.Report <> '' then
      Exit(Print(Target.Report))
    else
      Request.AddPair('op', 'get');
    Text := SendToTarget(Target, Request);
  finally
    Request.Free;
  end;

  // How many forms matched, when it was a choice
  if Target.Matches > 1 then
  begin
    Reply := ParseObject(Text);
    try
      Reply.AddPair('matches', TJSONNumber.Create(Target.Matches));
      Text := Reply.ToJSON;
    finally
      Reply.Free;
    end;
  end;
  Result := Print(Text);
end;

var
  Ok: Boolean;
  Text: string;
begin
  FoundForms := TObjectList<TJSONObject>.Create;
  try
    try
      if (ParamCount = 0) or HasFlag('help') then
      begin
        WriteOut(Usage);
        ExitCode := Ord(ParamCount = 0) * 2;
        Exit;
      end;
      CheckArgs;
      BecomeDpiAware;
      FindArg('timeout', Timeout);
      Ok := Run;
    except
      on E: Exception do
        if FindArg('get', Text) or FindArg('eval', Text) then
        begin
          // --get prints plain text: its errors don't go where the value would
          WriteTo(STD_ERROR_HANDLE, 'Error: ' + E.Message);
          Ok := False;
        end
        else
          Ok := Print(ErrorJson(E.Message));
    end;
    if NotIdle then
      ExitCode := ExitNotIdle
    else if Ok then
      ExitCode := 0
    else
      ExitCode := 1;
  finally
    FoundForms.Free;
  end;
end.
