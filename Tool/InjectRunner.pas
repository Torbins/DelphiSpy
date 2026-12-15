unit InjectRunner;

{ Runs requests to the inspector on background threads. TInjectRunner starts
  the DelphiSpyInject.exe that matches the target's bitness, optionally feeds it
  a request on stdin, and collects the JSON it writes to stdout (see
  DelphiSpy.InjectorExe). TRemoteRunner sends a request to an application that
  links DelphiSpy.Server. }

interface

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.Types, DelphiSpy.RemoteClient;

type
  // Frees itself. OnDone runs on the main thread; read Output there.
  TRequestRunner = class(TThread)
  protected
    FOutput: string;
    FServer: string;
  public
    constructor Create(OnDone: TNotifyEvent);
    // The JSON reply
    property Output: string read FOutput;
    // The TRemoteServer.ManagerId of a TRemoteRunner, '' for a TInjectRunner
    property Server: string read FServer;
  end;

  TInjectRunner = class(TRequestRunner)
  private
    FInjector, FArgs: string;
    FInput: TBytes;
  protected
    procedure Execute; override;
  public
    // Injector from InjectorFor; Input goes to its stdin (for --request -)
    constructor Create(const Injector, Args: string; const Input: TBytes; OnDone: TNotifyEvent);
  end;

  TRemoteRunner = class(TRequestRunner)
  private
    FClient: TRemoteClient;
    FRequest: string;
  protected
    procedure Execute; override;
  public
    // Client must stay connected until OnDone
    constructor Create(Client: TRemoteClient; const Request: string; OnDone: TNotifyEvent);
  end;

implementation

uses
  DelphiSpy.Protocol, DelphiSpy.InjectorExe;

{ TRequestRunner }

constructor TRequestRunner.Create(OnDone: TNotifyEvent);
begin
  // Started by AfterConstruction, once the descendant's fields are set
  inherited Create(False);
  FreeOnTerminate := True;
  OnTerminate := OnDone;
end;

{ TInjectRunner }

constructor TInjectRunner.Create(const Injector, Args: string; const Input: TBytes; OnDone: TNotifyEvent);
begin
  FInjector := Injector;
  FArgs := Args;
  FInput := Input;
  inherited Create(OnDone);
end;

procedure TInjectRunner.Execute;
begin
  FOutput := RunInjector(FInjector, FArgs, FInput);
end;

{ TRemoteRunner }

constructor TRemoteRunner.Create(Client: TRemoteClient; const Request: string; OnDone: TNotifyEvent);
begin
  FClient := Client;
  FRequest := Request;
  FServer := Client.Server.ManagerId;
  inherited Create(OnDone);
end;

procedure TRemoteRunner.Execute;
begin
  try
    FOutput := FClient.Request(FRequest, DelphiSpyRemoteTimeout);
  except
    on E: Exception do
      FOutput := ErrorJson('The request failed: ' + E.Message);
  end;
end;

end.
