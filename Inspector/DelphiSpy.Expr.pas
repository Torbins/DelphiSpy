unit DelphiSpy.Expr;

{ Expressions that adapters (DelphiSpy.Adapters) evaluate in the target, on
  its objects, through RTTI. Runs inside the target, like DelphiSpy.Inspector.
  Knows no framework.

    ItemLinks                       a property of Self (published or public)
    Item.Caption, ItemRect.Left     members of objects and fields of records
    Items[0], ItemLinks[2]          indexed properties; [i] alone uses the
                                    default indexed property (or Items)
    ItemAtPos(Point)                a public method; arguments are converted
                                    to the parameters' types
    Control <> nil and not Hidden   = <> < > <= >=, and, or, not
    Left + 2, 'x' + Name            + - * div mod on numbers, + on texts
    'text', "text", 12, 1.5, true, false, nil
    ClassName                       the class name of an object

  Names without a receiver are variables (Self, and those the adapter sets:
  Host, Index, Point), else members of Self. Members of nil are nil, so
  Item.Caption is empty when Item is nil. Values compare by their text when
  one of them is a text ('ivAlways' for an enumeration), objects by identity.
  Fields of any visibility can be read, as RTTI lists them.

  Functions: Point(x, y), PointF(x, y), Rect(l, t, r, b), OffsetRect(r, dx, dy),
  Assigned(x), If(c, a, b), Min(a, b), Max(a, b), IsKindOf(obj, 'TClassName') (by class name,
  ancestors too), Count(list), Str(x), FormatDateTime('yyyy-mm-dd hh:nn', d)
  (dates in a form that doesn't depend on the target's locale).

  Lists (a TCollection, an object with Count and a default indexed
  property, an array): Range(n) and Range(from, to) are the numbers from..to-1;
  Map(list, e) the values of e for each item, Filter(list, c) the items for
  which c holds, Find(list, c) the first of them (or nil), Sum(list, e) the
  sum of the values of e. In e and c, Self is the item; the other names
  keep their values. Lists that these functions make are indexed with [i].

  WithProp(obj, 'Prop', value, e) sets obj's property Prop to value,
  evaluates e, and sets Prop back: for state that controls what a getter
  returns (a data link's ActiveRecord, as grids switch it to paint each
  row). Variants, and TValues that hold TValues (FMX's TGridModel.GetValue),
  are read as the values they hold.

  Methods run the target's own code; Free, Destroy, constructors and
  methods with var or out parameters are refused. }

interface

uses
  System.SysUtils, System.Types, System.Rtti, System.Generics.Collections;

type
  EExprError = class(Exception);

  // The variables of an evaluation. Self is the object whose members names
  // without a receiver refer to.
  TExprScope = class
  private
    FVars: TDictionary<string, TValue>;
    FParent: TExprScope;
  public
    // Names that the scope doesn't have are looked up in Parent
    constructor Create(const SelfValue: TValue; Parent: TExprScope = nil);
    destructor Destroy; override;
    procedure SetVar(const Name: string; const Value: TValue);
    function TryGetVar(const Name: string; out Value: TValue): Boolean;
  end;

  IExpr = interface
    ['{6B0F2A61-0B7E-4C55-9C1B-7C2B3E0B4F11}']
    // Raises EExprError, or the exception of the target's code
    function Eval(Scope: TExprScope): TValue;
    function Text: string;
  end;

// Raises EExprError if Text isn't a valid expression
function CompileExpr(const Text: string): IExpr;

function ValueIsNil(const V: TValue): Boolean;
// Texts as reports show values: True, alLeft, a component's name
function ValueToText(const V: TValue): string;
function ValueToBool(const V: TValue): Boolean;
function ValueToInt(const V: TValue): Int64;
// The object of V, or nil
function ValueToObject(const V: TValue): TObject;
// A TRect or TRectF value (rounded)
function ValueToRect(const V: TValue; out R: TRect): Boolean;
// The items of a list: a dynamic array, or an object with Count and a
// default indexed property (or Items[]), such as a TCollection
function ValueItems(const V: TValue): TArray<TValue>;

implementation

uses
  System.TypInfo, System.Classes, System.Generics.Defaults, System.Math, System.Variants,
  DelphiSpy.RttiAccess, DelphiSpy.Target;

type
  TEval = reference to function(Scope: TExprScope): TValue;

  TExpr = class(TInterfacedObject, IExpr)
  private
    FText: string;
    FEval: TEval;
  public
    constructor Create(const Text: string; const Eval: TEval);
    function Eval(Scope: TExprScope): TValue;
    function Text: string;
  end;

{ TExprScope }

constructor TExprScope.Create(const SelfValue: TValue; Parent: TExprScope);
begin
  inherited Create;
  FParent := Parent;
  FVars := TDictionary<string, TValue>.Create(TIStringComparer.Ordinal);
  FVars.AddOrSetValue('Self', SelfValue);
end;

destructor TExprScope.Destroy;
begin
  FVars.Free;
  inherited;
end;

procedure TExprScope.SetVar(const Name: string; const Value: TValue);
begin
  FVars.AddOrSetValue(Name, Value);
end;

function TExprScope.TryGetVar(const Name: string; out Value: TValue): Boolean;
begin
  Result := FVars.TryGetValue(Name, Value);
  if not Result and (FParent <> nil) then
    Result := FParent.TryGetVar(Name, Value);
end;

{ TExpr }

constructor TExpr.Create(const Text: string; const Eval: TEval);
begin
  inherited Create;
  FText := Text;
  FEval := Eval;
end;

function TExpr.Eval(Scope: TExprScope): TValue;
begin
  Result := FEval(Scope);
end;

function TExpr.Text: string;
begin
  Result := FText;
end;

{ Values }

function ValueIsNil(const V: TValue): Boolean;
begin
  if V.IsEmpty then
    Exit(True);
  case V.Kind of
    tkClass: Result := V.AsObject = nil;
    tkClassRef: Result := V.AsClass = nil;
    tkInterface: Result := V.AsInterface = nil;
    tkPointer: Result := PPointer(V.GetReferenceToRawData)^ = nil;
  else
    Result := False;
  end;
end;

function IsBoolType(Info: PTypeInfo): Boolean;
var
  Name: string;
begin
  Name := GetTypeName(Info);
  Result := SameText(Name, 'Boolean') or SameText(Name, 'ByteBool') or SameText(Name, 'WordBool') or
    SameText(Name, 'LongBool');
end;

function IsText(const V: TValue): Boolean;
begin
  Result := V.Kind in [tkString, tkLString, tkWString, tkUString, tkChar, tkWChar];
end;

function IsNumber(const V: TValue): Boolean;
begin
  Result := V.Kind in [tkInteger, tkInt64, tkFloat, tkEnumeration];
end;

function NumberOf(const V: TValue): Extended;
begin
  if V.Kind = tkFloat then
    Result := V.AsExtended
  else
    Result := V.AsOrdinal;
end;

function ValueToRect(const V: TValue; out R: TRect): Boolean;
var
  Name: string;
  F: TRectF;
begin
  Result := False;
  if not (V.Kind in [tkRecord, tkMRecord]) then
    Exit;
  Name := GetTypeName(V.TypeInfo);
  if SameText(Name, 'TRect') and (V.DataSize = SizeOf(TRect)) then
  begin
    V.ExtractRawData(@R);
    Result := True;
  end
  else if SameText(Name, 'TRectF') and (V.DataSize = SizeOf(TRectF)) then
  begin
    V.ExtractRawData(@F);
    R := F.Round;
    Result := True;
  end;
end;

// The items of the lists that the functions make are TValues themselves
function Unwrap(const V: TValue): TValue;
begin
  if V.TypeInfo = TypeInfo(TValue) then
    Result := V.AsType<TValue>
  else
    Result := V;
end;

// A variant as the value it holds (Null and Unassigned as nil); other values
// as they are. By the variant's type: TValue.FromVariant raises for some.
function Normalize(const V: TValue): TValue;
var
  Vr: Variant;
  Inner: TValue;
begin
  // A TValue that holds a TValue; by name and size, for the TValue type of a
  // target without runtime packages
  if (V.Kind = tkRecord) and SameText(GetTypeName(V.TypeInfo), 'TValue') and (V.DataSize = SizeOf(TValue)) then
  begin
    V.ExtractRawData(@Inner);
    Exit(Normalize(Inner));
  end;
  if V.Kind <> tkVariant then
    Exit(V);
  Vr := V.AsVariant;
  if VarIsNull(Vr) or VarIsEmpty(Vr) then
    Exit(TValue.Empty);
  case VarType(Vr) and varTypeMask of
    varBoolean:
      Result := TValue.From<Boolean>(Boolean(Vr));
    varShortInt, varSmallint, varInteger, varByte, varWord, varLongWord, varInt64, varUInt64:
      Result := TValue.From<Int64>(Int64(Vr));
    varSingle, varDouble, varCurrency:
      Result := TValue.From<Extended>(Extended(Vr));
    varDate:
      Result := TValue.From<TDateTime>(VarToDateTime(Vr));
  else
    Result := TValue.From<string>(VarToStr(Vr));
  end;
end;

function MakeList(const Items: TArray<TValue>): TValue;
begin
  Result := TValue.From<TArray<TValue>>(Items);
end;

function ValueToText(const V: TValue): string;
var
  Obj: TObject;
  R: TRect;
  I: Integer;
begin
  if ValueIsNil(V) then
    Exit('');
  case V.Kind of
    tkVariant:
      Result := ValueToText(Normalize(V));
    tkDynArray:
      begin
        Result := '';
        for I := 0 to V.GetArrayLength - 1 do
        begin
          if I > 0 then
            Result := Result + ', ';
          Result := Result + ValueToText(Unwrap(V.GetArrayElement(I)));
        end;
        Result := '[' + Result + ']';
      end;
    tkString, tkLString, tkWString, tkUString:
      Result := V.AsString;
    tkEnumeration:
      if IsBoolType(V.TypeInfo) then
        Result := BoolToStr(V.AsOrdinal <> 0, True)
      else
        Result := GetEnumName(V.TypeInfo, V.AsOrdinal);
    tkInteger, tkInt64:
      Result := IntToStr(V.AsOrdinal);
    tkFloat:
      if SameText(GetTypeName(V.TypeInfo), 'TDateTime') then
        Result := DateTimeToStr(V.AsExtended)
      else if SameText(GetTypeName(V.TypeInfo), 'TDate') then
        Result := DateToStr(V.AsExtended)
      else if SameText(GetTypeName(V.TypeInfo), 'TTime') then
        Result := TimeToStr(V.AsExtended)
      else
        Result := FloatToStr(V.AsExtended);
    tkClass:
      begin
        Obj := V.AsObject;
        Result := '';
        if IsKindOf(Obj, TComponent) then
          Result := TComponent(Obj).Name;
        if Result = '' then
          Result := Obj.ClassName;
      end;
    tkClassRef:
      Result := V.AsClass.ClassName;
  else
    if ValueToRect(V, R) then
      Result := Format('(%d, %d, %d, %d)', [R.Left, R.Top, R.Right, R.Bottom])
    else
      Result := V.ToString;
  end;
end;

function ValueToBool(const V: TValue): Boolean;
var
  S: string;
begin
  if ValueIsNil(V) then
    Exit(False);
  case V.Kind of
    tkEnumeration, tkInteger, tkInt64, tkChar, tkWChar:
      Result := V.AsOrdinal <> 0;
    tkFloat:
      Result := V.AsExtended <> 0;
    tkString, tkLString, tkWString, tkUString:
      begin
        S := V.AsString;
        Result := (S <> '') and not SameText(S, 'False') and (S <> '0');
      end;
  else
    Result := True;
  end;
end;

function ValueToInt(const V: TValue): Int64;
begin
  case V.Kind of
    tkEnumeration, tkInteger, tkInt64, tkChar, tkWChar:
      Result := V.AsOrdinal;
    tkFloat:
      Result := Round(V.AsExtended);
    tkString, tkLString, tkWString, tkUString:
      if not TryStrToInt64(V.AsString, Result) then
        raise EExprError.CreateFmt('''%s'' is not a number.', [V.AsString]);
  else
    raise EExprError.CreateFmt('%s is not a number.', [ValueToText(V)]);
  end;
end;

function ValueToObject(const V: TValue): TObject;
begin
  if (V.Kind = tkClass) and not V.IsEmpty then
    Result := V.AsObject
  else
    Result := nil;
end;

function DescribeValue(const V: TValue): string;
begin
  if ValueIsNil(V) then
    Result := 'nil'
  else if V.Kind = tkClass then
    Result := V.AsObject.ClassName
  else
    Result := ValueToText(V);
end;

{ RTTI access }

function ObjType(Obj: TObject): TRttiType;
begin
  Result := nil;
  if Obj.ClassInfo <> nil then
    Result := Context.GetType(Obj.ClassType);
  if Result = nil then
    raise EExprError.CreateFmt('%s has no type information.', [Obj.ClassName]);
end;

// Arg as a value of the parameter's type: numbers, enumerations (also by
// name), texts, and records of the same size (TPoint of the inspector for
// TPoint of a target without runtime packages)
function ConvertArg(const Arg: TValue; ParamType: TRttiType): TValue;
var
  Ord: Int64;
begin
  if (ParamType = nil) or (Arg.TypeInfo = ParamType.Handle) then
    Exit(Arg);
  case ParamType.TypeKind of
    tkInteger, tkInt64, tkEnumeration, tkChar, tkWChar:
      begin
        if (ParamType.TypeKind = tkEnumeration) and IsText(Arg) then
        begin
          Ord := GetEnumValue(ParamType.Handle, Arg.AsString);
          if Ord < 0 then
            raise EExprError.CreateFmt('''%s'' is not a value of %s.', [Arg.AsString, ParamType.Name]);
        end
        else
          Ord := ValueToInt(Arg);
        Exit(TValue.FromOrdinal(ParamType.Handle, Ord));
      end;
    tkFloat:
      if IsNumber(Arg) then
        Exit(TValue.From<Extended>(NumberOf(Arg)).Cast(ParamType.Handle));
    tkString, tkLString, tkWString, tkUString:
      Exit(TValue.From<string>(ValueToText(Arg)).Cast(ParamType.Handle));
    tkClass:
      if ValueIsNil(Arg) then
        Exit(TValue.From<TObject>(nil).Cast(ParamType.Handle));
  end;
  if (Arg.Kind = ParamType.TypeKind) and (Arg.DataSize = ParamType.TypeSize) then
    TValue.Make(Arg.GetReferenceToRawData, ParamType.Handle, Result)
  else
    Result := Arg;
end;

function GetMember(const Base: TValue; const Name: string): TValue;
var
  Obj: TObject;
  T: TRttiType;
  P: TRttiProperty;
  F: TRttiField;
  R: TRect;
begin
  if ValueIsNil(Base) then
    Exit(TValue.Empty);
  case Base.Kind of
    tkClass:
      begin
        Obj := Base.AsObject;
        if SameText(Name, 'ClassName') then
          Exit(Obj.ClassName);
        T := ObjType(Obj);
        P := T.GetProperty(Name);
        if (P <> nil) and P.IsReadable and (P.PropertyType <> nil) then
          Exit(Normalize(P.GetValue(Obj)));
        F := T.GetField(Name);
        if (F <> nil) and (F.FieldType <> nil) then
          Exit(Normalize(F.GetValue(Obj)));
        raise EExprError.CreateFmt('%s has no property %s.', [Obj.ClassName, Name]);
      end;
    tkClassRef:
      if SameText(Name, 'ClassName') then
        Exit(Base.AsClass.ClassName);
    tkDynArray, tkArray:
      if SameText(Name, 'Count') or SameText(Name, 'Length') then
        Exit(TValue.From<Integer>(Base.GetArrayLength));
    tkRecord, tkMRecord:
      begin
        T := Context.GetType(Base.TypeInfo);
        if T <> nil then
        begin
          F := T.GetField(Name);
          if (F <> nil) and (F.FieldType <> nil) then
            Exit(F.GetValue(Base.GetReferenceToRawData));
        end;
        // TRect's Width and Height are functions, which have no RTTI
        if ValueToRect(Base, R) then
          if SameText(Name, 'Width') then
            Exit(TValue.From<Integer>(R.Width))
          else if SameText(Name, 'Height') then
            Exit(TValue.From<Integer>(R.Height));
        raise EExprError.CreateFmt('%s has no field %s.', [GetTypeName(Base.TypeInfo), Name]);
      end;
  end;
  raise EExprError.CreateFmt('%s has no member %s.', [DescribeValue(Base), Name]);
end;

function DefaultIndexed(T: TRttiType): TRttiIndexedProperty;
var
  P: TRttiIndexedProperty;
begin
  for P in T.GetIndexedProperties do
    if P.IsDefault then
      Exit(P);
  Result := T.GetIndexedProperty('Items');
end;

function GetIndexed(const Base: TValue; const Name: string; const Args: TArray<TValue>): TValue;
var
  Obj: TObject;
  T: TRttiType;
  P: TRttiIndexedProperty;
  Params: TArray<TRttiParameter>;
  Converted: TArray<TValue>;
  I: Integer;
  Index: Int64;
begin
  if ValueIsNil(Base) then
    Exit(TValue.Empty);
  if Base.Kind in [tkDynArray, tkArray] then
  begin
    if Name <> '' then
      raise EExprError.CreateFmt('An array has no member %s.', [Name]);
    if Length(Args) <> 1 then
      raise EExprError.Create('An array takes one index.');
    Index := ValueToInt(Args[0]);
    if (Index < 0) or (Index >= Base.GetArrayLength) then
      raise EExprError.CreateFmt('Index %d out of range (%d items).', [Index, Base.GetArrayLength]);
    Exit(Unwrap(Base.GetArrayElement(Index)));
  end;
  if Base.Kind <> tkClass then
    raise EExprError.CreateFmt('%s can''t be indexed.', [DescribeValue(Base)]);
  Obj := Base.AsObject;
  T := ObjType(Obj);
  if Name <> '' then
    P := T.GetIndexedProperty(Name)
  else
    P := DefaultIndexed(T);
  if P = nil then
  begin
    // ItemLinks[0]: the default indexed property of the value of ItemLinks
    if Name <> '' then
      Exit(GetIndexed(GetMember(Base, Name), '', Args));
    raise EExprError.CreateFmt('%s has no default indexed property.', [Obj.ClassName]);
  end;
  if not P.IsReadable or (P.ReadMethod = nil) then
    raise EExprError.CreateFmt('%s.%s can''t be read.', [Obj.ClassName, P.Name]);
  Params := P.ReadMethod.GetParameters;
  if Length(Params) <> Length(Args) then
    raise EExprError.CreateFmt('%s.%s takes %d indexes, not %d.', [Obj.ClassName, P.Name, Length(Params), Length(Args)]);
  SetLength(Converted, Length(Args));
  for I := 0 to High(Args) do
    Converted[I] := ConvertArg(Args[I], Params[I].ParamType);
  Result := Normalize(P.GetValue(Obj, Converted));
end;

function IsRefusedMethod(M: TRttiMethod): Boolean;
begin
  Result := M.IsConstructor or M.IsDestructor or SameText(M.Name, 'Free') or SameText(M.Name, 'FreeInstance') or
    SameText(M.Name, 'DisposeOf') or SameText(M.Name, 'CleanupInstance') or SameText(M.Name, 'FreeOnRelease');
end;

function CallMethod(const Base: TValue; const Name: string; const Args: TArray<TValue>): TValue;
var
  Obj: TObject;
  T: TRttiType;
  M, Found: TRttiMethod;
  Params: TArray<TRttiParameter>;
  Converted: TArray<TValue>;
  I: Integer;
begin
  if ValueIsNil(Base) then
    Exit(TValue.Empty);
  if Base.Kind <> tkClass then
    raise EExprError.CreateFmt('%s has no method %s.', [DescribeValue(Base), Name]);
  Obj := Base.AsObject;
  T := ObjType(Obj);
  Found := nil;
  for M in T.GetMethods(Name) do
    if Length(M.GetParameters) = Length(Args) then
    begin
      Found := M;
      Break;
    end;
  if Found = nil then
    raise EExprError.CreateFmt('%s has no public method %s with %d parameters.', [Obj.ClassName, Name, Length(Args)]);
  if IsRefusedMethod(Found) then
    raise EExprError.CreateFmt('%s.%s may not be called.', [Obj.ClassName, Found.Name]);
  Params := Found.GetParameters;
  SetLength(Converted, Length(Args));
  for I := 0 to High(Args) do
  begin
    if [pfVar, pfOut] * Params[I].Flags <> [] then
      raise EExprError.CreateFmt('%s.%s has var or out parameters.', [Obj.ClassName, Found.Name]);
    Converted[I] := ConvertArg(Args[I], Params[I].ParamType);
  end;
  if Found.IsClassMethod or Found.IsStatic then
    Result := Found.Invoke(Obj.ClassType, Converted)
  else
    Result := Found.Invoke(Obj, Converted);
  Result := Normalize(Result);
end;

function ValueItems(const V: TValue): TArray<TValue>;
var
  Obj: TObject;
  T: TRttiType;
  CountProp: TRttiProperty;
  P: TRttiIndexedProperty;
  Params: TArray<TRttiParameter>;
  N, I: Integer;
begin
  Result := nil;
  if ValueIsNil(V) then
    Exit;
  if V.Kind in [tkDynArray, tkArray] then
  begin
    SetLength(Result, V.GetArrayLength);
    for I := 0 to High(Result) do
      Result[I] := Unwrap(V.GetArrayElement(I));
    Exit;
  end;
  if V.Kind <> tkClass then
    raise EExprError.CreateFmt('%s is not a list.', [DescribeValue(V)]);
  Obj := V.AsObject;
  T := ObjType(Obj);
  CountProp := T.GetProperty('Count');
  P := DefaultIndexed(T);
  if (CountProp = nil) or not CountProp.IsReadable or (P = nil) or (P.ReadMethod = nil) then
    raise EExprError.CreateFmt('%s is not a list: it has no Count and default indexed property.', [Obj.ClassName]);
  Params := P.ReadMethod.GetParameters;
  if Length(Params) <> 1 then
    raise EExprError.CreateFmt('%s.%s takes %d indexes.', [Obj.ClassName, P.Name, Length(Params)]);
  N := ValueToInt(CountProp.GetValue(Obj));
  SetLength(Result, N);
  for I := 0 to N - 1 do
    Result[I] := P.GetValue(Obj, [ConvertArg(TValue.From<Integer>(I), Params[0].ParamType)]);
end;

{ Operators }

function ValuesEqual(const L, R: TValue): Boolean;
begin
  if ValueIsNil(L) or ValueIsNil(R) then
  begin
    // Members of nil are nil: Item.Caption = '' when Item is nil
    if L.IsEmpty and IsText(R) then
      Exit(R.AsString = '');
    if R.IsEmpty and IsText(L) then
      Exit(L.AsString = '');
    Exit(ValueIsNil(L) and ValueIsNil(R));
  end;
  if (L.Kind = tkClass) and (R.Kind = tkClass) then
    Exit(L.AsObject = R.AsObject);
  if IsNumber(L) and IsNumber(R) then
    Exit(NumberOf(L) = NumberOf(R));
  Result := SameText(ValueToText(L), ValueToText(R));
end;

function CompareOrdered(const L, R: TValue): Integer;
begin
  if IsNumber(L) and IsNumber(R) then
    Result := CompareValue(NumberOf(L), NumberOf(R))
  else
    Result := CompareText(ValueToText(L), ValueToText(R));
end;

function Arithmetic(const Op: string; const L, R: TValue): TValue;
var
  A, B: Extended;
begin
  if (Op = '+') and (IsText(L) or IsText(R)) then
    Exit(ValueToText(L) + ValueToText(R));
  if not (L.Kind in [tkInteger, tkInt64, tkFloat]) or not (R.Kind in [tkInteger, tkInt64, tkFloat]) then
    raise EExprError.CreateFmt('%s %s %s: numbers expected.', [DescribeValue(L), Op, DescribeValue(R)]);
  if (Op = 'div') or (Op = 'mod') then
  begin
    if ValueToInt(R) = 0 then
      raise EExprError.CreateFmt('%s %s 0: division by zero.', [DescribeValue(L), Op]);
    if Op = 'div' then
      Exit(TValue.From<Int64>(ValueToInt(L) div ValueToInt(R)))
    else
      Exit(TValue.From<Int64>(ValueToInt(L) mod ValueToInt(R)));
  end;
  if (L.Kind <> tkFloat) and (R.Kind <> tkFloat) then
  begin
    if Op = '+' then
      Result := TValue.From<Int64>(L.AsOrdinal + R.AsOrdinal)
    else if Op = '-' then
      Result := TValue.From<Int64>(L.AsOrdinal - R.AsOrdinal)
    else
      Result := TValue.From<Int64>(L.AsOrdinal * R.AsOrdinal);
    Exit;
  end;
  A := NumberOf(L);
  B := NumberOf(R);
  if Op = '+' then
    Result := TValue.From<Extended>(A + B)
  else if Op = '-' then
    Result := TValue.From<Extended>(A - B)
  else
    Result := TValue.From<Extended>(A * B);
end;

{ Closures. Each is made in a function of its own, so that it captures that
  call's parameters, not variables that the parser changes later. }

function EvalAll(const Args: TArray<TEval>; Scope: TExprScope): TArray<TValue>;
var
  I: Integer;
begin
  SetLength(Result, Length(Args));
  for I := 0 to High(Args) do
    Result[I] := Args[I](Scope);
end;

function MakeConst(const V: TValue): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    begin
      Result := V;
    end;
end;

function MakeIdent(const Name: string): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    var
      SelfValue: TValue;
    begin
      if Scope.TryGetVar(Name, Result) then
        Exit;
      if not Scope.TryGetVar('Self', SelfValue) then
        raise EExprError.CreateFmt('Unknown name %s.', [Name]);
      Result := GetMember(SelfValue, Name);
    end;
end;

function SelfOf(Scope: TExprScope): TValue;
begin
  if not Scope.TryGetVar('Self', Result) then
    Result := TValue.Empty;
end;

function MakeMember(const Base: TEval; const Name: string): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    begin
      Result := GetMember(Base(Scope), Name);
    end;
end;

// Base is nil for Self
function MakeIndexed(const Base: TEval; const Name: string; const Args: TArray<TEval>): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    var
      Obj, Var_: TValue;
    begin
      if Assigned(Base) then
        Obj := Base(Scope)
      else if Scope.TryGetVar(Name, Var_) then
        // Cols[2]: an item of a variable
        Exit(GetIndexed(Var_, '', EvalAll(Args, Scope)))
      else
        Obj := SelfOf(Scope);
      Result := GetIndexed(Obj, Name, EvalAll(Args, Scope));
    end;
end;

// Base is nil for Self
function MakeCall(const Base: TEval; const Name: string; const Args: TArray<TEval>): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    var
      Obj: TValue;
    begin
      if Assigned(Base) then
        Obj := Base(Scope)
      else
        Obj := SelfOf(Scope);
      Result := CallMethod(Obj, Name, EvalAll(Args, Scope));
    end;
end;

function MakeCompare(const Op: string; const L, R: TEval): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    var
      A, B: TValue;
      Res: Boolean;
    begin
      A := L(Scope);
      B := R(Scope);
      if Op = '=' then
        Res := ValuesEqual(A, B)
      else if Op = '<>' then
        Res := not ValuesEqual(A, B)
      else if Op = '<' then
        Res := CompareOrdered(A, B) < 0
      else if Op = '>' then
        Res := CompareOrdered(A, B) > 0
      else if Op = '<=' then
        Res := CompareOrdered(A, B) <= 0
      else
        Res := CompareOrdered(A, B) >= 0;
      Result := TValue.From<Boolean>(Res);
    end;
end;

function MakeAnd(const L, R: TEval): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    begin
      Result := TValue.From<Boolean>(ValueToBool(L(Scope)) and ValueToBool(R(Scope)));
    end;
end;

function MakeOr(const L, R: TEval): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    begin
      Result := TValue.From<Boolean>(ValueToBool(L(Scope)) or ValueToBool(R(Scope)));
    end;
end;

function MakeNot(const E: TEval): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    begin
      Result := TValue.From<Boolean>(not ValueToBool(E(Scope)));
    end;
end;

function MakeArith(const Op: string; const L, R: TEval): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    begin
      Result := Arithmetic(Op, L(Scope), R(Scope));
    end;
end;

function MakeNegate(const E: TEval): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    begin
      Result := Arithmetic('-', TValue.From<Int64>(0), E(Scope));
    end;
end;

// Map, Filter, Find and Sum: E evaluated for each item of List, as Self
function MakeListFunction(const Name: string; const List, E: TEval): TEval;
begin
  Result :=
    function(Scope: TExprScope): TValue
    var
      Items, Kept: TArray<TValue>;
      Item, V, Total: TValue;
      ItemScope: TExprScope;
    begin
      Items := ValueItems(List(Scope));
      Kept := nil;
      Total := TValue.From<Int64>(0);
      for Item in Items do
      begin
        ItemScope := TExprScope.Create(Item, Scope);
        try
          V := E(ItemScope);
        finally
          ItemScope.Free;
        end;
        if SameText(Name, 'Map') then
          Kept := Kept + [V]
        else if SameText(Name, 'Sum') then
        begin
          if not ValueIsNil(V) then
            Total := Arithmetic('+', Total, V);
        end
        else if ValueToBool(V) then
        begin
          if SameText(Name, 'Find') then
            Exit(Item);
          Kept := Kept + [Item];
        end;
      end;
      if SameText(Name, 'Sum') then
        Result := Total
      else if SameText(Name, 'Find') then
        Result := TValue.Empty
      else
        Result := MakeList(Kept);
    end;
end;

procedure CheckArgCount(const Name: string; const Args: TArray<TEval>; N: Integer);
begin
  if Length(Args) <> N then
    raise EExprError.CreateFmt('%s() takes %d arguments.', [Name, N]);
end;

// The functions; nil if Name is none
function MakeFunction(const Name: string; const Args: TArray<TEval>): TEval;
begin
  Result := nil;
  if SameText(Name, 'Point') then
  begin
    CheckArgCount(Name, Args, 2);
    Result :=
      function(Scope: TExprScope): TValue
      begin
        Result := TValue.From<TPoint>(Point(ValueToInt(Args[0](Scope)), ValueToInt(Args[1](Scope))));
      end;
  end
  else if SameText(Name, 'Min') or SameText(Name, 'Max') then
  begin
    CheckArgCount(Name, Args, 2);
    Result :=
      function(Scope: TExprScope): TValue
      var
        A, B: TValue;
      begin
        A := Args[0](Scope);
        B := Args[1](Scope);
        if (CompareOrdered(A, B) <= 0) = SameText(Name, 'Min') then
          Result := A
        else
          Result := B;
      end;
  end
  else if SameText(Name, 'PointF') then
  begin
    CheckArgCount(Name, Args, 2);
    Result :=
      function(Scope: TExprScope): TValue
      var
        X, Y: TValue;
      begin
        X := Args[0](Scope);
        Y := Args[1](Scope);
        if not IsNumber(X) or not IsNumber(Y) then
          raise EExprError.Create('PointF() takes two numbers.');
        Result := TValue.From<TPointF>(TPointF.Create(NumberOf(X), NumberOf(Y)));
      end;
  end
  else if SameText(Name, 'Rect') then
  begin
    CheckArgCount(Name, Args, 4);
    Result :=
      function(Scope: TExprScope): TValue
      begin
        Result := TValue.From<TRect>(Rect(ValueToInt(Args[0](Scope)), ValueToInt(Args[1](Scope)),
          ValueToInt(Args[2](Scope)), ValueToInt(Args[3](Scope))));
      end;
  end
  else if SameText(Name, 'OffsetRect') then
  begin
    CheckArgCount(Name, Args, 3);
    Result :=
      function(Scope: TExprScope): TValue
      var
        R: TRect;
      begin
        if not ValueToRect(Args[0](Scope), R) then
          Exit(TValue.Empty);
        R.Offset(ValueToInt(Args[1](Scope)), ValueToInt(Args[2](Scope)));
        Result := TValue.From<TRect>(R);
      end;
  end
  else if SameText(Name, 'FormatDateTime') then
  begin
    CheckArgCount(Name, Args, 2);
    Result :=
      function(Scope: TExprScope): TValue
      var
        V: TValue;
        D: TDateTime;
      begin
        V := Args[1](Scope);
        if ValueIsNil(V) then
          Exit('');
        if V.Kind = tkFloat then
          D := V.AsExtended
        else if IsText(V) then
          D := StrToDateTime(V.AsString)
        else
          D := ValueToInt(V);
        Result := FormatDateTime(ValueToText(Args[0](Scope)), D, TFormatSettings.Invariant);
      end;
  end
  else if SameText(Name, 'Assigned') then
  begin
    CheckArgCount(Name, Args, 1);
    Result :=
      function(Scope: TExprScope): TValue
      begin
        Result := TValue.From<Boolean>(not ValueIsNil(Args[0](Scope)));
      end;
  end
  else if SameText(Name, 'If') then
  begin
    CheckArgCount(Name, Args, 3);
    Result :=
      function(Scope: TExprScope): TValue
      begin
        if ValueToBool(Args[0](Scope)) then
          Result := Args[1](Scope)
        else
          Result := Args[2](Scope);
      end;
  end
  else if SameText(Name, 'IsKindOf') then
  begin
    CheckArgCount(Name, Args, 2);
    Result :=
      function(Scope: TExprScope): TValue
      var
        Obj: TObject;
      begin
        Obj := ValueToObject(Args[0](Scope));
        Result := TValue.From<Boolean>((Obj <> nil) and IsKindOfName(Obj, ValueToText(Args[1](Scope))));
      end;
  end
  else if SameText(Name, 'Count') then
  begin
    CheckArgCount(Name, Args, 1);
    Result :=
      function(Scope: TExprScope): TValue
      begin
        Result := TValue.From<Integer>(Length(ValueItems(Args[0](Scope))));
      end;
  end
  else if SameText(Name, 'Str') then
  begin
    CheckArgCount(Name, Args, 1);
    Result :=
      function(Scope: TExprScope): TValue
      begin
        Result := ValueToText(Args[0](Scope));
      end;
  end
  else if SameText(Name, 'Range') then
  begin
    if not (Length(Args) in [1, 2]) then
      raise EExprError.Create('Range() takes 1 or 2 arguments.');
    Result :=
      function(Scope: TExprScope): TValue
      var
        First, Last, I: Int64;
        Items: TArray<TValue>;
      begin
        if Length(Args) = 1 then
        begin
          First := 0;
          Last := ValueToInt(Args[0](Scope));
        end
        else
        begin
          First := ValueToInt(Args[0](Scope));
          Last := ValueToInt(Args[1](Scope));
        end;
        Items := nil;
        if Last > First then
        begin
          if Last - First > 100000 then
            raise EExprError.CreateFmt('Range(%d, %d) is too long.', [First, Last]);
          SetLength(Items, Last - First);
          for I := First to Last - 1 do
            Items[I - First] := TValue.From<Int64>(I);
        end;
        Result := MakeList(Items);
      end;
  end
  else if SameText(Name, 'Map') or SameText(Name, 'Filter') or SameText(Name, 'Find') or SameText(Name, 'Sum') then
  begin
    CheckArgCount(Name, Args, 2);
    Result := MakeListFunction(Name, Args[0], Args[1]);
  end
  else if SameText(Name, 'WithProp') then
  begin
    CheckArgCount(Name, Args, 4);
    Result :=
      function(Scope: TExprScope): TValue
      var
        Obj: TObject;
        PropName: string;
        P: TRttiProperty;
        Old: TValue;
      begin
        Obj := ValueToObject(Args[0](Scope));
        if Obj = nil then
          Exit(TValue.Empty);
        PropName := ValueToText(Args[1](Scope));
        P := ObjType(Obj).GetProperty(PropName);
        if (P = nil) or not P.IsReadable or not P.IsWritable then
          raise EExprError.CreateFmt('%s has no property %s that can be read and set.', [Obj.ClassName, PropName]);
        Old := P.GetValue(Obj);
        P.SetValue(Obj, ConvertArg(Args[2](Scope), P.PropertyType));
        try
          Result := Args[3](Scope);
        finally
          P.SetValue(Obj, Old);
        end;
      end;
  end;
end;

{ Parser }

type
  TTokKind = (ttEnd, ttIdent, ttNumber, ttText, ttSymbol);

  TParser = class
  private
    FText: string;
    FPos: Integer;
    FKind: TTokKind;
    FToken: string;
    FTokenPos: Integer;
    procedure Fail(const Msg: string);
    procedure Next;
    function IsSymbol(const S: string): Boolean;
    function IsKeyword(const S: string): Boolean;
    procedure Expect(const S: string);
    function ParseList(const Close: string): TArray<TEval>;
    function ParseOr: TEval;
    function ParseAnd: TEval;
    function ParseNot: TEval;
    function ParseCompare: TEval;
    function ParseAdd: TEval;
    function ParseMul: TEval;
    function ParseUnary: TEval;
    function ParsePostfix: TEval;
    function ParsePrimary: TEval;
  public
    function Parse(const Text: string): TEval;
  end;

procedure TParser.Fail(const Msg: string);
begin
  raise EExprError.CreateFmt('%s at position %d of "%s"', [Msg, FTokenPos, FText]);
end;

procedure TParser.Next;
var
  Start: Integer;
  Quote: Char;
  S: string;
begin
  while (FPos <= Length(FText)) and (FText[FPos] <= ' ') do
    Inc(FPos);
  FTokenPos := FPos;
  if FPos > Length(FText) then
  begin
    FKind := ttEnd;
    FToken := '';
    Exit;
  end;
  Start := FPos;
  case FText[FPos] of
    'A'..'Z', 'a'..'z', '_':
      begin
        while (FPos <= Length(FText)) and CharInSet(FText[FPos], ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
          Inc(FPos);
        FKind := ttIdent;
        FToken := Copy(FText, Start, FPos - Start);
      end;
    '0'..'9':
      begin
        while (FPos <= Length(FText)) and CharInSet(FText[FPos], ['0'..'9']) do
          Inc(FPos);
        if (FPos < Length(FText)) and (FText[FPos] = '.') and CharInSet(FText[FPos + 1], ['0'..'9']) then
        begin
          Inc(FPos);
          while (FPos <= Length(FText)) and CharInSet(FText[FPos], ['0'..'9']) do
            Inc(FPos);
        end;
        FKind := ttNumber;
        FToken := Copy(FText, Start, FPos - Start);
      end;
    '''', '"':
      begin
        Quote := FText[FPos];
        Inc(FPos);
        S := '';
        while True do
        begin
          if FPos > Length(FText) then
            Fail('Unterminated text');
          if FText[FPos] = Quote then
          begin
            if (FPos < Length(FText)) and (FText[FPos + 1] = Quote) then
            begin
              S := S + Quote;
              Inc(FPos, 2);
              Continue;
            end;
            Inc(FPos);
            Break;
          end;
          S := S + FText[FPos];
          Inc(FPos);
        end;
        FKind := ttText;
        FToken := S;
      end;
  else
    FKind := ttSymbol;
    S := Copy(FText, FPos, 2);
    if (S = '<>') or (S = '<=') or (S = '>=') then
    begin
      FToken := S;
      Inc(FPos, 2);
    end
    else if CharInSet(FText[FPos], ['.', ',', '(', ')', '[', ']', '=', '<', '>', '+', '-', '*']) then
    begin
      FToken := FText[FPos];
      Inc(FPos);
    end
    else
      Fail(Format('Unexpected "%s"', [FText[FPos]]));
  end;
end;

function TParser.IsSymbol(const S: string): Boolean;
begin
  Result := (FKind = ttSymbol) and (FToken = S);
end;

function TParser.IsKeyword(const S: string): Boolean;
begin
  Result := (FKind = ttIdent) and SameText(FToken, S);
end;

procedure TParser.Expect(const S: string);
begin
  if not IsSymbol(S) then
    Fail(Format('"%s" expected', [S]));
  Next;
end;

// The arguments up to Close; the opening bracket is read already
function TParser.ParseList(const Close: string): TArray<TEval>;
begin
  Result := nil;
  if IsSymbol(Close) then
  begin
    Next;
    Exit;
  end;
  repeat
    Result := Result + [ParseOr()];
    if not IsSymbol(',') then
      Break;
    Next;
  until False;
  Expect(Close);
end;

function TParser.ParseOr: TEval;
begin
  Result := ParseAnd();
  while IsKeyword('or') do
  begin
    Next;
    Result := MakeOr(Result, ParseAnd());
  end;
end;

function TParser.ParseAnd: TEval;
begin
  Result := ParseNot();
  while IsKeyword('and') do
  begin
    Next;
    Result := MakeAnd(Result, ParseNot());
  end;
end;

function TParser.ParseNot: TEval;
begin
  if IsKeyword('not') then
  begin
    Next;
    Result := MakeNot(ParseNot());
  end
  else
    Result := ParseCompare();
end;

function TParser.ParseCompare: TEval;
var
  Op: string;
begin
  Result := ParseAdd();
  if (FKind = ttSymbol) and ((FToken = '=') or (FToken = '<>') or (FToken = '<') or (FToken = '>') or
    (FToken = '<=') or (FToken = '>=')) then
  begin
    Op := FToken;
    Next;
    Result := MakeCompare(Op, Result, ParseAdd());
  end;
end;

function TParser.ParseAdd: TEval;
var
  Op: string;
begin
  Result := ParseMul();
  while IsSymbol('+') or IsSymbol('-') do
  begin
    Op := FToken;
    Next;
    Result := MakeArith(Op, Result, ParseMul());
  end;
end;

function TParser.ParseMul: TEval;
var
  Op: string;
begin
  Result := ParseUnary();
  while IsSymbol('*') or IsKeyword('div') or IsKeyword('mod') do
  begin
    Op := LowerCase(FToken);
    Next;
    Result := MakeArith(Op, Result, ParseUnary());
  end;
end;

function TParser.ParseUnary: TEval;
begin
  if IsSymbol('-') then
  begin
    Next;
    Result := MakeNegate(ParseUnary());
  end
  else
    Result := ParsePostfix();
end;

function TParser.ParsePostfix: TEval;
var
  Name: string;
begin
  Result := ParsePrimary();
  while True do
    if IsSymbol('.') then
    begin
      Next;
      if FKind <> ttIdent then
        Fail('Name expected');
      Name := FToken;
      Next;
      if IsSymbol('(') then
      begin
        Next;
        Result := MakeCall(Result, Name, ParseList(')'));
      end
      else if IsSymbol('[') then
      begin
        Next;
        Result := MakeIndexed(Result, Name, ParseList(']'));
      end
      else
        Result := MakeMember(Result, Name);
    end
    else if IsSymbol('[') then
    begin
      Next;
      Result := MakeIndexed(Result, '', ParseList(']'));
    end
    else
      Break;
end;

function TParser.ParsePrimary: TEval;
var
  Name: string;
  Args: TArray<TEval>;
  I64: Int64;
  F: Double;
begin
  case FKind of
    ttNumber:
      begin
        if TryStrToInt64(FToken, I64) then
          Result := MakeConst(TValue.From<Int64>(I64))
        else
        begin
          F := StrToFloat(FToken, TFormatSettings.Invariant);
          Result := MakeConst(TValue.From<Extended>(F));
        end;
        Next;
      end;
    ttText:
      begin
        Result := MakeConst(FToken);
        Next;
      end;
    ttIdent:
      begin
        Name := FToken;
        Next;
        if SameText(Name, 'nil') then
          Result := MakeConst(TValue.Empty)
        else if SameText(Name, 'true') then
          Result := MakeConst(TValue.From<Boolean>(True))
        else if SameText(Name, 'false') then
          Result := MakeConst(TValue.From<Boolean>(False))
        else if IsSymbol('(') then
        begin
          Next;
          Args := ParseList(')');
          Result := MakeFunction(Name, Args);
          if not Assigned(Result) then
            Result := MakeCall(nil, Name, Args);
        end
        else if IsSymbol('[') then
        begin
          Next;
          Result := MakeIndexed(nil, Name, ParseList(']'));
        end
        else
          Result := MakeIdent(Name);
      end;
    ttSymbol:
      if FToken = '(' then
      begin
        Next;
        Result := ParseOr();
        Expect(')');
      end
      else
        Fail(Format('Unexpected "%s"', [FToken]));
  else
    Fail('Unexpected end');
  end;
end;

function TParser.Parse(const Text: string): TEval;
begin
  FText := Text;
  FPos := 1;
  Next;
  Result := ParseOr();
  if FKind <> ttEnd then
    Fail(Format('Unexpected "%s"', [FToken]));
end;

function CompileExpr(const Text: string): IExpr;
var
  Parser: TParser;
begin
  if Trim(Text) = '' then
    raise EExprError.Create('Empty expression');
  Parser := TParser.Create;
  try
    Result := TExpr.Create(Text, Parser.Parse(Text));
  finally
    Parser.Free;
  end;
end;

end.
