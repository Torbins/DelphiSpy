library DelphiSpyInspectFmx290;

{ Inspector for FireMonkey targets built with Delphi 12 runtime packages
  (fmx290.bpl). Build with Delphi 12 and the runtime package rtl only (see
  build.cmd): the inspector reaches the target's FMX objects through RTTI and
  links no FMX unit (DelphiSpy.FmxInspector). }

{$IF CompilerVersion <> 36}
  {$MESSAGE FATAL 'DelphiSpyInspectFmx290 must be built with Delphi 12 (rtl290).'}
{$IFEND}

uses
  DelphiSpy.Protocol in '..\Common\DelphiSpy.Protocol.pas',
  DelphiSpy.MemoryManager in 'DelphiSpy.MemoryManager.pas',
  DelphiSpy.Target in 'DelphiSpy.Target.pas',
  DelphiSpy.Properties in 'DelphiSpy.Properties.pas',
  DelphiSpy.Members in 'DelphiSpy.Members.pas',
  DelphiSpy.Report in 'DelphiSpy.Report.pas',
  DelphiSpy.ControlPath in 'DelphiSpy.ControlPath.pas',
  DelphiSpy.IdleWait in 'DelphiSpy.IdleWait.pas',
  DelphiSpy.Input in 'DelphiSpy.Input.pas',
  DelphiSpy.RttiAccess in 'DelphiSpy.RttiAccess.pas',
  DelphiSpy.FmxInspector in 'DelphiSpy.FmxInspector.pas';

exports
  DelphiSpyInspect,
  DelphiSpyRequest;

begin
end.
