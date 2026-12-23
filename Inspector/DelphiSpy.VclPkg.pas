unit DelphiSpy.VclPkg;

{ The exports of the package inspectors (DelphiSpyInspectNNN.dll): packages
  that require the target's rtl and vcl packages, built with the extension
  dll. The hook stub calls their Initialize export after loading them, and
  they call their Finalize export themselves when the target ends
  (DelphiSpy.TargetEnd). }

interface

implementation

uses
  DelphiSpy.Inspector, DelphiSpy.TargetEnd;

exports
  DelphiSpyInspect,
  DelphiSpyRequest,
  DelphiSpyActive;

end.
