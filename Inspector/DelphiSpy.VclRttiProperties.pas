unit DelphiSpy.VclRttiProperties;

{ What the no-packages VCL inspector (DelphiSpy.VclRttiInspector) knows about
  VCL classes, registered with DelphiSpy.Properties and DelphiSpy.Members: the
  counterpart of DelphiSpy.VclProperties, without the VCL. It reaches the
  target's objects through RTTI only (DelphiSpy.RttiAccess), so whatever it
  sets runs the target's own code.

  - The TControl and TWinControl properties declared public (Visible, Align,
    TabOrder...) are listed as the control's public properties
    (RegisterPublicOfControl), read and set through RTTI with the target's
    getters and setters.
  - Those declared protected (Caption, Text, Color, ParentFont, Bevel...)
    have no RTTI, and their setters can't be reached. They are read-only: the
    private fields behind them (FColor...) are read through the RTTI of the
    target's fields, Caption and Text with WM_GETTEXT, as TControl.GetText
    does, and ParentBackground from ControlStyle. Their types are the
    target's own, so they are registered with the first control the inspector
    accepts (RegisterTargetProps).
  - Names of TColor and TCursor values (System.UIConsts), and of TShortCut
    values (Ctrl+S, as Vcl.Menus.ShortCutToText of the inspector's Delphi
    version writes them).
  - The items of list views and tree views, as items of a collection.
  - TPicture's getters that change the picture, which are not read.
  - Short summaries of fonts, list items and tree nodes. }

interface

// Registers the protected TControl and TWinControl properties, with the types
// of the target's VCL, once. Ctrl is a TWinControl of the target that the
// inspector accepts.
procedure RegisterTargetProps(Ctrl: TObject);

// TControl.Text (and Caption) of a target control, as TControl.GetText reads
// it: WM_GETTEXTLENGTH and WM_GETTEXT through its WindowProc
function ControlText(Ctrl: TObject): string;

implementation

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.TypInfo, System.Rtti,
  System.StrUtils, System.UITypes, System.UIConsts,
  DelphiSpy.Properties, DelphiSpy.Members, DelphiSpy.Target, DelphiSpy.RttiAccess;

const
  // The TControl and TWinControl properties declared public: RTTI lists them
  PublicProps: array[0..14] of string = ('Visible', 'Enabled', 'Align', 'Anchors', 'BiDiMode', 'ClientWidth',
    'ClientHeight', 'ShowHint', 'StyleElements', 'StyleName', 'TabOrder', 'TabStop', 'DoubleBuffered',
    'ParentDoubleBuffered', 'Showing');

type
  // A protected property read from the private field behind it
  TFieldProp = record
    Name, Field, ClassName: string;
  end;

const
  FieldProps: array[0..18] of TFieldProp = (
    (Name: 'Color'; Field: 'FColor'; ClassName: 'TControl'),
    (Name: 'ParentColor'; Field: 'FParentColor'; ClassName: 'TControl'),
    (Name: 'ParentFont'; Field: 'FParentFont'; ClassName: 'TControl'),
    (Name: 'ParentShowHint'; Field: 'FParentShowHint'; ClassName: 'TControl'),
    (Name: 'ParentBiDiMode'; Field: 'FParentBiDiMode'; ClassName: 'TControl'),
    (Name: 'AutoSize'; Field: 'FAutoSize'; ClassName: 'TControl'),
    (Name: 'DragMode'; Field: 'FDragMode'; ClassName: 'TControl'),
    (Name: 'DragKind'; Field: 'FDragKind'; ClassName: 'TControl'),
    (Name: 'DragCursor'; Field: 'FDragCursor'; ClassName: 'TControl'),
    (Name: 'BevelEdges'; Field: 'FBevelEdges'; ClassName: 'TWinControl'),
    (Name: 'BevelInner'; Field: 'FBevelInner'; ClassName: 'TWinControl'),
    (Name: 'BevelOuter'; Field: 'FBevelOuter'; ClassName: 'TWinControl'),
    (Name: 'BevelKind'; Field: 'FBevelKind'; ClassName: 'TWinControl'),
    (Name: 'BevelWidth'; Field: 'FBevelWidth'; ClassName: 'TWinControl'),
    (Name: 'BorderWidth'; Field: 'FBorderWidth'; ClassName: 'TWinControl'),
    (Name: 'Ctl3D'; Field: 'FCtl3D'; ClassName: 'TWinControl'),
    (Name: 'ParentCtl3D'; Field: 'FParentCtl3D'; ClassName: 'TWinControl'),
    (Name: 'ImeMode'; Field: 'FImeMode'; ClassName: 'TWinControl'),
    (Name: 'ImeName'; Field: 'FImeName'; ClassName: 'TWinControl'));

