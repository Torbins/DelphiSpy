@echo off
rem Builds DelphiSpy and its test targets with the Delphi command-line compilers.
rem   DelphiSpyInspect[Fmx][NoPkg]270 and the 270 test targets: Delphi 10.4 (BDS 21.0)
rem   DelphiSpyInspect[Fmx][NoPkg]290 and the 290 test targets: Delphi 12   (BDS 23.0)
rem   DelphiSpyInspect[Fmx][NoPkg]370 and the 370 test targets: Delphi 13   (BDS 37.0)
rem   everything else:                                  Delphi 11   (BDS 22.0)
rem Set BDS21 / BDS22 / BDS23 / BDS37 to override the install folders.
setlocal EnableExtensions
set "ROOT=%~dp0"
if not defined BDS21 set "BDS21=C:\Program Files (x86)\Embarcadero\Studio\21.0"
if not defined BDS22 set "BDS22=C:\Program Files (x86)\Embarcadero\Studio\22.0"
if not defined BDS23 set "BDS23=C:\Program Files (x86)\Embarcadero\Studio\23.0"
if not defined BDS37 set "BDS37=C:\Program Files (x86)\Embarcadero\Studio\37.0"
set "BIN=%ROOT%bin"
set "TESTBIN=%ROOT%Test\bin"
set "PKG=-LUrtl;vcl"
rem The FMX inspectors share the rtl package only; the FMX test targets use fmx too
set "RTLPKG=-LUrtl"
set "FMXPKG=-LUrtl;fmx"
rem Test targets that link DelphiSpy.Server (paths relative to Test)
set "SERVER=-DDELPHISPY_SERVER -U..\Server;..\Inspector;..\Common"

echo === Tool\DelphiSpyManifest.rc
"%BDS22%\bin\brcc32.exe" -fo"%ROOT%Tool\DelphiSpyManifest.res" "%ROOT%Tool\DelphiSpyManifest.rc" >nul || goto :fail

echo === Adapters
rem VCL and FireMonkey adapters have folders of their own: bin\Adapters\Vcl, bin\Adapters\Fmx
if exist "%BIN%\Adapters\*.json" del /q "%BIN%\Adapters\*.json"
for %%F in (Vcl Fmx) do (
  if not exist "%BIN%\Adapters\%%F" mkdir "%BIN%\Adapters\%%F"
  if exist "%ROOT%Adapters\%%F\*.json" copy /y "%ROOT%Adapters\%%F\*.json" "%BIN%\Adapters\%%F\" >nul || goto :fail
)

