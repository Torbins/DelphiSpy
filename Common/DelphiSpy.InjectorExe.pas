unit DelphiSpy.InjectorExe;

{ Runs DelphiSpyInject.exe, for DelphiSpy.exe and DelphiSpyCli.exe. The
  injector must have the bitness of the target, so it ships as
  <folder of this exe>\x86\ and \x64\DelphiSpyInject.exe; InjectorFor picks the
  one for a window's process. RunInjector runs it, feeds it a request on
  stdin, and returns the JSON it writes to stdout. }

interface

uses
  Winapi.Windows, System.SysUtils, System.Types;

// Checks that the process that owns Wnd can be inspected and returns the full
// path of the injector to use, or raises with a user-readable reason.
function InjectorFor(Wnd: HWND): string;

// Runs Injector with Args, writes Input to its stdin, and returns its JSON
// reply, or an {"ok":false,...} error object.
function RunInjector(const Injector, Args: string; const Input: TBytes): string;

// Deepest visible child window at a physical screen point, including disabled
// ones (WindowFromPoint skips those). Returns 0 for windows of this process.
function WindowAtPoint(const Pt: TPoint): HWND;

function ErrorJson(const Msg: string): string;

implementation

uses
  System.Classes, System.JSON, DelphiSpy.Protocol;

{$WARN SYMBOL_PLATFORM OFF}

const
  PROCESS_QUERY_LIMITED_INFORMATION = $1000;
  ProcessTimeout = 15000;

function ErrorJson(const Msg: string): string;
var
  Obj: TJSONObject;
begin
  Obj := TJSONObject.Create;
  try
    Obj.AddPair('ok', TJSONBool.Create(False));
    Obj.AddPair('error', Msg);
    Result := Obj.ToJSON;
  finally
    Obj.Free;
  end;
end;

function IsTokenElevated(Token: THandle): Boolean;
var
  Elevation: TTokenElevation;
  Len: DWORD;
begin
  Result := GetTokenInformation(Token, TokenElevation, @Elevation, SizeOf(Elevation), Len) and
    (Elevation.TokenIsElevated <> 0);
end;

function IsSelfElevated: Boolean;
var
  Token: THandle;
begin
  Result := False;
  if OpenProcessToken(GetCurrentProcess, TOKEN_QUERY, Token) then
    try
      Result := IsTokenElevated(Token);
    finally
      CloseHandle(Token);
    end;
end;

// Whether Windows is 64-bit: this process is, or runs under WOW64
function IsWindows64: Boolean;
var
  SelfWow: BOOL;
begin
  Result := (SizeOf(Pointer) = 8) or (IsWow64Process(GetCurrentProcess, SelfWow) and SelfWow);
end;

function InjectorFor(Wnd: HWND): string;
var
  Pid: DWORD;
  Process, Token: THandle;
  TargetWow: BOOL;
  Arch: string;
  Elevated: Boolean;
begin
  GetWindowThreadProcessId(Wnd, Pid);
  Process := OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, Pid);
  if Process = 0 then
    raise Exception.CreateFmt('Cannot open process %d: %s', [Pid, SysErrorMessage(GetLastError)]);
  try
    // On 64-bit Windows, a 32-bit process runs under WOW64
    Arch := 'x86';
    if IsWindows64 and IsWow64Process(Process, TargetWow) and not TargetWow then
      Arch := 'x64';

    if not IsSelfElevated then
    begin
      if OpenProcessToken(Process, TOKEN_QUERY, Token) then
        try
          Elevated := IsTokenElevated(Token);
        finally
          CloseHandle(Token);
        end
      else
        Elevated := GetLastError = ERROR_ACCESS_DENIED;
      if Elevated then
        raise Exception.CreateFmt('Process %d runs elevated. Restart DelphiSpy as administrator ' +
          'to inspect it.', [Pid]);
    end;
  finally
    CloseHandle(Process);
  end;

  Result := ExtractFilePath(ParamStr(0)) + Arch + '\' + DelphiSpyInjectExeName;
  if not FileExists(Result) then
    raise Exception.CreateFmt('%s is missing.', [Result]);