var
  TargetPropsRegistered: Boolean;

{ The protected TControl and TWinControl properties }

// Obj has a public or published property Name: a class that republishes or
// makes public a protected property gets it from RTTI, editable
function HasProperty(Obj: TObject; const Name: string): Boolean;
var
  ObjType: TRttiType;
begin
  ObjType := Context.GetType(Obj.ClassType);
  Result := (ObjType <> nil) and (ObjType.GetProperty(Name) <> nil);
end;

function NewProtectedProp(const Name, ClassName: string; Info: PTypeInfo): TExtraProp;
begin
  Result := Default(TExtraProp);
  Result.Name := Name;
  Result.Scope := 'protected';
  Result.Info := Info;
  Result.ReadOnlyReason := Format('%s is protected: the inspector for targets without runtime packages ' +
    'reads it, but can''t set it.', [Name]);
  Result.Applies :=
    function(Obj: TObject): Boolean
    begin
      Result := IsKindOfName(Obj, ClassName) and not HasProperty(Obj, Name);
    end;
end;

procedure AddFieldProp(ClassType: TRttiType; const P: TFieldProp);
var
  Field: TRttiField;
  Prop: TExtraProp;
  Offset, Size: Integer;
begin
  Field := ClassType.GetField(P.Field);
  if (Field = nil) or (Field.FieldType = nil) then
    Exit;
  Offset := Field.Offset;
  Size := Field.FieldType.TypeSize;
  Prop := NewProtectedProp(P.Name, P.ClassName, Field.FieldType.Handle);
  case Field.FieldType.TypeKind of
    tkInteger, tkChar, tkWChar, tkEnumeration, tkSet:
      begin
        if Size > SizeOf(Integer) then
          Exit;
        Prop.GetOrd :=
          function(X: TObject): Integer
          begin
            Result := 0;
            Move((PByte(X) + Offset)^, Result, Size);
          end;
      end;
    tkUString:
      Prop.GetStr :=
        function(X: TObject): string
        begin
          Result := PUnicodeString(PByte(X) + Offset)^;
        end;
  else
    Exit;
  end;
  RegisterExtraProp(Prop);
end;

function ControlText(Ctrl: TObject): string;
var
  Len: Integer;
begin
  Len := Perform(Ctrl, WM_GETTEXTLENGTH, 0, 0);
  if Len <= 0 then
    Exit('');
  SetLength(Result, Len);
  Perform(Ctrl, WM_GETTEXT, Len + 1, LPARAM(PChar(Result)));
  SetLength(Result, StrLen(PChar(Result)));
end;

procedure AddTextProp(const Name: string);
var
  Prop: TExtraProp;
begin
  Prop := NewProtectedProp(Name, 'TControl', TypeInfo(string));
  Prop.GetStr := ControlText;
  RegisterExtraProp(Prop);
end;

// TWinControl.ParentBackground: csParentBackground in ControlStyle
procedure AddParentBackground(WinControl: TRttiType);
var
  StyleProp: TRttiProperty;
  Element: PTypeInfo;
  Bit: Integer;
  Prop: TExtraProp;
begin
  StyleProp := WinControl.GetProperty('ControlStyle');
  if (StyleProp = nil) or (StyleProp.PropertyType = nil) or (StyleProp.PropertyType.TypeKind <> tkSet) then
    Exit;
  Element := SetElementType(StyleProp.PropertyType.Handle);
  if Element = nil then
    Exit;
  Bit := GetEnumValue(Element, 'csParentBackground');
  if Bit < 0 then
    Exit;
  Prop := NewProtectedProp('ParentBackground', 'TWinControl', TypeInfo(Boolean));
  Prop.GetOrd :=
    function(X: TObject): Integer
    var
      Value: TValue;
      Bits: array[0..31] of Byte;
    begin
      Value := PropValue(X, 'ControlStyle');
      FillChar(Bits, SizeOf(Bits), 0);
      if Value.DataSize <= SizeOf(Bits) then
        Value.ExtractRawData(@Bits);
      Result := Ord(Bits[Bit div 8] and (1 shl (Bit mod 8)) <> 0);
    end;
  RegisterExtraProp(Prop);