call :dcc "%BDS22%" dcc32 Tool\DelphiSpy.dpr                   "%BIN%"     tool-x86     ""       || goto :fail
call :dcc "%BDS22%" dcc32 Remote\DelphiSpyRemote.dpr           "%BIN%"     remote-x86   ""       || goto :fail
call :dcc "%BDS22%" dcc32 Cli\DelphiSpyCli.dpr                 "%BIN%"     cli-x86      ""       || goto :fail
call :dcc "%BDS22%" dcc32 Inject\DelphiSpyInject.dpr           "%BIN%\x86" inject-x86   ""       || goto :fail
call :dcc "%BDS22%" dcc64 Inject\DelphiSpyInject.dpr           "%BIN%\x64" inject-x64   ""       || goto :fail
call :dcc "%BDS22%" dcc32 Hook\DelphiSpyHook.dpr               "%BIN%\x86" hook-x86     ""       || goto :fail
call :dcc "%BDS22%" dcc64 Hook\DelphiSpyHook.dpr               "%BIN%\x64" hook-x64     ""       || goto :fail
call :dcc "%BDS37%" dcc32 Inspector\DelphiSpyInspect370.dpr "%BIN%\x86" inspect370-x86 "%PKG%" || goto :fail
call :dcc "%BDS37%" dcc64 Inspector\DelphiSpyInspect370.dpr "%BIN%\x64" inspect370-x64 "%PKG%" || goto :fail
call :dcc "%BDS23%" dcc32 Inspector\DelphiSpyInspect290.dpr "%BIN%\x86" inspect290-x86 "%PKG%" || goto :fail
call :dcc "%BDS23%" dcc64 Inspector\DelphiSpyInspect290.dpr "%BIN%\x64" inspect290-x64 "%PKG%" || goto :fail
call :dcc "%BDS22%" dcc32 Inspector\DelphiSpyInspect280.dpr    "%BIN%\x86" inspect280-x86 "%PKG%" || goto :fail
call :dcc "%BDS22%" dcc64 Inspector\DelphiSpyInspect280.dpr    "%BIN%\x64" inspect280-x64 "%PKG%" || goto :fail
call :dcc "%BDS21%" dcc32 Inspector\DelphiSpyInspect270.dpr    "%BIN%\x86" inspect270-x86 "%PKG%" || goto :fail
call :dcc "%BDS21%" dcc64 Inspector\DelphiSpyInspect270.dpr    "%BIN%\x64" inspect270-x64 "%PKG%" || goto :fail
call :dcc "%BDS37%" dcc32 Inspector\DelphiSpyInspectNoPkg370.dpk "%BIN%\x86" inspectnopkg370-x86 "" || goto :fail
call :dcc "%BDS37%" dcc64 Inspector\DelphiSpyInspectNoPkg370.dpk "%BIN%\x64" inspectnopkg370-x64 "" || goto :fail
call :dcc "%BDS23%" dcc32 Inspector\DelphiSpyInspectNoPkg290.dpk "%BIN%\x86" inspectnopkg290-x86 "" || goto :fail
call :dcc "%BDS23%" dcc64 Inspector\DelphiSpyInspectNoPkg290.dpk "%BIN%\x64" inspectnopkg290-x64 "" || goto :fail
call :dcc "%BDS22%" dcc32 Inspector\DelphiSpyInspectNoPkg280.dpk "%BIN%\x86" inspectnopkg280-x86 "" || goto :fail
call :dcc "%BDS22%" dcc64 Inspector\DelphiSpyInspectNoPkg280.dpk "%BIN%\x64" inspectnopkg280-x64 "" || goto :fail
call :dcc "%BDS21%" dcc32 Inspector\DelphiSpyInspectNoPkg270.dpk "%BIN%\x86" inspectnopkg270-x86 "" || goto :fail
call :dcc "%BDS21%" dcc64 Inspector\DelphiSpyInspectNoPkg270.dpk "%BIN%\x64" inspectnopkg270-x64 "" || goto :fail
call :dcc "%BDS37%" dcc32 Inspector\DelphiSpyInspectFmx370.dpr "%BIN%\x86" inspectfmx370-x86 "%RTLPKG%" || goto :fail
call :dcc "%BDS37%" dcc64 Inspector\DelphiSpyInspectFmx370.dpr "%BIN%\x64" inspectfmx370-x64 "%RTLPKG%" || goto :fail
call :dcc "%BDS23%" dcc32 Inspector\DelphiSpyInspectFmx290.dpr "%BIN%\x86" inspectfmx290-x86 "%RTLPKG%" || goto :fail
call :dcc "%BDS23%" dcc64 Inspector\DelphiSpyInspectFmx290.dpr "%BIN%\x64" inspectfmx290-x64 "%RTLPKG%" || goto :fail
call :dcc "%BDS22%" dcc32 Inspector\DelphiSpyInspectFmx280.dpr "%BIN%\x86" inspectfmx280-x86 "%RTLPKG%" || goto :fail
call :dcc "%BDS22%" dcc64 Inspector\DelphiSpyInspectFmx280.dpr "%BIN%\x64" inspectfmx280-x64 "%RTLPKG%" || goto :fail
call :dcc "%BDS21%" dcc32 Inspector\DelphiSpyInspectFmx270.dpr "%BIN%\x86" inspectfmx270-x86 "%RTLPKG%" || goto :fail
call :dcc "%BDS21%" dcc64 Inspector\DelphiSpyInspectFmx270.dpr "%BIN%\x64" inspectfmx270-x64 "%RTLPKG%" || goto :fail
call :dcc "%BDS37%" dcc32 Inspector\DelphiSpyInspectFmxNoPkg370.dpk "%BIN%\x86" inspectfmxnopkg370-x86 "" || goto :fail
call :dcc "%BDS37%" dcc64 Inspector\DelphiSpyInspectFmxNoPkg370.dpk "%BIN%\x64" inspectfmxnopkg370-x64 "" || goto :fail
call :dcc "%BDS23%" dcc32 Inspector\DelphiSpyInspectFmxNoPkg290.dpk "%BIN%\x86" inspectfmxnopkg290-x86 "" || goto :fail
call :dcc "%BDS23%" dcc64 Inspector\DelphiSpyInspectFmxNoPkg290.dpk "%BIN%\x64" inspectfmxnopkg290-x64 "" || goto :fail
call :dcc "%BDS22%" dcc32 Inspector\DelphiSpyInspectFmxNoPkg280.dpk "%BIN%\x86" inspectfmxnopkg280-x86 "" || goto :fail
call :dcc "%BDS22%" dcc64 Inspector\DelphiSpyInspectFmxNoPkg280.dpk "%BIN%\x64" inspectfmxnopkg280-x64 "" || goto :fail
call :dcc "%BDS21%" dcc32 Inspector\DelphiSpyInspectFmxNoPkg270.dpk "%BIN%\x86" inspectfmxnopkg270-x86 "" || goto :fail
call :dcc "%BDS21%" dcc64 Inspector\DelphiSpyInspectFmxNoPkg270.dpk "%BIN%\x64" inspectfmxnopkg270-x64 "" || goto :fail

