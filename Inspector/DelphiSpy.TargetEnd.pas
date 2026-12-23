unit DelphiSpy.TargetEnd;

{ When the target ends, the package inspectors (DelphiSpyInspectNNN.dll)
  finalize themselves before the target finalizes its own units.

  They share the target's runtime packages (rtl, vcl). A library built with
  runtime packages initializes, when it is loaded, every unit it uses, those
  of the packages too: units that the target initialized already only count
  one more user. Paris (a Delphi 11 target with runtime packages) then never
  ended cleanly once an inspector library had been loaded, even one that did
  nothing but use System.SysUtils: when Paris's Halt0 finalized its units,
  those of rtl280 were still in use by the inspector and stayed initialized,
  and Paris crashed (0xC0000005 in rtl280.bpl) or hung while it unregistered
  its module.

  So the package inspectors are packages, built with the extension dll, like
  the no-packages ones: loading one initializes nothing; the hook stub calls
  its Initialize export, and this unit calls its Finalize export from the
  target's ExitProc. The inspector's System is the target's (rtl package),
  and Halt0 calls the exit procedures before it finalizes any unit, while
  the target's objects, the VCL and the memory manager all still work. The
  inspector's units are finalized then, and the target finalizes the units
  of its packages as it would without the inspector.

  The inspector stays loaded but must not be called after that:
  DelphiSpyActive tells the hook stub, and TargetEnded the exports.

  Linked into the target itself (DelphiSpy.Server), there is no Finalize to
  call: the exit procedure only tells TargetEnded. In the no-packages
  inspectors, which have a System of their own whose Halt0 never runs,
  DelphiSpy.SelfFinalize does the same work. }

interface

uses
  Winapi.Windows;

// The target is ending: the inspector finalized itself and must not be used
function TargetEnded: Boolean;
// For the hook stub: False once the inspector finalized itself
function DelphiSpyActive: BOOL; stdcall;

implementation

{$WARN SYMBOL_DEPRECATED OFF}
{$WARN SYMBOL_PLATFORM OFF}

type
  TPackageProc = procedure;

var
  Watching, Ended: Boolean;
  NextExitProc: Pointer;

function TargetEnded: Boolean;
begin
  Result := Ended;
end;

function DelphiSpyActive: BOOL; stdcall;
begin
  Result := not Ended;
end;

procedure InspectorExitProc;
var
  Finalize: TPackageProc;
begin
  // Halt0 calls ExitProc until it is nil: the target's own exit procedures next
  ExitProc := NextExitProc;
  NextExitProc := nil;
  Ended := True;
  OutputDebugString('DelphiSpy: the target ends; the inspector finalizes itself');
  // The units of this package, this one too; the code stays loaded
  @Finalize := GetProcAddress(HInstance, 'Finalize');
  if Assigned(Finalize) then
    try
      Finalize;
    except
      // The target is ending: there is no one to tell
    end;
end;

initialization
  // Called by the hook stub's Initialize, on the target's GUI thread
  Watching := True;
  NextExitProc := ExitProc;
  ExitProc := @InspectorExitProc;
finalization
  // Unchained when finalized otherwise (the hook stub's Finalize of an
  // inspector that doesn't match the target), if still first
  if Watching and not Ended and (ExitProc = @InspectorExitProc) then
    ExitProc := NextExitProc;
end.
