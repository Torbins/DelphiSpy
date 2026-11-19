unit DelphiSpy.RttiAccess;

{ Reaches the target's objects through their RTTI, for the inspectors that
  don't link the target's framework: DelphiSpy.FmxInspector (FireMonkey) and
  DelphiSpy.VclRttiInspector (the VCL, without runtime packages). The
  framework's classes are told by name (DelphiSpy.Target.AncestorNamed); their
  published and public properties, public methods and fields (of any
  visibility) are read from the target's own type information, and their
  getters, setters and methods are the target's own code.

  Perform sends a message the way TControl.Perform does, through the
  object's WindowProc property, so it needs no VCL either. }

interface

uses
  Winapi.Windows, System.Types, System.TypInfo, System.Rtti;

var
  // Keeps the RTTI objects
  Context: TRttiContext;

// The value of Obj's published or public property Name; empty if it has none
function PropValue(Obj: TObject; const Name: string): TValue;
function PropObject(Obj: TObject; const Name: string): TObject;
function PropBool(Obj: TObject; const Name: string; Default: Boolean): Boolean;
// An ordinal property (integers, enumerations); Default if there is none
function PropInt(Obj: TObject; const Name: string; Default: Int64): Int64;
function PropFloat(Obj: TObject; const Name: string): Double;
function PropString(Obj: TObject; const Name: string; out Text: string): Boolean;
function PropRect(Obj: TObject; const Name: string; out R: TRectF): Boolean; overload;
function PropRect(Obj: TObject; const Name: string; out R: TRect): Boolean; overload;
// A published property's value as the property list shows it
function PublishedValue(Obj: TObject; const Name: string): string;

// Item Index of Obj's public indexed property Name (Controls[I]); nil if there
// is no such property
function IndexedObject(Obj: TObject; const Name: string; Index: Integer): TObject;

// The field Name of Obj's class or of an ancestor, of any visibility; nil if
// there is none
function FieldOf(Obj: TObject; const Name: string): TRttiField;
// The address of the field in Obj, or nil
function FieldPtr(Obj: TObject; const Name: string): Pointer;

// Calls Obj's public method Name; raises if there is none
function InvokeMethod(Obj: TObject; const Name: string; const Args: array of TValue): TValue;

// Sends Obj a message as TControl.Perform does: through its WindowProc.
// Raises if Obj has no WindowProc.
function Perform(Obj: TObject; Msg: Cardinal; WParam: WPARAM; LParam: LPARAM): LRESULT;

implementation

uses
  Winapi.Messages, System.SysUtils, DelphiSpy.Properties;

type
  // TWndMethod of Vcl.Controls
  TWndMethod = procedure(var Message: TMessage) of object;

function PropValue(Obj: TObject; const Name: string): TValue;
var
  ObjType: TRttiType;
  Prop: TRttiProperty;
begin
  Result := TValue.Empty;
  if (Obj = nil) or (Obj.ClassInfo = nil) then
    Exit;
  ObjType := Context.GetType(Obj.ClassType);
  if ObjType = nil then
    Exit;
  Prop := ObjType.GetProperty(Name);
  if (Prop <> nil) and Prop.IsReadable and (Prop.PropertyType <> nil) then
    Result := Prop.GetValue(Obj);
end;

function PropObject(Obj: TObject; const Name: string): TObject;
var
  Value: TValue;
begin
  Value := PropValue(Obj, Name);
  if Value.IsObject then
    Result := Value.AsObject
  else
    Result := nil;
end;

function PropBool(Obj: TObject; const Name: string; Default: Boolean): Boolean;
var
  Value: TValue;
begin
  Value := PropValue(Obj, Name);
  if Value.IsEmpty or (Value.Kind <> tkEnumeration) then
    Result := Default
  else
    Result := Value.AsOrdinal <> 0;
end;

function PropInt(Obj: TObject; const Name: string; Default: Int64): Int64;
var
  Value: TValue;
begin
  Value := PropValue(Obj, Name);
  if Value.Kind in [tkInteger, tkInt64, tkEnumeration, tkChar, tkWChar] then
    Result := Value.AsOrdinal
  else
    Result := Default;
end;

function PropFloat(Obj: TObject; const Name: string): Double;
var
  Value: TValue;
begin
  Value := PropValue(Obj, Name);
  case Value.Kind of
    tkFloat: Result := Value.AsExtended;
    tkInteger, tkInt64: Result := Value.AsOrdinal;
  else
    Result := 0;
  end;
end;

function PropString(Obj: TObject; const Name: string; out Text: string): Boolean;
var
  Value: TValue;
begin
  Value := PropValue(Obj, Name);
  Result := Value.Kind in [tkString, tkLString, tkWString, tkUString];
  if Result then
    Text := Value.AsString;
end;

function PropRect(Obj: TObject; const Name: string; out R: TRectF): Boolean;
var
  Value: TValue;
begin
  Value := PropValue(Obj, Name);
  Result := (Value.Kind = tkRecord) and (Value.DataSize = SizeOf(TRectF));
  if Result then
    Value.ExtractRawData(@R);
end;

function PropRect(Obj: TObject; const Name: string; out R: TRect): Boolean;
var
  Value: TValue;
begin
  Value := PropValue(Obj, Name);
  Result := (Value.Kind = tkRecord) and (Value.DataSize = SizeOf(TRect));
  if Result then
    Value.ExtractRawData(@R);
end;

function PublishedValue(Obj: TObject; const Name: string): string;
var
  Prop: PPropInfo;
begin
  Prop := GetPropInfo(Obj, Name);
  if Prop = nil then
    Result := ''
  else
    Result := PublishedText(Obj, Prop);
end;

function IndexedObject(Obj: TObject; const Name: string; Index: Integer): TObject;
var
  ObjType: TRttiType;
  Prop: TRttiIndexedProperty;
  Value: TValue;
begin
  Result := nil;
  if (Obj = nil) or (Obj.ClassInfo = nil) then
    Exit;
  ObjType := Context.GetType(Obj.ClassType);
  if ObjType = nil then
    Exit;
  Prop := ObjType.GetIndexedProperty(Name);
  if (Prop = nil) or not Prop.IsReadable then
    Exit;
  Value := Prop.GetValue(Obj, [Index]);
  if Value.IsObject then
    Result := Value.AsObject;
end;

function FieldOf(Obj: TObject; const Name: string): TRttiField;
var
  ObjType: TRttiType;
begin
  Result := nil;
  if (Obj = nil) or (Obj.ClassInfo = nil) then
    Exit;
  ObjType := Context.GetType(Obj.ClassType);
  // GetField looks in the ancestors too
  if ObjType <> nil then
    Result := ObjType.GetField(Name);
  if (Result <> nil) and (Result.FieldType = nil) then
    Result := nil;
end;

function FieldPtr(Obj: TObject; const Name: string): Pointer;
var
  Field: TRttiField;
begin
  Field := FieldOf(Obj, Name);
  if Field = nil then
    Result := nil
  else
    Result := PByte(Obj) + Field.Offset;
end;

function InvokeMethod(Obj: TObject; const Name: string; const Args: array of TValue): TValue;
var
  ObjType: TRttiType;
  Method: TRttiMethod;
  Params: TArray<TRttiParameter>;
  Converted: TArray<TValue>;
  I: Integer;
  ParamType: PTypeInfo;
begin
  ObjType := Context.GetType(Obj.ClassType);
  if ObjType = nil then
    Method := nil
  else
    Method := ObjType.GetMethod(Name);
  if Method = nil then
    raise Exception.CreateFmt('%s has no method %s.', [Obj.ClassName, Name]);
  Params := Method.GetParameters;
  if Length(Params) <> Length(Args) then
    raise Exception.CreateFmt('%s.%s takes %d parameters, not %d.', [Obj.ClassName, Name, Length(Params),
      Length(Args)]);
  // A target without runtime packages has type information of its own
  // (TPoint, Boolean): hand the method values of its parameters' types
  SetLength(Converted, Length(Args));
  for I := 0 to High(Args) do
  begin
    if Params[I].ParamType = nil then
      ParamType := nil
    else
      ParamType := Params[I].ParamType.Handle;
    if (ParamType <> nil) and (Args[I].TypeInfo <> ParamType) and (Args[I].Kind = ParamType^.Kind) and
      (Args[I].DataSize = Params[I].ParamType.TypeSize) then
      TValue.Make(Args[I].GetReferenceToRawData, ParamType, Converted[I])
    else
      Converted[I] := Args[I];
  end;
  Result := Method.Invoke(Obj, Converted);
end;

function Perform(Obj: TObject; Msg: Cardinal; WParam: WPARAM; LParam: LPARAM): LRESULT;
var
  Value: TValue;
  Method: TMethod;
  Message: TMessage;
begin
  Value := PropValue(Obj, 'WindowProc');
  if (Value.Kind <> tkMethod) or (Value.DataSize <> SizeOf(TMethod)) then
    raise Exception.CreateFmt('%s has no WindowProc.', [Obj.ClassName]);
  Value.ExtractRawData(@Method);
  if Method.Code = nil then
    raise Exception.CreateFmt('%s has no WindowProc.', [Obj.ClassName]);
  Message := Default(TMessage);
  Message.Msg := Msg;
  Message.WParam := WParam;
  Message.LParam := LParam;
  TWndMethod(Method)(Message);
  Result := Message.Result;
end;

initialization
  Context := TRttiContext.Create;
finalization
  Context.Free;
end.