if /i "%~1"=="notests" goto :done
call :dcc "%BDS21%" dcc32 Test\TestTarget.dpr "%TESTBIN%\270-x86"       test-270-x86       "%PKG%" || goto :fail
call :dcc "%BDS21%" dcc64 Test\TestTarget.dpr "%TESTBIN%\270-x64"       test-270-x64       "%PKG%" || goto :fail
call :dcc "%BDS22%" dcc32 Test\TestTarget.dpr "%TESTBIN%\280-x86"       test-280-x86       "%PKG%" || goto :fail
call :dcc "%BDS22%" dcc64 Test\TestTarget.dpr "%TESTBIN%\280-x64"       test-280-x64       "%PKG%" || goto :fail
call :dcc "%BDS22%" dcc32 Test\TestTarget.dpr "%TESTBIN%\280-x86-nopkg" test-280-x86-nopkg ""      || goto :fail
call :dcc "%BDS22%" dcc64 Test\TestTarget.dpr "%TESTBIN%\280-x64-nopkg" test-280-x64-nopkg ""      || goto :fail
call :dcc "%BDS21%" dcc32 Test\TestTarget.dpr "%TESTBIN%\270-x86-nopkg" test-270-x86-nopkg ""      || goto :fail
call :dcc "%BDS23%" dcc32 Test\TestTarget.dpr "%TESTBIN%\290-x86"       test-290-x86       "%PKG%" || goto :fail
call :dcc "%BDS23%" dcc64 Test\TestTarget.dpr "%TESTBIN%\290-x64"       test-290-x64       "%PKG%" || goto :fail
call :dcc "%BDS23%" dcc64 Test\TestTarget.dpr "%TESTBIN%\290-x64-nopkg" test-290-x64-nopkg ""      || goto :fail
call :dcc "%BDS37%" dcc32 Test\TestTarget.dpr "%TESTBIN%\370-x86"       test-370-x86       "%PKG%" || goto :fail
call :dcc "%BDS37%" dcc64 Test\TestTarget.dpr "%TESTBIN%\370-x64"       test-370-x64       "%PKG%" || goto :fail
call :dcc "%BDS37%" dcc32 Test\TestTarget.dpr "%TESTBIN%\370-x86-nopkg" test-370-x86-nopkg ""      || goto :fail
rem Without packages, sharing the memory manager through borlndmm.dll (ShareMem) or SimpleShareMem
call :dcc "%BDS22%" dcc32 Test\TestTarget.dpr "%TESTBIN%\280-x86-sharemem" test-280-x86-sharemem "-DSHAREMEM" || goto :fail
copy /y "%BDS22%\bin\borlndmm.dll" "%TESTBIN%\280-x86-sharemem\" >nul || goto :fail
call :dcc "%BDS22%" dcc64 Test\TestTarget.dpr "%TESTBIN%\280-x64-sharemem" test-280-x64-sharemem "-DSHAREMEM" || goto :fail
copy /y "%BDS22%\bin64\borlndmm.dll" "%TESTBIN%\280-x64-sharemem\" >nul || goto :fail
call :dcc "%BDS22%" dcc32 Test\TestTarget.dpr "%TESTBIN%\280-x86-simplesharemem" test-280-x86-simplesharemem "-DSIMPLESHAREMEM" || goto :fail
call :dcc "%BDS37%" dcc64 Test\TestTarget.dpr "%TESTBIN%\370-x64-sharemem" test-370-x64-sharemem "-DSHAREMEM" || goto :fail
copy /y "%BDS37%\bin64\borlndmm.dll" "%TESTBIN%\370-x64-sharemem\" >nul || goto :fail
call :dcc "%BDS23%" dcc32 Test\TestTarget.dpr "%TESTBIN%\290-x86-simplesharemem" test-290-x86-simplesharemem "-DSIMPLESHAREMEM" || goto :fail
rem Linking DelphiSpy.Server, for inspecting over the network: without and with runtime packages
call :dcc "%BDS22%" dcc32 Test\TestTarget.dpr "%TESTBIN%\280-x86-server"     test-280-x86-server     "%SERVER%"        || goto :fail
call :dcc "%BDS22%" dcc64 Test\TestTarget.dpr "%TESTBIN%\280-x64-server-pkg" test-280-x64-server-pkg "%PKG% %SERVER%" || goto :fail
call :dcc "%BDS21%" dcc64 Test\TestTarget.dpr "%TESTBIN%\270-x64-server"     test-270-x64-server     "%SERVER%"        || goto :fail
call :dcc "%BDS23%" dcc32 Test\TestTarget.dpr "%TESTBIN%\290-x86-server"     test-290-x86-server     "%SERVER%"        || goto :fail
call :dcc "%BDS37%" dcc64 Test\TestTarget.dpr "%TESTBIN%\370-x64-server-pkg" test-370-x64-server-pkg "%PKG% %SERVER%" || goto :fail
rem FireMonkey: with and without packages, with ShareMem and SimpleShareMem, and linking DelphiSpy.FmxServer
call :dcc "%BDS22%" dcc32 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-280-x86"       test-fmx-280-x86       "%FMXPKG%" || goto :fail
call :dcc "%BDS21%" dcc64 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-270-x64"       test-fmx-270-x64       "%FMXPKG%" || goto :fail
call :dcc "%BDS22%" dcc64 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-280-x64-nopkg" test-fmx-280-x64-nopkg ""          || goto :fail
call :dcc "%BDS21%" dcc32 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-270-x86-nopkg" test-fmx-270-x86-nopkg ""          || goto :fail
call :dcc "%BDS23%" dcc32 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-290-x86"       test-fmx-290-x86       "%FMXPKG%" || goto :fail
call :dcc "%BDS23%" dcc64 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-290-x64-nopkg" test-fmx-290-x64-nopkg ""          || goto :fail
call :dcc "%BDS37%" dcc64 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-370-x64"       test-fmx-370-x64       "%FMXPKG%" || goto :fail
call :dcc "%BDS37%" dcc32 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-370-x86-nopkg" test-fmx-370-x86-nopkg ""          || goto :fail
call :dcc "%BDS22%" dcc32 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-280-x86-sharemem" test-fmx-280-x86-sharemem "-DSHAREMEM" || goto :fail
copy /y "%BDS22%\bin\borlndmm.dll" "%TESTBIN%\fmx-280-x86-sharemem\" >nul || goto :fail
call :dcc "%BDS22%" dcc64 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-280-x64-simplesharemem" test-fmx-280-x64-simplesharemem "-DSIMPLESHAREMEM" || goto :fail
call :dcc "%BDS37%" dcc64 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-370-x64-simplesharemem" test-fmx-370-x64-simplesharemem "-DSIMPLESHAREMEM" || goto :fail
call :dcc "%BDS22%" dcc32 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-280-x86-server"     test-fmx-280-x86-server     "%SERVER%"           || goto :fail
call :dcc "%BDS21%" dcc64 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-270-x64-server-pkg" test-fmx-270-x64-server-pkg "%FMXPKG% %SERVER%" || goto :fail
call :dcc "%BDS37%" dcc32 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-370-x86-server"     test-fmx-370-x86-server     "%SERVER%"           || goto :fail
call :dcc "%BDS23%" dcc64 Test\FmxTestTarget.dpr "%TESTBIN%\fmx-290-x64-server-pkg" test-fmx-290-x64-server-pkg "%FMXPKG% %SERVER%" || goto :fail

:done
echo.
echo Build succeeded.
exit /b 0

:fail
echo.
echo Build FAILED.
exit /b 1

rem :dcc <bds root> <dcc32|dcc64> <dpr|dpk> <exe output dir> <dcu dir name> <extra options>
rem A package goes to -LE (the no-packages inspectors are packages named .dll), its dcp to -LN.
rem They contain the RTL implicitly: W1033 is expected for each of those units.
:dcc
set "DCUDIR=%ROOT%dcu\%~5"
if not exist "%~4" mkdir "%~4"
if not exist "%DCUDIR%" mkdir "%DCUDIR%"
echo === %~3 (%~2, %~nx1)
rem "uses ... in '..\x.pas'" paths are relative to the current folder, so build from the dpr's folder
for %%F in ("%ROOT%%~3") do pushd "%%~dpF"
"%~1\bin\%~2.exe" -B -Q -NSSystem;System.Win;Winapi;Vcl -E"%~4" -LE"%~4" -LN"%DCUDIR%" -NU"%DCUDIR%" -W-IMPLICIT_IMPORT %~6 "%~nx3"
set "RC=%errorlevel%"
popd
exit /b %RC%