end;

procedure RegisterTargetProps(Ctrl: TObject);
var
  WinControlCls: TClass;
  WinControl: TRttiType;
  P: TFieldProp;
begin
  if TargetPropsRegistered then
    Exit;
  WinControlCls := AncestorNamed(Ctrl, 'TWinControl');
  if WinControlCls = nil then
    Exit;
  TargetPropsRegistered := True;
  WinControl := Context.GetType(WinControlCls);
  if WinControl = nil then
    Exit;
  AddTextProp('Caption');
  AddTextProp('Text');
  // GetField looks in TControl too
  for P in FieldProps do
    AddFieldProp(WinControl, P);
  AddParentBackground(WinControl);
end;

procedure RegisterPublicProps;
var
  Name: string;
  P: TFieldProp;
begin
  for Name in PublicProps do
    RegisterPublicOfControl(Name);
  // The protected ones, for classes that make them public
  RegisterPublicOfControl('Caption');
  RegisterPublicOfControl('Text');
  RegisterPublicOfControl('ParentBackground');
  for P in FieldProps do
    RegisterPublicOfControl(P.Name);
end;

{ Shortcuts: as Vcl.Menus of this Delphi version writes and reads them.
  Delphi 10.4 names the number pad's digits too; from Delphi 12 on, the
  modifiers come in the order Ctrl, Alt, Shift. }

const
  scShift = $2000;
  scCtrl = $4000;
  scAlt = $8000;
  KeyCaps08: array[$08..$09] of string = ('BkSp', 'Tab');
  KeyCaps20: array[$20..$28] of string = ('Space', 'PgUp', 'PgDn', 'End', 'Home', 'Left', 'Up', 'Right', 'Down');
  KeyCaps2D: array[$2D..$2E] of string = ('Ins', 'Del');

// The name Windows gives a key, for the keys Vcl.Menus has no name of its own for
function SpecialKeyName(Key: Byte): string;
var
  ScanCode: Integer;
  Name: array[0..255] of Char;
begin
  Result := '';
  ScanCode := Integer(MapVirtualKey(Key, 0)) shl 16;
  if (ScanCode <> 0) and (GetKeyNameText(ScanCode, Name, Length(Name)) <> 0) then
    Result := Name;
end;

function ShortCutToText(ShortCut: Word): string;
var
  Key: Byte;
  Name: string;
begin
  Key := Lo(ShortCut);
  case Key of
    $08..$09: Name := KeyCaps08[Key];
    $0D: Name := 'Enter';
    $1B: Name := 'Esc';
    $20..$28: Name := KeyCaps20[Key];
    $2D..$2E: Name := KeyCaps2D[Key];
    $30..$39, $41..$5A: Name := Chr(Key);
{$IF CompilerVersion < 35}
    $60..$69: Name := Chr(Key - $60 + Ord('0'));
{$IFEND}
    $70..$87: Name := 'F' + IntToStr(Key - $6F);
  else
    Name := SpecialKeyName(Key);
  end;
  if Name = '' then
    Exit('');
  Result := '';
{$IF CompilerVersion < 36}
  if ShortCut and scShift <> 0 then
    Result := Result + 'Shift+';
{$IFEND}
  if ShortCut and scCtrl <> 0 then
    Result := Result + 'Ctrl+';
  if ShortCut and scAlt <> 0 then
    Result := Result + 'Alt+';
{$IF CompilerVersion >= 36}
  if ShortCut and scShift <> 0 then
    Result := Result + 'Shift+';
{$IFEND}
  Result := Result + Name;
end;

// 0 if Text names no key
function TextToShortCut(Text: string): Word;

  function CompareFront(var Text: string; const Front: string): Boolean;
  begin
    Result := StartsText(Front, Text);
    if Result then
      Delete(Text, 1, Length(Front));
  end;

var
  Shift, Key: Word;
begin
  Result := 0;
  Shift := 0;
  while True do
    if CompareFront(Text, 'Shift+') then
      Shift := Shift or scShift
    else if CompareFront(Text, '^') or CompareFront(Text, 'Ctrl+') then
      Shift := Shift or scCtrl
    else if CompareFront(Text, 'Alt+') then
      Shift := Shift or scAlt
    else
      Break;
  if Text = '' then
    Exit;
  for Key := $08 to $FF do
    if AnsiCompareText(Text, ShortCutToText(Key)) = 0 then
      Exit(Key or Shift);