end;

function RunInjector(const Injector, Args: string; const Input: TBytes): string;
var
  Security: TSecurityAttributes;
  ReadPipe, WritePipe, InputRead, InputWrite: THandle;
  Startup: TStartupInfo;
  Info: TProcessInformation;
  Buffer: array[0..4095] of Byte;
  Count, Written: DWORD;
  Bytes: TBytesStream;
  Cmd: string;
begin
  try
    Security.nLength := SizeOf(Security);
    Security.lpSecurityDescriptor := nil;
    Security.bInheritHandle := True;
    Win32Check(CreatePipe(ReadPipe, WritePipe, @Security, 0));
    InputRead := 0;
    InputWrite := 0;
    Bytes := TBytesStream.Create;
    try
      SetHandleInformation(ReadPipe, HANDLE_FLAG_INHERIT, 0);
      Win32Check(CreatePipe(InputRead, InputWrite, @Security, 0));
      SetHandleInformation(InputWrite, HANDLE_FLAG_INHERIT, 0);
      FillChar(Startup, SizeOf(Startup), 0);
      Startup.cb := SizeOf(Startup);
      Startup.dwFlags := STARTF_USESTDHANDLES;
      Startup.hStdInput := InputRead;
      Startup.hStdOutput := WritePipe;
      Startup.hStdError := WritePipe;
      Cmd := Format('"%s" %s', [Injector, Args]);
      UniqueString(Cmd);
      Win32Check(CreateProcess(nil, PChar(Cmd), nil, nil, True, CREATE_NO_WINDOW, nil, nil,
        Startup, Info));
      // Our copies of the child's pipe ends must go, or nobody sees end-of-file
      CloseHandle(WritePipe);
      WritePipe := 0;
      CloseHandle(InputRead);
      InputRead := 0;
      try
        // The injector reads all of stdin before it writes anything
        if Input <> nil then
          WriteFile(InputWrite, Input[0], Length(Input), Written, nil);
        CloseHandle(InputWrite);
        InputWrite := 0;
        while ReadFile(ReadPipe, Buffer, SizeOf(Buffer), Count, nil) and (Count > 0) do
          Bytes.WriteBuffer(Buffer, Count);
        if WaitForSingleObject(Info.hProcess, ProcessTimeout) = WAIT_TIMEOUT then
          TerminateProcess(Info.hProcess, 1);
      finally
        CloseHandle(Info.hThread);
        CloseHandle(Info.hProcess);
      end;
      Result := TEncoding.UTF8.GetString(Bytes.Bytes, 0, Bytes.Size);
      if Result = '' then
        Result := ErrorJson(DelphiSpyInjectExeName + ' produced no output.');
    finally
      Bytes.Free;
      CloseHandle(ReadPipe);
      if WritePipe <> 0 then
        CloseHandle(WritePipe);
      if InputRead <> 0 then
        CloseHandle(InputRead);
      if InputWrite <> 0 then
        CloseHandle(InputWrite);
    end;
  except
    on E: Exception do
      Result := ErrorJson('Running ' + DelphiSpyInjectExeName + ' failed: ' + E.Message);
  end;
end;

function WindowAtPoint(const Pt: TPoint): HWND;
var
  Child: HWND;
  ClientPt: TPoint;
  Pid: DWORD;
begin
  Result := WindowFromPoint(Pt);
  if Result = 0 then
    Exit;
  Result := GetAncestor(Result, GA_ROOT);
  repeat
    ClientPt := Pt;
    ScreenToClient(Result, ClientPt);
    Child := ChildWindowFromPointEx(Result, ClientPt, CWP_SKIPINVISIBLE or CWP_SKIPTRANSPARENT);
    if (Child = 0) or (Child = Result) then
      Break;
    Result := Child;
  until False;
  GetWindowThreadProcessId(Result, Pid);
  if Pid = GetCurrentProcessId then
    Result := 0;
end;

end.
