library DelphiSpyInspect370;

{ Inspector for targets built with Delphi 13 runtime packages (rtl370/vcl370).
  Build with Delphi 13 and runtime packages rtl;vcl only (see build.cmd). }

{$IF CompilerVersion <> 37}
  {$MESSAGE FATAL 'DelphiSpyInspect370 must be built with Delphi 13 (rtl370/vcl370).'}
{$IFEND}

uses
  DelphiSpy.Protocol in '..\Common\DelphiSpy.Protocol.pas',
  DelphiSpy.MemoryManager in 'DelphiSpy.MemoryManager.pas',
  DelphiSpy.Target in 'DelphiSpy.Target.pas',
  DelphiSpy.Properties in 'DelphiSpy.Properties.pas',
  DelphiSpy.Members in 'DelphiSpy.Members.pas',
  DelphiSpy.Report in 'DelphiSpy.Report.pas',
  DelphiSpy.Expr in 'DelphiSpy.Expr.pas',
  DelphiSpy.Adapters in 'DelphiSpy.Adapters.pas',
  DelphiSpy.ElementReport in 'DelphiSpy.ElementReport.pas',
  DelphiSpy.ControlPath in 'DelphiSpy.ControlPath.pas',
  DelphiSpy.IdleWait in 'DelphiSpy.IdleWait.pas',
  DelphiSpy.Input in 'DelphiSpy.Input.pas',
  DelphiSpy.VclProperties in 'DelphiSpy.VclProperties.pas',
  DelphiSpy.Inspector in 'DelphiSpy.Inspector.pas';

exports
  DelphiSpyInspect,
  DelphiSpyRequest;

begin
end.
