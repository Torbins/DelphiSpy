# DelphiSpy

Inspect, and change, controls of a running Delphi VCL or FireMonkey (FMX) application that is built **with runtime packages**, or, with some limits, without them (see [Targets without runtime packages](#targets-without-runtime-packages) and [FireMonkey targets](#firemonkey-targets)).
Drag the finder (crosshair) from DelphiSpy onto a control and release.
DelphiSpy loads an inspector DLL into the target process. The DLL shares the target's `rtlNNN.bpl`/`vclNNN.bpl`, so it sees the target's real VCL objects.

Shown for the picked control:

- **Name**, class and unit, and the module (exe/bpl) that defines the class
- Owner path (`frmMain.fraHeader.btnSave`), parent path, and the owning form with its unit
- **Select path**: paths that select the control, written like XPath, for `DelphiSpyCli.exe --select` (see [Control paths](#control-paths)): by name (`/frmMain//btnSave`), by the names of its parents (`/frmMain/pnlBottom/btnSave`), by classes (`/TfrmMain/TPanel[2]/TButton`), by its text (`/frmMain//TButton[@Caption='Save']`) and by another property that tells it apart (`Action`, `Hint`, `HelpKeyword`, `Tag`...). Only paths that select this control and no other are listed; **Copy path** copies the one shown.
- Published properties, the `TControl`/`TWinControl` properties the class doesn't publish (`Caption`, `Color`, `Visible`, `TabOrder`...), public record properties (`BoundsRect`, `ClientRect`), and **event handlers**, e.g. `OnClick = TfrmMain.btnSaveClick`. The handler is reported for the class that declares it (a base form, when forms inherit), with its unit.
- Bound action and its `OnExecute` handler, class hierarchy, raw JSON, and a history of picks
- **Parents**: the control tree of the form, unfolded down to the picked control, with all children of each parent on the way. Unfold any control to list its children (read from the target on demand). Select a control to inspect it instead.
- **Forms**: the forms the inspected application has created, hidden ones too, with their class, caption and state; `>` marks the form of the inspected control. Select a form (or press Enter, or double-click it) to inspect it, then browse its controls on the **Parents** tab. The list is read again whenever the tab is shown, or with **Refresh**. It follows the application of the shown control, or the connected remote application while no local control is shown.

Graphic controls (`TLabel`, `TSpeedButton`, `TImage`...) and disabled controls are found too. Delphi 10.4 (270), 11 (280), 12 (290) and 13 (370) targets are supported, both 32- and 64-bit. Delphi 13 jumped in its package numbering: its packages are `rtl370.bpl`, `vcl370.bpl` and `fmx370.bpl` (BDS 37.0), so its inspectors carry the suffix 370. So are the forms of FireMonkey applications, their controls, and the objects of the controls' styles.

Applications on other computers of the network can be inspected too, if they link the unit `DelphiSpy.Server` (`DelphiSpy.FmxServer` for FireMonkey; see [Inspecting over the network](#inspecting-over-the-network)).

## Editing properties

Double-click a property (or select it and press Enter, or **Edit...**) to change it in the target. Gray properties are read-only. **Refresh** (F5) reads the control again.

- **Editable**: published properties of simple types: integers, characters, floats and dates, strings, enumerations (including `Boolean`), and sets. Colors (`clRed`, `$00BBGGRR`), cursors (`crHandPoint`) and shortcuts (`Ctrl+S`) take names.
- Also the properties `TControl` and `TWinControl` declare public or protected, so classes that don't publish them still get them (column *Scope*): `Visible`, `Enabled`, `Align`, `Anchors`, `BiDiMode`, `ClientWidth`, `ClientHeight`, `ShowHint`, `StyleElements`, `StyleName`, `Caption`, `Text`, `Color`, `ParentColor`, `ParentFont`, `ParentShowHint`, `ParentBiDiMode`, `AutoSize`, `DragMode`, `DragKind`, `DragCursor`; for windowed controls also `TabOrder`, `TabStop`, `DoubleBuffered`, `ParentDoubleBuffered`, `Bevel*`, `BorderWidth`, `Ctl3D`, `ParentCtl3D`, `ParentBackground`, `ImeMode`, `ImeName`, and read-only `Showing`. The list is `RegisterExtraProps` in `Inspector\DelphiSpy.VclProperties.pas`. Without runtime packages, the protected ones are read-only (see [Targets without runtime packages](#targets-without-runtime-packages)).
- **Object and record properties** are read-only themselves, but unfold, like in the Object Inspector, to their members, which are read and edited like the control's properties. Click the plus box, double-click the property, or select it and press Enter or the Right arrow (Left folds it again, or goes to the property a member belongs to). Typing a filter lists the matching properties at any depth by their path (`Font.Size`).
  - Objects (`Font`, `Margins`, `Constraints`, `TLabeledEdit.EditLabel`...) unfold to their published and public properties (scope `public`, e.g. `Items.Count` and `Items.CommaText` of a combo box), and collections (`TStatusBar.Panels`, `TListView.Columns`) to their items, `[0]`, `[1]`... (the first 100). So do the `Items` of list views and tree views (tree nodes in tree order, parents before their children), whose items have public properties only (`Items[0].Caption`, `Items[0].SubItems`, `Items[1].Text`, `Items[1].Level`). Public properties whose getters change the object are left out: reading `TPicture.Bitmap`, `Icon`, `Metafile` or `WICImage` turns a picture of another kind (the PNG of a `TImage`) into one of that kind. Properties that refer to other components (`Action`, `PopupMenu`, `Images`) are not unfolded; inspect those components instead. Each object is unfolded once per report, up to 4 levels deep.
  - Records can't be published, so they come from the public properties of the class (`BoundsRect`, `ClientRect`, `ClientOrigin` of every control). They unfold to their fields, nested records too (`BoundsRect.TopLeft.X`). Editing a field reads the record from the property, changes the field, and passes the record to the property's setter. The fields of a record property without a setter (`ClientRect`) are read-only.
- **Not editable**: events, variants, and `Name`. Renaming at run time breaks `FindComponent` lookups and the paths DelphiSpy shows.

The editor offers names for enumerations, sets, colors and cursors. If the target refuses a value (not an integer, out of range, an exception from the setter), the editor opens again with the error.

## Build

```bat
build.cmd            :: tool, injectors, hook and inspector DLLs, plus test targets
build.cmd notests    :: skip the test targets
```

Requires Delphi 10.4 (BDS 21.0), 11 (BDS 22.0), 12 (BDS 23.0) and 13 (BDS 37.0). The tool, the injectors and the hook are built with Delphi 11; each inspector with the Delphi version it is for. Set `BDS21` / `BDS22` / `BDS23` / `BDS37` if they are not in the default folders.
Output:

```
bin\DelphiSpy.exe                       UI (Win32, no packages)
bin\DelphiSpyCli.exe                    CLI client: finds the target, runs the right injector
bin\DelphiSpyRemote.exe                 CLI client for applications that link DelphiSpy.Server
bin\x86\  bin\x64\
    DelphiSpyInject.exe                 injector (also a CLI, see below)
    DelphiSpyHook.dll                   hook stub, no packages
    DelphiSpyInspect270.dll             inspector for rtl270/vcl270 targets (Delphi 10.4)
    DelphiSpyInspect280.dll             inspector for rtl280/vcl280 targets (Delphi 11)
    DelphiSpyInspect290.dll             inspector for rtl290/vcl290 targets (Delphi 12)
    DelphiSpyInspect370.dll             inspector for rtl370/vcl370 targets (Delphi 13)
    DelphiSpyInspectNoPkg270.dll        inspector for Delphi 10.4 targets without runtime packages
    DelphiSpyInspectNoPkg280.dll        inspector for Delphi 11 targets without runtime packages
    DelphiSpyInspectNoPkg290.dll        inspector for Delphi 12 targets without runtime packages
    DelphiSpyInspectNoPkg370.dll        inspector for Delphi 13 targets without runtime packages
    DelphiSpyInspectFmx270.dll          inspector for FireMonkey targets with fmx270 (Delphi 10.4)
    DelphiSpyInspectFmx280.dll          inspector for FireMonkey targets with fmx280 (Delphi 11)
    DelphiSpyInspectFmx290.dll          inspector for FireMonkey targets with fmx290 (Delphi 12)
    DelphiSpyInspectFmx370.dll          inspector for FireMonkey targets with fmx370 (Delphi 13)
    DelphiSpyInspectFmxNoPkg270.dll     inspector for Delphi 10.4 FireMonkey targets without runtime packages
    DelphiSpyInspectFmxNoPkg280.dll     inspector for Delphi 11 FireMonkey targets without runtime packages
    DelphiSpyInspectFmxNoPkg290.dll     inspector for Delphi 12 FireMonkey targets without runtime packages
    DelphiSpyInspectFmxNoPkg370.dll     inspector for Delphi 13 FireMonkey targets without runtime packages
```

Deploy the whole `bin` folder; DelphiSpy picks `x86` or `x64` by the target's bitness.

## How it works

1. DelphiSpy resolves the deepest window under the cursor and checks the target's bitness and elevation. It then runs `bin\<arch>\DelphiSpyInject.exe --hwnd <h> --x <x> --y <y>`.
2. The injector installs a `WH_CALLWNDPROC` hook with `DelphiSpyHook.dll` on the target window's thread and sends it a query message. That loads the stub into the target. The stub runs on the target's **GUI thread**, so touching VCL objects is safe there.
3. The stub checks which `vclNNN.bpl` is loaded and loads the matching `DelphiSpyInspectNNN.dll` from its own folder. If none is loaded, it loads a no-packages inspector instead (see below). For a FireMonkey form, it does the same with `fmxNNN.bpl` and the FMX inspectors (see [FireMonkey targets](#firemonkey-targets)).
4. The inspector runs `FindControl(hwnd)` (walking to the parent window for non-VCL child windows), then `ControlAtPos` for graphic controls. It collects the data and sends JSON back with `WM_COPYDATA`. The injector prints it to stdout.

The inspector DLL stays loaded in the target after the first pick, because unloading package-based DLLs from a live app is risky. Later picks reuse it.

The package inspectors are packages built with the extension `dll` (`Inspector\DelphiSpyInspectNNN.dpk`, requiring `rtl` and `vcl`), not libraries. A library built with runtime packages initializes every unit it uses when it is loaded, those of the packages too. The target's own units then stay initialized when the target finalizes them, and a target such as a Delphi 11 application with runtime packages crashed (0xC0000005 in `rtl280.bpl`) or hung when it ended, even after an inspector that had only been loaded. Loading a package initializes nothing: the stub calls its `Initialize` export, and the inspector chains itself into the target's `ExitProc` (`Inspector\DelphiSpy.TargetEnd.pas`). `Halt` calls the exit procedures before it finalizes any unit, so the inspector calls its own `Finalize` there, and the target then ends as it would without it. After that the inspector answers with an error.

Edits and refreshes run `DelphiSpyInject.exe --hwnd <h> --request -` with a JSON request on stdin. The injector copies it into an unnamed file mapping and duplicates the handle into the target, so it depends on no named object and no access rights. It then sends a request message through the same hook. The inspector finds the control by its address from the report, but only among live controls (the window tree of `<h>`, then every form), so a stale address is never dereferenced. It sets the property on the GUI thread and replies with a fresh report. The reply's `window.hwnd` is the control's current window, because some property changes recreate window handles.

## Targets without runtime packages

A target that loads no `vclNNN.bpl` links the VCL statically, so it has its own copy of the RTL and VCL. DelphiSpy then falls back to a no-packages inspector, `DelphiSpyInspectNoPkgNNN.dll`. It is a package without a `requires` clause, so it contains the RTL itself, built with the extension `dll` (`Inspector\DelphiSpyInspectNoPkgNNN.dpk`). It links no VCL unit. As with any package, its DllMain doesn't initialize or finalize its units; its exports `Initialize` and `Finalize` do:

- The stub loads one only if the picked window (or a parent window) has the property that the VCL gives every window it creates (`Delphi` + process ID). It tries the inspectors newest version first. Each checks that the target's `TComponent` has its own size and published properties, and that the target's `TControl` and `TWinControl` have the sizes they have in its Delphi version, which means the same Delphi version. An inspector that doesn't match is unloaded again. The one that matches stays loaded.
- The stub calls `Initialize` after loading an inspector (and `Finalize` before unloading one that doesn't match). The inspector subclasses the target's `TApplication` window and calls its own `Finalize` when that window gets `WM_DESTROY`, at the end of `TApplication.Destroy`, while the target's memory manager still works. It then writes `DelphiSpy: the inspector finalized itself with the application window` with `OutputDebugString`. If the process ends otherwise, the inspector is not finalized at all.
- The target's objects are not instances of the inspector's classes, though their RTL classes have the same layout. So the inspector finds controls through that window property instead of `FindControl`. It tells VCL classes by name, and enumerates the process' windows instead of `Screen.Forms`, so forms without a window yet are not listed. It reads and sets properties, and calls `ControlAtPos`, through the target's RTTI: the getters, setters and methods that run are the target's own code. Texts are read with `WM_GETTEXT`, sent through the control's `WindowProc` as `TControl.Perform` does, and window handles from `TWinControl`'s field, so that reading creates no window.
- The `TControl` and `TWinControl` properties declared public (`Visible`, `Align`, `TabOrder`, `StyleName`...) are edited as with packages. Those declared protected (`Caption`, `Text`, `Color`, `ParentColor`, `ParentFont`, `ParentShowHint`, `ParentBiDiMode`, `AutoSize`, `DragMode`, `DragKind`, `DragCursor`, `Bevel*`, `BorderWidth`, `Ctl3D`, `ParentCtl3D`, `ParentBackground`, `ImeMode`, `ImeName`) have no RTTI, and their setters can't be reached: they are read-only, read from the private fields behind them (`FColor`...), from `WM_GETTEXT`, or from `ControlStyle`. Classes that publish them (`TButton.Caption`, `TPanel.Color`) get them editable as published properties.
- Names of colors and cursors come from `System.UIConsts`, shortcut names (`Ctrl+S`) from DelphiSpy's own copy of `Vcl.Menus`' `ShortCutToText`, written the way the target's Delphi version writes them.
- **Memory manager.** Strings cross between the target's code and the inspector's in both directions. If the target uses `ShareMem` (`borlndmm.dll` is loaded), the inspector installs `borlndmm.dll`'s functions with `SetMemoryManager` before anything is allocated, so both use the same memory manager. If the target shares its memory manager with `SimpleShareMem` (or FastMM's ShareMM), the inspector uses that one. Otherwise it keeps its own memory manager but guards it. Blocks it allocates are marked. Blocks of the target that it would free are leaked instead, and when it reallocates one, it copies the block. The report's `inspector` and `process.memoryManager` say which: `borlndmm.dll`, `shared by the target` or `own, guarded`.
- With the guarded memory manager, the target must not keep strings that the inspector allocated, because the target would free them with its own memory manager. Setters of string properties get a copy that looks like a string literal, so they copy it when they store it. String properties that are written straight to a field (`Hint`, `property X: string read FX write FX`) and AnsiString properties are read-only then. With a shared memory manager, they are editable.
- Finalizing with the application window matters most for `SimpleShareMem`: the exe frees all memory of its memory manager when it ends, but DLL would already be finalized before that. `Inspector\DelphiSpy.SelfFinalize.pas` does the same, for the FMX inspectors.

`process.vclModule` names the module that links the VCL the control belongs to (`process.vclPackage` with packages).

## FireMonkey targets

FireMonkey applications are inspected like VCL ones: with and without runtime packages, Delphi 10.4 to 13, 32- and 64-bit, through the CLI, and over the network (with `DelphiSpy.FmxServer`). The hook stub tells a FireMonkey form by the property that FMX gives the window of each form (`FIREMONKEY` + process ID, from Delphi 13 on followed by `_` + thread ID). It loads `DelphiSpyInspectFmxNNN.dll` if the target loads `fmxNNN.bpl`, and otherwise a no-packages inspector, `DelphiSpyInspectFmxNoPkgNNN.dll`: the first, newest version first, that accepts the target. It accepts targets whose `TCommonCustomForm` has the size it has in its own Delphi version (the RTL classes have the same size in 10.4 to 13; FMX's don't).

FMX controls have no windows, so some things work differently:

- **Picking.** The inspector finds the form of the window under the finder (or of its parent window, for native controls), maps the point to the form's coordinates (the window's pixels divided by the form's scale), and takes the topmost visible control whose `AbsoluteRect` holds it, in paint order. A control's `ClipChildren` hides its children outside it. `HitTest` doesn't matter, so labels are found too. Not picked are the objects of a control's style (the style object that a `TStyledControl` applies, its first child, and everything below it) and the internal containers of controls (`TContent`, such as the content of list boxes and scroll boxes, and `TStyledPresentation`): the control they belong to is reported instead, or the control inside the container (a list box item).
- **Parents** lists all child objects: controls, the objects of styles (marked `[style]`, and named by their `StyleName`, e.g. `'text': TText`, when they have no name), animations and effects. Select any of them to inspect it; the objects of a style can be edited too, until the control applies its style again.
- `bounds` are `Position.X`, `Position.Y`, `Width` and `Height`, in dp; `screenRect` comes from `AbsoluteRect`. The report's `window` is the form's window, where requests go; `style` is `true` for the objects of a style.
- **Properties.** The control's published properties and *all* its public ones (`AbsoluteRect`, `ParentedVisible`, `IsFocused`, `BoundsRect`...), since FMX has no protected properties worth reaching. Left out are `Canvas` (getters that may create one), `TFmxObject.Data` (a `TValue`), `TControl.Controls` (the same as `Children`), and `TComponent`'s `ComObject`, `VCLComObject` and `Observers`. Objects, collections and records unfold as for the VCL (`TextSettings.Font.Size`, `Margins.Left`, `Position.X`, `BoundsRect.Left`); an object that two properties return (a button's `Font` and `TextSettings.Font`) is unfolded once, below the first. Colors (`TAlphaColor`) take names (`Red`, `claRed`) or numbers (`#FF112233`, `#AARRGGBB`), cursors names (`crHandPoint`).

The FMX inspectors link no FireMonkey unit: a second FireMonkey in the target would set up platform services, windows and OLE of its own. They reach the target's FMX objects through RTTI instead (`Children`, `Parent`, `AbsoluteRect`, the style field of `TStyledControl`), and tell their classes by name. So the package inspector shares only `rtlNNN.bpl` with the target. The no-packages inspector is a package that contains the RTL, like the VCL one, with the same handling of the memory manager. But FireMonkey destroys no window of its own when an exe ends (only in a DLL), so with a target that shares its memory manager (`SimpleShareMem`), the inspector finalizes itself when the last window of the target closes instead: it watches every visible window (minimized ones and FMX's application window aside), and the target ends when the last of them is destroyed, or when none is visible and the application isn't minimized (a minimized FMX application hides its forms). It then writes `DelphiSpy: the inspector finalized itself with the last visible window` with `OutputDebugString`. That's a guess: if such a target hides all its windows while it goes on running (to the notification area, or `Visible` set to `False` in DelphiSpy), the inspector finalizes itself too early, and DelphiSpy reports that the target is closing until it restarts. With other memory managers the inspector needn't finalize itself, and doesn't watch the windows.

Not available for FireMonkey targets: names of shortcuts (`TShortCut` values are numbers), 3D objects (the `TControl3D` objects of a `TViewport3D` or `TForm3D` are listed, but not picked), and platforms other than Windows.

## Inspecting over the network

DelphiSpy can't drag its finder onto a window on another computer, nor inject anything there. Instead, the application links the unit `Server\DelphiSpy.Server.pas`, which runs an [App Tethering](https://docwiki.embarcadero.com/RADStudio/en/Using_App_Tethering) server inside it:

1. Add `DelphiSpy.Server` to the uses clause of the application's `.dpr` (or of any of its units), and DelphiSpy's `Server`, `Inspector` and `Common` folders to the project's search path. Keep it out of release builds:

   ```pascal
   uses
   {$IFDEF DEBUG}
     DelphiSpy.Server,
   {$ENDIF}
     Vcl.Forms,
   ```

   A FireMonkey application adds `DelphiSpy.FmxServer` instead, with the same folders and settings.

2. Run the application. The server starts once the main message loop runs.
3. In DelphiSpy, click **Connect...**. It lists the applications with `DelphiSpy.Server` on the local network (exe, process ID, computer, address). For a computer in another network, type its name or IP address (several, separated by `;`; an address ending in `.0` searches its /24 network) and click **Search**. Select one and **Connect**.
4. DelphiSpy lists the application's forms on the **Forms** tab and inspects the first visible one (or the first form, if all are hidden). Select another to inspect it, then browse its controls on the **Parents** tab. **F6** inspects the control at the mouse cursor of the remote computer, for whoever sits there, or when you control it over remote desktop. Properties are read and edited as for local targets.

The unit links DelphiSpy's inspector into the application, so nothing is injected: the inspector sees the application's own VCL (or FireMonkey). That works with and without runtime packages, with any memory manager, for 32- and 64-bit, and for any Delphi version the inspector compiles with (10.4, 11, 12 and 13 are tested). DelphiSpy and the application may be built with different Delphi versions.

Settings, made in the `.dpr` before `Application.Run`, or with environment variables of the application:

| Variable | Environment | |
|---|---|---|
| `DelphiSpyServerPassword` | `DELPHISPY_PASSWORD` | Password DelphiSpy must give to connect (pairing password of App Tethering). |
| `DelphiSpyServerEnabled` | `DELPHISPY_SERVER=0` | `False` keeps the server from starting. |

`StartDelphiSpyServer` and `StopDelphiSpyServer` start and stop it at any time.

- **Firewall.** App Tethering uses UDP and TCP ports 2020–2039 for discovery and pairing, and TCP ports 2040–2110 for connections, in both directions: the server connects back to DelphiSpy to send its replies. The firewall on both computers must let the application and `DelphiSpy.exe` (or `DelphiSpyRemote.exe`) through; Windows asks for each the first time it listens. If replies time out while the application responds, check the firewall on DelphiSpy's side.
- **Security.** Anyone who can reach the application and knows the password (if one is set) can read and change its controls' properties. The traffic is not encrypted. Use it on trusted networks and in debug builds only.
- Requests run on the application's GUI thread, from its message loop, like requests through the hook. If the GUI thread is busy, or a setter shows a modal dialog, the request times out after 15 seconds.
- Up to 20 App Tethering applications can run on one computer (one port each in 2020–2039).

Op `forms` lists the forms, and op `pick` reports the control at the mouse cursor, or at `"x"` and `"y"` (physical screen coordinates of the remote computer). Both need no address and work through `DelphiSpyInject.exe` too.

`bin\DelphiSpyRemote.exe` is the CLI counterpart of `DelphiSpyInject.exe` for such applications. `--list` prints the servers found; `--request` sends each line of a file or of stdin as a request, and prints each reply on a line:

```bat
bin\DelphiSpyRemote.exe --list
bin\DelphiSpyRemote.exe --list --hosts testpc;192.168.5.0
echo {"op":"forms"} | bin\DelphiSpyRemote.exe --server TestTarget.exe --password secret --request -
echo {"op":"set","address":"$02A41B20","property":"Caption","value":"Save all"} | bin\DelphiSpyRemote.exe --server "PID 1234," --request -
```

`--server` picks the server whose description (`TestTarget.exe, PID 1234, TESTPC`) or address contains the text, or by its number in the list. The exit code is 0 if every reply has `"ok":true`.

Ops `idle` and `input` work over the network too, and reply once the application is idle (see [Waiting for the target to be idle](#waiting-for-the-target-to-be-idle) and [Input](#input)): the server sends the reply when it is ready, and the client, which waits for the reply with the request's id, waits as long as the request's `"timeout"` plus 5 seconds if that is longer than its own `--timeout`:

```bat
echo {"op":"input","path":"//btnSave","click":"left","timeout":30000} | bin\DelphiSpyRemote.exe --server "PID 1234," --request -
```

## CLI / scripting

`bin\DelphiSpyCli.exe` is the easiest way in. It finds the target itself, runs the `DelphiSpyInject.exe` that matches the target's bitness (`bin\x86` or `bin\x64`), and prints the JSON reply. The exit code is 0 if every reply has `"ok":true`.

```bat
bin\DelphiSpyCli.exe --process MyApp                                :: report of its first visible form
bin\DelphiSpyCli.exe --process MyApp --caption "Customer*" --list --pretty
bin\DelphiSpyCli.exe --pid 1234 --class TfrmOptions --set Caption=Options
bin\DelphiSpyCli.exe --process MyApp --class TfrmMain --get Font.Size        :: prints just: 9
bin\DelphiSpyCli.exe --class "Tfrm*Edit" --children
bin\DelphiSpyCli.exe --at 800,600                                   :: the control at a screen point
bin\DelphiSpyCli.exe --pid 1234 --address $02A41B20 --set Font.Size=12
bin\DelphiSpyCli.exe --process MyApp --caption "Customer*" --select "//btnSave" --get Enabled
bin\DelphiSpyCli.exe --process MyApp --select "/frmMain//TButton[@Caption='OK']" --set Enabled=True
bin\DelphiSpyCli.exe --process MyApp --wait-idle 10000 --select "//lblStatus" --get Caption   :: once the app is idle
bin\DelphiSpyCli.exe --process MyApp --select "//edtName" --type "John Smith"
bin\DelphiSpyCli.exe --process MyApp --select "//TButton[@Caption='OK']" --click
bin\DelphiSpyCli.exe --process MyApp --keys "Ctrl+S"
bin\DelphiSpyCli.exe --process MyApp --topmost --keys "Esc"          :: to its topmost window (a dialog or menu)
bin\DelphiSpyCli.exe --process MyApp --class TfrmMain --filter font --pretty   :: only the properties about fonts
echo {"op":"get"} | bin\DelphiSpyCli.exe --process MyApp --request -
```

Target:

| Option | |
|---|---|
| `--process <name>` | Exe name of the process, with or without `.exe`. |
| `--pid <id>` | Process ID. |
| `--caption <text>` | Caption of a form. |
| `--class <name>` | Class name of a form (`TfrmMain`). |
| `--at <x>,<y>` | The control at a point, in physical screen pixels. |
| `--select <path>` | A control by its path, like XPath (see [Control paths](#control-paths)): within the form that `--caption` and `--class` choose, else within every form of the process; within the control of `--at` or `--address` if given. |

Names, captions and classes take the wildcards `*` and `?`, match the whole text, and are not case sensitive. `--process`, `--caption` and `--class`, or `--pid`, `--caption` and `--class`, can be combined: the target is the first form that matches all of them, visible forms first (the forms of the process with the topmost window come first). With more than one match, the reply has `"matches"`, their number. `--at` stands alone, but for `--select`. `--select` needs another target option: it never asks every Delphi process (nor the IDE). If the path selects nothing in the first form (or process) that matches, the next one is tried; if it selects more than one control, the first is the target, and the reply has `"pathMatches"`, their number. Every report lists, in `control.paths`, the paths that select its control, so a control found with `--at` or `--address` can be found again with `--select`. The forms come from op `forms`, so hidden forms are found too; without `--process` or `--pid`, though, only processes that have a window like the form are asked, which leaves out forms whose window isn't created yet.

Action (one; without one, the target's report is printed):

| Option | |
|---|---|
| `--get <property>` | Prints the value of one property, by its path (not case sensitive), as plain text: no JSON, the value whole (reports shorten values past 300 characters), and a line break. Errors go to stderr, prefixed with `Error:`, with exit code 1. |
| `--list` | The forms that match, in `forms`, with `pid` and `process` added to each. |
| `--set <property>=<value>` | Sets a property, by its path (`Caption`, `Font.Size`, `Panels[0].Text`). |
| `--children` | The target's direct children. |
| `--click`, `--right-click`, `--double-click` | Clicks the target: the center of the control, or with `--at` that point. |
| `--type <text>` | Types text into the target, which is focused first. |
| `--keys <keys>` | Presses keys in the target (focused first; for a form, its active control): chords separated by spaces, the keys of a chord by `+`, e.g. `"Ctrl+S"`, `"Tab Tab Enter"`, `"Alt+F4"`, `"Shift+Home Delete"`. |
| `--request <file \| ->` | Each line of a UTF-8 file, or of stdin, is a JSON request (see below); `address` is the target's unless the request names one. Each reply is printed on a line. |

`--topmost`, with an input action (`--click`, `--right-click`, `--double-click`, `--type`, `--keys`), sends the input to the topmost window of the target process instead of to a control: a WinAPI dialog or popup menu, which has no control (see [Input](#input)). It takes no `--at`, `--select`, `--address` or `--request`; a click takes the window's center. `--address <address>` acts on another control of the target's process, by an address from an earlier report (`control.address`, or one of `parents` and `children`). `--filter <text>` keeps the properties whose path or value contains the text, not case sensitive, like the filter box of DelphiSpy.exe: `control.properties` becomes a flat list of every property that matches, members of object and record properties included (`Font.Size`, each without its own members), and `control.propertyFilter` gives the text. It applies to every report printed, also those of `--set` and `--request`. `--pretty` indents the JSON, `--timeout <ms>` sets how long the injector waits for the reply.

`--wait-idle <ms>` first waits until the target is idle: it has processed the messages and input it had, and its `Application.OnIdle` ran (op `idle`, below). For UI automation: send input, wait, then read or act. The action follows the wait; without an action, the reply of the wait is printed (`{"ok":true,"idle":true,"waitedMs":2484}`). If the target isn't idle within `<ms>`, the reply has `"timeout":true`, the action is not done, and the exit code is 3 (`--get` writes the error to stderr).

Input (`--click`, `--type`, `--keys`, see [Input](#input)) is posted inside the target, so it needs neither the foreground nor the mouse. Its reply comes once the target has processed it and is idle again, within `--wait-idle` or 10 s (exit code 3 if not; the input was sent all the same), or at once with `--no-wait`. A hidden or disabled control (or one with a hidden or disabled parent) gets no input, as with real input, unless `--force`.

Exit codes: 0 every reply has `"ok":true`, 1 an error, 2 no arguments, 3 not idle within `--wait-idle`.

`DelphiSpyInject.exe` itself takes a window handle, and must match the target's bitness:

```bat
bin\x86\DelphiSpyInject.exe --hwnd 0x1A2B3C --x 800 --y 600    :: JSON to stdout, exit code 0 on success
bin\DelphiSpy.exe --inspect 1715004 800 600                    :: open the UI and inspect without dragging
```

Coordinates are physical screen pixels. The inspector maps them for DPI-unaware targets.

Requests take `control.address` and `window.hwnd` from an earlier report. Values are text, as reports show them:

```bat
echo {"op":"set","address":"$02A41B20","property":"Caption","value":"Save all"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --request -
echo {"op":"get","address":"$02A41B20"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --request -
```

Each entry of `control.parents`, and of the `children` lists in a report, has an `address` that works in requests too. `children` lists the direct children of the control and of each parent, with `childCount`. Op `children` returns just those, for any control:

```bat
echo {"op":"children","address":"$02A41B20"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --request -
```

Op `value` takes `"property"` too, and replies with just `address`, `property` and `value`: the whole value of that property, which reports shorten past 300 characters (marking it `"truncated":true`). `DelphiSpyCli.exe --get` uses it:

```bat
echo {"op":"value","address":"$02A41B20","property":"Hint"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --request -
```

`"property"` is a property's path: its name, or for a member of an object or record property the names joined with `.`, and collection items as `[index]`:

```bat
echo {"op":"set","address":"$02A41B20","property":"Font.Size","value":"12"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --request -
echo {"op":"set","address":"$02A41B20","property":"BoundsRect.Left","value":"20"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --request -
echo {"op":"set","address":"$02A41B20","property":"Panels[0].Text","value":"Ready"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --request -
```

### Waiting for the target to be idle

Op `idle`, with `"timeout"` in ms (default 10000), replies once the target is idle, in the sense of its framework: its message loop found no message waiting and called `Application.OnIdle` (VCL `TApplication.Idle`, FireMonkey `TApplication.DoIdle`). It works for VCL targets with and without runtime packages and for FireMonkey ones, through `DelphiSpyInject.exe` and over the network (`DelphiSpyRemote.exe` waits long enough by itself). The injector's `--timeout` must leave room for the wait:

```bat
echo {"op":"idle","timeout":10000} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --timeout 15000 --request -
```

How (`Inspector\DelphiSpy.IdleWait.pas`): the reply comes later, when the target is idle. Through `DelphiSpyInject.exe` the inspector replies "pending" at once, and the injector keeps waiting for the real reply; over the network the server sends it when it is ready. Meanwhile the inspector posts a message to a message-only window of its own. Once that message is received, everything queued before it has been handled; the next idle that begins after it, and the OnIdle handler of that idle having returned, mean the target is idle. `Application.OnIdle` is wrapped meanwhile by a link that calls the application's handler; an idle whose handler was running when the message arrived (a handler that calls `Application.ProcessMessages`) doesn't count. The application's handler gets its place back once no one waits; if the application assigns `OnIdle` during a wait (a `TApplicationEvents` created, a handler that chains to the one it found), the link wraps the new one, and links stay valid for handlers that chain to them. Several waits may run at once.

The reply is `{"ok":true,"idle":true,"waitedMs":N}`, or after the timeout `"ok":false` with `"timeout":true` and `"messageReceived"`: false if the target's message loop never got to the posted message (it is busy without pumping messages). A VCL `ShowModal` loop calls `Application.HandleMessage`, so it fires `OnIdle` like the main loop. Loops invoked through WinAPI run a nested user32 loop that never calls `HandleMessage`, so no `OnIdle` fires: dialogs (`MessageBox`, `DialogBox`, the common dialogs) and popup menus (`TrackPopupMenu`, including `TPopupMenu.Popup`). Those are caught by a second signal: a tick of the check timer after the posted message was handled. A `WM_TIMER` is generated only when the queue is empty and the thread is waiting for a message, so the tick means the loop reached that wait with everything queued before the posted message handled. Not idle in this sense: a modal loop that polls the queue without waiting (a window being dragged).

### Input

Op `input` sends simple input to its control (`Inspector\DelphiSpy.Input.pas`), with one of:

| | |
|---|---|
| `"click": "left"` | also `"right"`, `"middle"`, `"double"`: `WM_MOUSEMOVE`, then the button's down and up messages, at the control's center or at `"x"`, `"y"` (physical screen coordinates). A graphic control (`TLabel`, `TSpeedButton`) gets them through its parent's window, a FireMonkey control through its form's. FireMonkey of Delphi 10.4 takes the point of mouse messages from the cursor, so for it the inspector calls the form's `MouseMove`, `MouseDown` and `MouseUp` instead, in the same order. |
| `"text": "..."` | `WM_CHAR` for each character (line breaks as Enter), to the control, focused first. |
| `"keys": "Ctrl+S"` | `WM_KEYDOWN` and `WM_KEYUP` (`WM_SYSKEY*` with Alt) for the keys of each chord, to the focused control; `TranslateMessage` makes characters of them as for real keys. Keys: letters, digits, `F1`..`F24`, `Enter`, `Tab`, `Esc`, `Space`, `Backspace`, `Delete`, `Insert`, `Home`, `End`, `PageUp`, `PageDown`, `Left`, `Right`, `Up`, `Down`, `Apps`, `Num0`..`Num8`, `Plus`, `Minus`, or a character (`Ctrl+.`); modifiers `Ctrl`, `Shift`, `Alt`, `Win`. |

```bat
echo {"op":"input","path":"//edtName","text":"John"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --timeout 15000 --request -
```

The messages are posted from inside the target, on its GUI thread, as the input would arrive: no window has to be in the foreground, the mouse doesn't move, and a locked or disconnected session is fine. The state of the modifier keys and mouse buttons (what `GetKeyState` returns while the messages are processed) is set by steps posted in between to a window of the inspector. Over the network the input works the same.

The reply has `input` (the kind), `address`, `hwnd` (the window the messages went to), `posted` (messages posted) and `focusError` if the control couldn't be focused; with `"wait"` (the default), it comes once the input was processed and the target is idle again (as op `idle`, within `"timeout"` ms), with `idle` and `waitedMs`. `"force": true` sends input to a hidden or disabled control too, though a disabled window may still ignore it. Input doesn't pass through low-level keyboard or mouse hooks, or `GetAsyncKeyState`.

Op `input` also takes a window, not a control: `"hwnd"` (an Int64 number or a decimal or `$hex` string) or `"topmost": true` for the topmost window of the process. That reaches WinAPI dialogs (`#32770`) and popup menus (`#32768`), which are not VCL or FireMonkey controls, and VCL modal forms are reached the same way if their controls aren't at hand. A click goes to the child window at the point (a dialog's button), else to the window itself (a menu item); keys and text go to the focused window inside it, else to the window itself, which its modal loop routes. The reply has `hwnd` instead of `address`:

```bat
echo {"op":"input","hwnd":1715004,"click":"left","x":800,"y":600} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --timeout 15000 --request -
echo {"op":"input","topmost":true,"keys":"Down Enter"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --timeout 15000 --request -
```

Op `windows` (VCL targets) lists the windows of the process, so a dialog or menu can be found first: without `"hwnd"`, the top-level windows, menus and dialogs included, with `"topmost"` the handle of the topmost visible one; with `"hwnd"`, the child windows of that window. Each entry has `hwnd`, `className`, `text`, `rect` (physical screen coordinates), `visible` and `enabled`:

```bat
echo {"op":"windows"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --request -
echo {"op":"windows","hwnd":1715004} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --request -
```

### Control paths

Instead of `"address"`, ops `get`, `set`, `value` and `children` take `"path"`, a path to the control written like XPath (`Inspector\DelphiSpy.ControlPath.pas`). With both, the path is looked for within the control of `"address"`. The reply has `"pathMatches"`; a path that selects nothing gives an error with `"notFound":true`.

```bat
echo {"op":"get","path":"/frmMain//btnSave"} | bin\x86\DelphiSpyInject.exe --hwnd 1715004 --request -
```

The tree is the application's forms and the parent-child nesting of their controls, as the Parents tab shows it (FireMonkey style objects included). A path is steps separated by `/` (children) or `//` (descendants at any depth); one that starts with `/` starts at the forms:

| Path | Selects |
|---|---|
| `/frmMain//btnSave` | `btnSave` anywhere on `frmMain` |
| `/frmMain/pnlBottom/btnSave` | by the names of all its parents |
| `/TfrmMain/TPanel[2]/TButton[1]` | by classes; `[n]` counts the siblings that match, from 1; `[last()]` |
| `//TButton[@Caption='OK']` | by a property: any property path of the report (`@Font.Name`, `@BoundsRect.Left`); values as reports show them, references to components by name (`@Action='actSave'`) |
| `//*[contains(@Hint,'customer') and @Visible='True']` | also `!=`, `starts-with()`, `ends-with()`, `or`, `not()`, `(...)`, `[@Prop]` (not empty) |
| `//btnSave/..` | `.` and `..`: the control itself and its parent |

A step matches a control whose `Name`, FireMonkey `StyleName` or class name is the step, with the wildcards `*` and `?`, not case sensitive; `*` matches any control. Comparisons are not case sensitive either. Texts are quoted with `'` or `"` (a quote doubled inside); numbers and words need no quotes. Matches are in tree order: the forms' order, then depth first.

`--request <file>` reads the request from a UTF-8 file instead. A `set` reply adds `"changed": {"property", "oldValue", "newValue"}`. Each property in a report has `name`, `path`, `kind` (`class` and `record` for object and record properties), `scope` (`field` for record fields, `item` for collection items) and `editable`. Object and record properties that unfold have their members in `properties`. `control.types` lists the names of the editable enumeration, set, color and cursor types, also those of members.

### Adapters: controls of third-party libraries

Some libraries paint parts of a control themselves, so they aren't controls (the buttons of a DevExpress toolbar are `TdxBarButton` items that a `TdxBarControl` paints), or show controls that have no `Parent` (DevExpress docks its bars into a dock control's window). Adapters tell DelphiSpy about them without code for that library in DelphiSpy: rules in `bin\Adapters\Vcl\*.json` for VCL applications and `bin\Adapters\Fmx\*.json` for FireMonkey ones, which have other controls (copied from `Adapters\Vcl` and `Adapters\Fmx` by `build.cmd`; the environment variable `DELPHISPY_ADAPTERS` can list more folders, with `Vcl` and `Fmx` folders inside), whose expressions are evaluated through RTTI in the target (`Inspector\DelphiSpy.Adapters.pas`, `Inspector\DelphiSpy.Expr.pas`). The files are read again when they change; mistakes are reported in `adapterErrors` of the next report.

```json
{
  "adapters": [
    { "class": "TdxDockControl",
      "controls": { "items": "Bars", "where": "Control <> nil and RealDockControl = Host", "select": "Control" } },
    { "class": "TdxBarControl", "parent": "Bar.RealDockControl" },
    { "class": "TCustomdxBarControl",
      "elements": { "items": "ItemLinks", "where": "Control <> nil", "object": "Item",
                    "name": "Item.Name", "text": "Item.Caption", "bounds": "ItemRect" },
      "hitTest": "ItemAtPos(Point).ItemLink" }
  ]
}
```

An adapter applies to the class named `class` and its descendants:

- `controls` adds controls to its children: `items` is a list (a `TCollection`, an object with `Count` and a default indexed property, or an array), `where` keeps an item, `select` takes the control from it.
- `parent` gives a control without a `Parent` its parent in the tree.
- `elements` adds **virtual elements**: parts that the control paints. `object` is the object whose properties the element shows and edits (the `TdxBarButton`); `name`, `class`, `text`, `hint`, `enabled`, `visible` default to the object's; `bounds` is a `TRect` in the control's client coordinates. `hitTest` finds the item at `Point` when picking; without it, the bounds decide.
- `elements` can be a list of rules (a grid's column headers, then its rows), and a rule can have `elements` of its own: the elements of each of its elements (the cells of a row). Picking goes down to the deepest element at the point.
- A rule's `properties` are more values of the element (`Row`, `Column`, `Value`), shown first in its report with the scope `element`, read with `--get`, and tested by paths: `//TcxGridCell[@Row='3' and @Column='Company']`. `identity` names those that tell elements apart, for the path that reports offer. `key` identifies an item, so that its element keeps its address when the control makes its items anew (grids recreate their view infos when they scroll).
- `vars` next to `elements` are computed on the control each time elements are listed, for all the rules; a rule's `vars` once for its list, its `let` for each item, before `where`.

Expressions read published and public properties, private fields (`FDataLink`), indexed properties (`ItemLinks[0]`, `Cells[1, 2]`), record fields (`ItemRect.Left`), variants (as the values they hold), and call public methods (`ItemAtPos(Point)`), with `=`, `<>`, `<`, `>`, `<=`, `>=`, `and`, `or`, `not`, `+`, `-`, `*`, `nil`, `true`, `false`, numbers and texts in quotes. Functions: `Point`, `PointF`, `Rect`, `OffsetRect`, `Assigned`, `If`, `Min`, `Max`, `IsKindOf`, `Count`, `Str`, `FormatDateTime` (with invariant settings, for paths that don't depend on the locale), the operators `div` and `mod`; for lists `Range(n)`, `Range(from, to)`, `Map(list, e)`, `Filter(list, c)`, `Find(list, c)`, `Sum(list, e)`, where `Self` is the item in `e` and `c`; and `WithProp(obj, 'Prop', value, e)`, which sets a property for the time `e` is evaluated (a data link's `ActiveRecord`, to read a row that isn't the current one). `Self` is the control or the owner's item (in `vars`, `items`, `hitTest`) or the item; `Host` is the control, `Parent` the item of the element a nested rule belongs to, `Index` the item's index and `Object` the element's object. `--eval <expression>` (op `eval`) evaluates an expression on a control or element, to write adapters:

```bat
bin\DelphiSpyCli.exe --process DxCtrl --select //TcxGridSite --eval "ViewInfo.RecordsViewInfo[0].CellViewInfos[1].Text"
```

Elements are picked, listed in `children` (with `"element": true` and their `text`), selected by paths (`/Form1//dxBarButton2`, `/Form1/DBGrid1/Row2/Company`, `//TdxBarButton[@Caption='Save']`), read and edited (`--get Down`, `--set ButtonStyle=bsChecked`), clicked at their center (`--click`) and typed into (`--type`; the text goes to the window inside the control that has the focus, such as a grid's in-place editor) like controls. Their reports have `control.element` (the rule, the host control's and the owner's address, the object's class). Adapters work in all inspectors: VCL and FireMonkey, with and without runtime packages, and with `DelphiSpy.Server` and `DelphiSpy.FmxServer`. Without runtime packages, their expressions run on the target's objects through the target's RTTI. For FireMonkey controls, `bounds` are in the control's coordinates (dp), which its `LocalToAbsolute` maps to the form's. In `Adapters\Vcl`:

- `DevExpress.Bars.json`: ExpressBars' docked bars and their items.
- `DevExpress.Grid.json`: ExpressQuantumGrid table views on the grid's site: column headers (`TcxGridColumnHeader`), data rows (`TcxGridRow`, named `Row<n>` by their index in the view) and cells (`TcxGridCell`, named by their column's `Name`, with `Row`, `Column`, `Value`, `Focused`). Cells of columns scrolled out of view are listed too, with their text but without bounds.
- `DevExpress.Scheduler.json`: ExpressScheduler's current view (day, week, weeks, time grid, year, agenda, Gantt): events (`TcxSchedulerEvent`, named `Event<ID>`, with `Caption`, `Start`, `Finish`, `Resource`, `Location`, `Selected`), time slots (`TcxSchedulerTimeSlot`, with `Start`, `Finish`, `Resource`, `Selected`), day and resource headers; and the date navigator's months (`Month<yyyymm>`) and days (`Day<yyyymmdd>`). Dates are written `yyyy-mm-dd hh:nn` whatever the locale: `//TcxSchedulerTimeSlot[@Start='2016-12-01 10:00' and @Resource='FOX FOOTY']`, `//Day20161115`. The views and the navigator are sub-controls without windows; their view infos are protected, read through `FViewInfo`, and measured from the sub-control's corner (`OffsetRect(Bounds, ...)`).
- `DBGrid.json`: `TDBGrid` titles, visible rows (`Row<n>` by `RecNo - 1`) and cells (named by `FieldName`), of all the columns: those scrolled out of view are listed with their text, without bounds and with `visible` false. `CellRect` is protected, so the bounds come from `MouseCoord` and the columns' widths; texts of rows other than the current one are read with `ActiveRecord` switched, as the grid paints them.

In `Adapters\Fmx`:

- `Calendar.json`: `TCalendar`'s days (`TCalendarDay`, named `Day<yyyymmdd>`, with `Date`, `Selected`, `InMonth`) and its `Prev`, `Next` and `Today` buttons: `//calDate/Day20240520`, `//TCalendarDay[@Date='2024-05-20']`.
- `Grid.json`: `TGrid` and `TStringGrid`: column headers (`TGridColumnHeader`), visible rows (`TGridRow`, `Row<n>`) and cells (`TGridCell`, named by the column's `Name`, else its `Header`, with `Row`, `Column`, `Value`, `Selected`). `CellRect` is in the coordinates of the grid's scrolling content, which `LocalToAbsolute` and the grid's `AbsoluteToLocal` map to the grid's; values come from `Model.GetValue`.

In FireMonkey, picking takes the element of the nearest control with adapter elements: the controls in a grid's content (its columns) give way to the grid's cells.

Grid adapters list the rows on screen: scroll (`--keys PageDown`, `--keys "Ctrl+End"`) to reach others.

## Tests

`Test\run-tests.ps1` starts the test targets: 10.4/11/12/13 × x86/x64 with packages, and without packages (plain, with `ShareMem` and with `SimpleShareMem`). It inspects their controls through the CLI, edits some of their properties, checks the JSON, and checks that each target still closes normally. Targets that link `DelphiSpy.Server` (11 and 12 x86 without packages, 11 and 13 x64 with packages, 10.4 x64 without packages) are inspected the same way through `DelphiSpyRemote.exe`, found by broadcast discovery, with a password. So is the FireMonkey target, `Test\FmxTestTarget.dpr`, in the same variants (11 and 12 x86, 10.4 and 13 x64 with packages, 11 and 12 x64, 10.4 and 13 x86 without, 11 x86 with `ShareMem`, 11 and 13 x64 with `SimpleShareMem`, and with `DelphiSpy.FmxServer` 11 and 13 x86 without packages, 10.4 and 12 x64 with them). Its controls are found by name through `children`, and picked at the center of the `screenRect` that `get` reports. `-Only <pattern>` runs the variants whose folder in `Test\bin` matches (`-Only fmx-*`):

```bat
powershell -ExecutionPolicy Bypass -File Test\run-tests.ps1
```

## Limitations

- The target must use the same major Delphi version's `vclNNN.bpl` as an inspector in `bin`, or, without packages, be built with the same Delphi version as a no-packages inspector. To support another version, add `Inspector\DelphiSpyInspectNNN.dpk` and `Inspector\DelphiSpyInspectNoPkgNNN.dpk` (copies with a different `VERnnn` check), build them with that Delphi, and add its suffix to `DelphiSpyPackageSuffixes` in `Common\DelphiSpy.Protocol.pas` if it is missing. Add the sizes of that version's `TControl` and `TWinControl` (Win32 and Win64) to `ControlInstanceSize` and `WinControlInstanceSize` in `Inspector\DelphiSpy.VclRttiInspector.pas`. For FireMonkey, add `DelphiSpyInspectFmxNNN.dpr` and `DelphiSpyInspectFmxNoPkgNNN.dpk` the same way, and the size of that version's `TCommonCustomForm` (Win32 and Win64) to `FormInstanceSize` in `Inspector\DelphiSpy.FmxInspector.pas`.
- In a target with runtime packages, controls of modules that link the VCL statically (a DLL with its own VCL) are not visible to the shared VCL; DelphiSpy reports this.
- Without runtime packages, the inspector works on objects of a VCL copy that isn't its own, through RTTI. It is less robust than a package inspector, especially without `ShareMem`. The protected `TControl` and `TWinControl` properties are read-only there. Don't count on the target being in a good state after a debugging session.
- Elevated targets need DelphiSpy to run as administrator.
- Reading properties calls their getters inside the target, also those of record properties and of the properties of unfolded objects. That is normally harmless, but it can create window handles that didn't exist yet (`ClientRect`), and public getters of unfolded objects can create what they return (a bitmap's `Canvas`, a font's `Handle`).
- Without a shared memory manager (`own, guarded`), the fields of records that hold strings or other managed values are read-only, because the target would keep the inspector's strings.
- Setting a property runs its setter, and whatever the target's code does then (`OnChange`, `OnResize`...), on the target's GUI thread. If that shows a modal dialog, the request times out after 5 seconds; the change still happens.
- Values longer than 300 characters are cut off in reports. Editing such a value replaces all of it; the editor says so.