end;

{ Names of integer values }

procedure RegisterNames;
var
  Names: TOrdNames;
begin
  Names := Default(TOrdNames);
  Names.ToText := function(V: Integer): string begin Result := ColorToString(TColor(V)) end;
  Names.FromText :=
    function(const S: string; out V: Integer): Boolean
    begin
      Result := IdentToColor(S, V) or TryStrToInt(S, V);
    end;
  Names.GetValues := procedure(Proc: TGetStrProc) begin GetColorValues(Proc) end;
  Names.Error := '"%s" is not a color. Use a name such as clRed or clBtnFace, or a number such as ' +
    '$00FF8000 ($00BBGGRR).';
  RegisterOrdNames('TColor', Names);

  Names := Default(TOrdNames);
  Names.ToText := function(V: Integer): string begin Result := CursorToString(TCursor(V)) end;
  Names.FromText :=
    function(const S: string; out V: Integer): Boolean
    begin
      Result := IdentToCursor(S, V) or TryStrToInt(S, V);
    end;
  Names.GetValues := procedure(Proc: TGetStrProc) begin GetCursorValues(Proc) end;
  Names.Error := '"%s" is not a cursor. Use a name such as crHandPoint, or a number.';
  RegisterOrdNames('TCursor', Names);

  Names := Default(TOrdNames);
  Names.ToText := function(V: Integer): string begin Result := ShortCutToText(Word(V)) end;
  Names.FromText :=
    function(const S: string; out V: Integer): Boolean
    begin
      V := TextToShortCut(S);
      Result := (V <> 0) or (S = '') or TryStrToInt(S, V);
    end;
  Names.Error := '"%s" is not a shortcut. Use text such as Ctrl+S, or nothing for none.';
  RegisterOrdNames('TShortCut', Names);
end;

{ Objects }

function ItemCount(List: TObject): Integer;
begin
  Result := PropInt(List, 'Count', 0);
end;

function ItemText(Obj: TObject; const Name: string): string;
begin
  if not PropString(Obj, Name, Result) then
    Result := '';
end;

procedure RegisterObjects;
begin
  // Tree nodes by their absolute index: parents before their children
  RegisterItemList('TListItems', ItemCount,
    function(List: TObject; Index: Integer): TObject begin Result := IndexedObject(List, 'Item', Index) end);
  RegisterItemList('TTreeNodes', ItemCount,
    function(List: TObject; Index: Integer): TObject begin Result := IndexedObject(List, 'Item', Index) end);

  // Reading TPicture.Bitmap turns a picture of another kind (the PNG of a
  // TImage) into a bitmap
  RegisterSkippedProperty('TPicture', 'Bitmap');
  RegisterSkippedProperty('TPicture', 'Icon');
  RegisterSkippedProperty('TPicture', 'Metafile');
  RegisterSkippedProperty('TPicture', 'WICImage');

  RegisterSummary('TFont',
    function(Obj: TObject): string
    begin
      Result := Format('(%s) %s, %s pt, %s', [Obj.ClassName, PublishedValue(Obj, 'Name'),
        PublishedValue(Obj, 'Size'), PublishedValue(Obj, 'Color')]);
    end);
  RegisterSummary('TListItems',
    function(Obj: TObject): string
    begin
      Result := Format('(%s, Count = %d)', [Obj.ClassName, ItemCount(Obj)]);
    end);
  RegisterSummary('TTreeNodes',
    function(Obj: TObject): string
    begin
      Result := Format('(%s, Count = %d)', [Obj.ClassName, ItemCount(Obj)]);
    end);
  RegisterSummary('TListItem',
    function(Obj: TObject): string
    begin
      Result := Format('(%s) %s', [Obj.ClassName, Shorten(ItemText(Obj, 'Caption'))]);
    end);
  RegisterSummary('TTreeNode',
    function(Obj: TObject): string
    begin
      Result := Format('(%s) %s', [Obj.ClassName, Shorten(ItemText(Obj, 'Text'))]);
    end);
end;

initialization
  RegisterPublicProps;
  RegisterNames;
  RegisterObjects;
end.
