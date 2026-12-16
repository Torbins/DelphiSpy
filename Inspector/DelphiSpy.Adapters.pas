unit DelphiSpy.Adapters;

(* Adapters tell DelphiSpy about controls that the framework's tree doesn't
  show, without vendor code in DelphiSpy: rules in JSON files, whose
  expressions (DelphiSpy.Expr) are evaluated through RTTI in the target.
  Runs inside the target, like DelphiSpy.Inspector. Knows no framework.

  The files are Adapters\*.json in the inspector's folder or its parent (bin\Adapters
  for bin\x86\DelphiSpyInspect280.dll), and in the folders that the
  environment variable DELPHISPY_ADAPTERS lists. They are read again when
  they change. A file holds {"adapters": [...]}; each adapter applies to the
  instances of the class named "class" and of its descendants:

    {
      "class": "TdxDockControl",
      "controls": {                        controls to add to the children
        "items": "Bars",                   a list (Self: the control)
        "where": "RealDockControl = Host", keeps an item (Self: the item)
        "select": "Control"                the control (default: the item)
      }
    },
    {
      "class": "TdxBarControl",
      "parent": "Bar.RealDockControl"      the parent of a control whose
    },                                     Parent is nil
    {
      "class": "TCustomdxBarControl",
      "elements": {                        virtual elements: parts that a
        "items": "ItemLinks",              control paints, which are no
        "where": "Control <> nil",         controls (buttons of a toolbar)
        "object": "Item",                  the object whose properties the
                                           report shows (default: the item)
        "name": "Item.Name",               defaults: the object's Name,
        "class": "Item.ClassName",         its class name,
        "text": "Item.Caption",            Caption,
        "hint": "Item.Hint",               Hint,
        "enabled": "Item.Enabled",         Enabled (else true),
        "visible": "true",                 true,
        "bounds": "ItemRect"               the rectangle in the control's
      },                                   client coordinates (TRect)
      "hitTest": "ItemAtPos(Point).ItemLink"
    }

  In "items" and "hitTest", Self and Host are the control; in "where",
  "select" and the element's expressions, Self is the item, Host the control
  and Index the item's index. "hitTest" gets Point, the point in the
  control's client coordinates, and returns the item there (or its object,
  or its index), or nil; without it, the first visible element whose bounds
  hold the point is taken. Of the adapters of a class and of its ancestors,
  the most derived one that has a rule is used for it.

  Elements are objects of the inspector (TVirtualElement); an element stays
  the same instance while its item and control live, so its address works in
  requests. Elements that are gone are freed at the next RefreshAdapters. Errors of files and expressions are collected for the next
  report ("adapterErrors"). *)

interface

uses
  System.SysUtils, System.Types, System.Classes, System.Rtti, System.Generics.Collections,
  DelphiSpy.Expr;

type
  TAdapter = class;

  // A part of a control that the control paints itself (a toolbar button)
  TVirtualElement = class
  private
    FKey: Pointer;
  public
    Host: TObject;
    Adapter: TAdapter;
    // Position among the host's elements
    Index: Integer;
    // The object whose properties reports show; may be nil
    Source: TObject;
    ElementName, ElementClass, Text, Hint: string;
    Enabled, Visible, HasBounds: Boolean;
    // In the host's client coordinates
    Bounds: TRect;
  end;

  TListRule = record
    Items, Where, Select: IExpr;
  end;

  TElementRule = record
    Items, Where, Obj, Name, Cls, Text, Hint, Enabled, Visible, Bounds: IExpr;
  end;

  TAdapter = class
  public
    FileName, ClassName: string;
    Parent: IExpr;
    Controls: TListRule;
    Elements: TElementRule;
    HitTest: IExpr;
  end;

// Reads the adapter files again if they changed. Call it before each report
// or request.
procedure RefreshAdapters;
function AdapterFiles: TArray<string>;
// Errors since the last call, of the files and of evaluations
function TakeAdapterErrors: TArray<string>;

// The parent that an adapter gives Ctrl, or nil
function AdapterParent(Ctrl: TObject): TObject;
// The objects an adapter adds to Ctrl's children
function AdapterControls(Ctrl: TObject): TArray<TObject>;
// Ctrl's virtual elements, read again
function ElementsOf(Ctrl: TObject): TArray<TVirtualElement>;
function HasElements(Ctrl: TObject): Boolean;
// The element of Ctrl at a point in its client coordinates, or nil
function ElementAt(Ctrl: TObject; const ClientPt: TPoint): TVirtualElement;
function IsElement(Obj: TObject): Boolean;

implementation

uses
  System.IOUtils, System.JSON, DelphiSpy.Target, DelphiSpy.RttiAccess;

type
  THostElements = class
  public
    List: TList<TVirtualElement>;
    constructor Create;
    destructor Destroy; override;
  end;

  // Drops the elements of controls that are destroyed
  THostWatcher = class(TComponent)
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  end;

var
  Adapters: TObjectList<TAdapter>;
  Chains: TDictionary<TClass, TArray<TAdapter>>;
  Hosts: TObjectDictionary<TObject, THostElements>;
  Watcher: THostWatcher;
  Errors: TList<string>;
  // Elements that are gone, freed at the next RefreshAdapters: the request
  // that dropped them may still read them
  Graveyard: TObjectList<TVirtualElement>;
  Files: TArray<string>;
  Stamp: string;
  Loaded: Boolean;

{ THostElements }

constructor THostElements.Create;
begin
  inherited;
  List := TList<TVirtualElement>.Create;
end;

destructor THostElements.Destroy;
begin
  Graveyard.AddRange(List);
  List.Free;
  inherited;
end;

{ Errors }

procedure AddError(const Msg: string);
begin
  if (Errors.Count < 50) and not Errors.Contains(Msg) then
    Errors.Add(Msg);
end;

function TakeAdapterErrors: TArray<string>;
begin
  Result := Errors.ToArray;
  Errors.Clear;
end;

{ Hosts }

// Watching works where the inspector shares the target's TComponent
function CanWatch(Host: TObject): Boolean;
begin
  Result := not OwnRtl and (Host is TComponent);
end;

procedure DropHost(Host: TObject);
begin
  Hosts.Remove(Host);
end;

procedure THostWatcher.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited;
  if Operation = opRemove then
    DropHost(AComponent);
end;

procedure DropAllHosts;
var
  Host: TObject;
begin
  for Host in Hosts.Keys do
    if CanWatch(Host) then
      TComponent(Host).RemoveFreeNotification(Watcher);
  Hosts.Clear;
end;

function HostEntry(Host: TObject): THostElements;
begin
  if not Hosts.TryGetValue(Host, Result) then
  begin
    Result := THostElements.Create;
    Hosts.Add(Host, Result);
    if CanWatch(Host) then
      TComponent(Host).FreeNotification(Watcher);
  end;
end;

{ Loading }

function AdapterFolders: TArray<string>;
var
  Dir, S: string;
begin
  Dir := ExtractFilePath(GetModuleName(HInstance));
  Result := [Dir + 'Adapters', ExpandFileName(Dir + '..\Adapters')];
  for S in GetEnvironmentVariable('DELPHISPY_ADAPTERS').Split([';']) do
    if Trim(S) <> '' then
      Result := Result + [Trim(S)];
end;

function ListFiles(out NewStamp: string): TArray<string>;
var
  Dir: string;
  SR: TSearchRec;
begin
  Result := nil;
  NewStamp := '';
  for Dir in AdapterFolders do
    if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*.json', faAnyFile and not faDirectory, SR) = 0 then
    try
      repeat
        Result := Result + [IncludeTrailingPathDelimiter(Dir) + SR.Name];
        NewStamp := NewStamp + Format('%s|%d|%s;', [SR.Name, SR.Size, DateTimeToStr(SR.TimeStamp)]);
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
end;

function Compile(Obj: TJSONObject; const Key, Where: string): IExpr;
var
  Value: TJSONValue;
begin
  Result := nil;
  if Obj = nil then
    Exit;
  Value := Obj.GetValue(Key);
  if Value = nil then
    Exit;
  if not (Value is TJSONString) then
  begin
    AddError(Format('%s: "%s" must be a text.', [Where, Key]));
    Exit;
  end;
  try
    Result := CompileExpr(TJSONString(Value).Value);
  except
    on E: Exception do
      AddError(Format('%s, "%s": %s', [Where, Key, E.Message]));
  end;
end;

function Section(Obj: TJSONObject; const Key, Where: string): TJSONObject;
var
  Value: TJSONValue;
begin
  Value := Obj.GetValue(Key);
  if Value is TJSONObject then
    Result := TJSONObject(Value)
  else
  begin
    if Value <> nil then
      AddError(Format('%s: "%s" must be an object.', [Where, Key]));
    Result := nil;
  end;
end;

procedure LoadAdapter(const FileName: string; Obj: TJSONObject);
var
  A: TAdapter;
  Where: string;
  Controls, Elements: TJSONObject;
begin
  A := TAdapter.Create;
  Adapters.Add(A);
  A.FileName := FileName;
  A.ClassName := Obj.GetValue<string>('class', '');
  Where := Format('%s, %s', [ExtractFileName(FileName), A.ClassName]);
  if A.ClassName = '' then
    AddError(Format('%s: an adapter has no "class".', [ExtractFileName(FileName)]));
  A.Parent := Compile(Obj, 'parent', Where);
  A.HitTest := Compile(Obj, 'hitTest', Where);
  Controls := Section(Obj, 'controls', Where);
  A.Controls.Items := Compile(Controls, 'items', Where + '.controls');
  A.Controls.Where := Compile(Controls, 'where', Where + '.controls');
  A.Controls.Select := Compile(Controls, 'select', Where + '.controls');
  Elements := Section(Obj, 'elements', Where);
  A.Elements.Items := Compile(Elements, 'items', Where + '.elements');
  A.Elements.Where := Compile(Elements, 'where', Where + '.elements');
  A.Elements.Obj := Compile(Elements, 'object', Where + '.elements');
  A.Elements.Name := Compile(Elements, 'name', Where + '.elements');
  A.Elements.Cls := Compile(Elements, 'class', Where + '.elements');
  A.Elements.Text := Compile(Elements, 'text', Where + '.elements');
  A.Elements.Hint := Compile(Elements, 'hint', Where + '.elements');
  A.Elements.Enabled := Compile(Elements, 'enabled', Where + '.elements');
  A.Elements.Visible := Compile(Elements, 'visible', Where + '.elements');
  A.Elements.Bounds := Compile(Elements, 'bounds', Where + '.elements');
end;

procedure LoadFile(const FileName: string);
var
  Root: TJSONValue;
  List: TJSONValue;
  Item: TJSONValue;
begin
  try
    Root := TJSONObject.ParseJSONValue(TFile.ReadAllText(FileName, TEncoding.UTF8), False, True);
  except
    on E: Exception do
    begin
      AddError(Format('%s: %s', [ExtractFileName(FileName), E.Message]));
      Exit;
    end;
  end;
  try
    if Root is TJSONObject then
      List := TJSONObject(Root).GetValue('adapters')
    else
      List := Root;
    if not (List is TJSONArray) then
    begin
      AddError(Format('%s: expected {"adapters": [...]}.', [ExtractFileName(FileName)]));
      Exit;
    end;
    for Item in TJSONArray(List) do
      if Item is TJSONObject then
        LoadAdapter(FileName, TJSONObject(Item))
      else
        AddError(Format('%s: each adapter must be an object.', [ExtractFileName(FileName)]));
  finally
    Root.Free;
  end;
end;

procedure RefreshAdapters;
var
  NewStamp, FileName: string;
  NewFiles: TArray<string>;
begin
  Graveyard.Clear;
  NewFiles := ListFiles(NewStamp);
  if Loaded and (NewStamp = Stamp) then
    Exit;
  // Elements refer to the adapters
  DropAllHosts;
  Chains.Clear;
  Adapters.Clear;
  Errors.Clear;
  Files := NewFiles;
  Stamp := NewStamp;
  Loaded := True;
  for FileName in Files do
    LoadFile(FileName);
end;

function AdapterFiles: TArray<string>;
begin
  Result := Files;
end;

{ Rules }

// The adapters of Obj's class and its ancestors, most derived first
function ChainOf(Obj: TObject): TArray<TAdapter>;
var
  Cls: TClass;
  A: TAdapter;
begin
  if Adapters.Count = 0 then
    Exit(nil);
  if Chains.TryGetValue(Obj.ClassType, Result) then
    Exit;
  Result := nil;
  Cls := Obj.ClassType;
  while Cls <> nil do
  begin
    for A in Adapters do
      if SameText(A.ClassName, Cls.ClassName) then
        Result := Result + [A];
    Cls := Cls.ClassParent;
  end;
  Chains.Add(Obj.ClassType, Result);
end;

function Describe(A: TAdapter; const Rule: string; const E: IExpr): string;
begin
  Result := Format('%s, %s.%s "%s"', [ExtractFileName(A.FileName), A.ClassName, Rule, E.Text]);
end;

// Evaluates E; False after recording the error
function TryEval(A: TAdapter; const Rule: string; const E: IExpr; Scope: TExprScope; out V: TValue): Boolean;
begin
  try
    V := E.Eval(Scope);
    Result := True;
  except
    AddError(Format('%s: %s', [Describe(A, Rule, E), ExceptionMessage]));
    V := TValue.Empty;
    Result := False;
  end;
end;

function TryItems(A: TAdapter; const Rule: string; const E: IExpr; Host: TObject; out Items: TArray<TValue>): Boolean;
var
  Scope: TExprScope;
  V: TValue;
begin
  Items := nil;
  Scope := TExprScope.Create(Host);
  try
    Scope.SetVar('Host', Host);
    Result := TryEval(A, Rule, E, Scope, V);
    if Result then
    try
      Items := ValueItems(V);
    except
      AddError(Format('%s: %s', [Describe(A, Rule, E), ExceptionMessage]));
      Result := False;
    end;
  finally
    Scope.Free;
  end;
end;

function AdapterParent(Ctrl: TObject): TObject;
var
  A: TAdapter;
  Scope: TExprScope;
  V: TValue;
begin
  Result := nil;
  if Ctrl = nil then
    Exit;
  for A in ChainOf(Ctrl) do
    if A.Parent <> nil then
    begin
      Scope := TExprScope.Create(Ctrl);
      try
        Scope.SetVar('Host', Ctrl);
        if TryEval(A, 'parent', A.Parent, Scope, V) then
          Result := ValueToObject(V);
      finally
        Scope.Free;
      end;
      Exit;
    end;
end;

function AdapterControls(Ctrl: TObject): TArray<TObject>;
var
  A: TAdapter;
  Items: TArray<TValue>;
  Item, V: TValue;
  Scope: TExprScope;
  I: Integer;
  Obj: TObject;
begin
  Result := nil;
  for A in ChainOf(Ctrl) do
    if A.Controls.Items <> nil then
    begin
      if not TryItems(A, 'controls.items', A.Controls.Items, Ctrl, Items) then
        Exit;
      for I := 0 to High(Items) do
      begin
        Item := Items[I];
        Scope := TExprScope.Create(Item);
        try
          Scope.SetVar('Host', Ctrl);
          Scope.SetVar('Index', TValue.From<Integer>(I));
          if A.Controls.Where <> nil then
            if not TryEval(A, 'controls.where', A.Controls.Where, Scope, V) or not ValueToBool(V) then
              Continue;
          if A.Controls.Select <> nil then
          begin
            if not TryEval(A, 'controls.select', A.Controls.Select, Scope, V) then
              Continue;
            Obj := ValueToObject(V);
          end
          else
            Obj := ValueToObject(Item);
          if (Obj <> nil) and (Obj <> Ctrl) then
            Result := Result + [Obj];
        finally
          Scope.Free;
        end;
      end;
      Exit;
    end;
end;

function ElementAdapter(Ctrl: TObject): TAdapter;
var
  A: TAdapter;
begin
  for A in ChainOf(Ctrl) do
    if A.Elements.Items <> nil then
      Exit(A);
  Result := nil;
end;

function HasElements(Ctrl: TObject): Boolean;
begin
  Result := (Ctrl <> nil) and (ElementAdapter(Ctrl) <> nil);
end;

procedure FillElement(A: TAdapter; E: TVirtualElement; const Item: TValue; Scope: TExprScope);
var
  V: TValue;
  S: string;
begin
  // The object first: the defaults of the other values come from it
  E.Source := ValueToObject(Item);
  if (A.Elements.Obj <> nil) and TryEval(A, 'elements.object', A.Elements.Obj, Scope, V) then
    E.Source := ValueToObject(V);

  E.ElementName := '';
  if (A.Elements.Name <> nil) and TryEval(A, 'elements.name', A.Elements.Name, Scope, V) then
    E.ElementName := ValueToText(V)
  else if (E.Source <> nil) and IsKindOf(E.Source, TComponent) then
    E.ElementName := TComponent(E.Source).Name;

  if (A.Elements.Cls <> nil) and TryEval(A, 'elements.class', A.Elements.Cls, Scope, V) then
    E.ElementClass := ValueToText(V)
  else if E.Source <> nil then
    E.ElementClass := E.Source.ClassName
  else
    E.ElementClass := 'TVirtualElement';

  E.Text := '';
  if (A.Elements.Text <> nil) and TryEval(A, 'elements.text', A.Elements.Text, Scope, V) then
    E.Text := ValueToText(V)
  else if (E.Source <> nil) and PropString(E.Source, 'Caption', S) then
    E.Text := S;

  E.Hint := '';
  if (A.Elements.Hint <> nil) and TryEval(A, 'elements.hint', A.Elements.Hint, Scope, V) then
    E.Hint := ValueToText(V)
  else if (E.Source <> nil) and PropString(E.Source, 'Hint', S) then
    E.Hint := S;

  if (A.Elements.Enabled <> nil) and TryEval(A, 'elements.enabled', A.Elements.Enabled, Scope, V) then
    E.Enabled := ValueToBool(V)
  else
    E.Enabled := (E.Source = nil) or PropBool(E.Source, 'Enabled', True);

  E.Visible := True;
  if (A.Elements.Visible <> nil) and TryEval(A, 'elements.visible', A.Elements.Visible, Scope, V) then
    E.Visible := ValueToBool(V);

  E.HasBounds := False;
  E.Bounds := TRect.Empty;
  if (A.Elements.Bounds <> nil) and TryEval(A, 'elements.bounds', A.Elements.Bounds, Scope, V) then
  begin
    E.HasBounds := ValueToRect(V, E.Bounds);
    if not E.HasBounds and not ValueIsNil(V) then
      AddError(Format('%s: %s is not a TRect.', [Describe(A, 'elements.bounds', A.Elements.Bounds), ValueToText(V)]));
  end;
end;

function ElementsOf(Ctrl: TObject): TArray<TVirtualElement>;
var
  A: TAdapter;
  Items: TArray<TValue>;
  Item, V: TValue;
  Entry: THostElements;
  Old: TDictionary<Pointer, TVirtualElement>;
  Scope: TExprScope;
  E: TVirtualElement;
  Key: Pointer;
  I: Integer;
begin
  Result := nil;
  if Ctrl = nil then
    Exit;
  A := ElementAdapter(Ctrl);
  if A = nil then
  begin
    DropHost(Ctrl);
    Exit;
  end;
  if not TryItems(A, 'elements.items', A.Elements.Items, Ctrl, Items) then
    Items := nil;
  Entry := HostEntry(Ctrl);
  // The same instance for the same item, so that addresses stay valid
  Old := TDictionary<Pointer, TVirtualElement>.Create;
  try
    for E in Entry.List do
      Old.AddOrSetValue(E.FKey, E);
    Entry.List.Clear;
    for I := 0 to High(Items) do
    begin
      Item := Items[I];
      if Item.Kind = tkClass then
        Key := Item.AsObject
      else
        Key := Pointer(NativeInt(I) + 1);
      Scope := TExprScope.Create(Item);
      try
        Scope.SetVar('Host', Ctrl);
        Scope.SetVar('Index', TValue.From<Integer>(I));
        if A.Elements.Where <> nil then
          if not TryEval(A, 'elements.where', A.Elements.Where, Scope, V) or not ValueToBool(V) then
            Continue;
        if Old.TryGetValue(Key, E) then
          Old.Remove(Key)
        else
        begin
          E := TVirtualElement.Create;
          E.FKey := Key;
        end;
        E.Host := Ctrl;
        E.Adapter := A;
        E.Index := Entry.List.Count;
        Entry.List.Add(E);
        FillElement(A, E, Item, Scope);
      finally
        Scope.Free;
      end;
    end;
    Graveyard.AddRange(Old.Values);
  finally
    Old.Free;
  end;
  Result := Entry.List.ToArray;
end;

function ElementAt(Ctrl: TObject; const ClientPt: TPoint): TVirtualElement;
var
  Elements: TArray<TVirtualElement>;
  A, Hit: TAdapter;
  E: TVirtualElement;
  Scope: TExprScope;
  V: TValue;
  Obj: TObject;
  Index: Int64;
begin
  Result := nil;
  Elements := ElementsOf(Ctrl);
  if Elements = nil then
    Exit;
  Hit := nil;
  for A in ChainOf(Ctrl) do
    if A.HitTest <> nil then
    begin
      Hit := A;
      Break;
    end;
  if Hit <> nil then
  begin
    Scope := TExprScope.Create(Ctrl);
    try
      Scope.SetVar('Host', Ctrl);
      Scope.SetVar('Point', TValue.From<TPoint>(ClientPt));
      if TryEval(Hit, 'hitTest', Hit.HitTest, Scope, V) then
      begin
        if ValueIsNil(V) then
          Exit;
        Obj := ValueToObject(V);
        if Obj <> nil then
        begin
          for E in Elements do
            if (E.FKey = Pointer(Obj)) or (E.Source = Obj) then
              Exit(E);
          Exit;
        end;
        Index := ValueToInt(V);
        if (Index >= 0) and (Index < Length(Elements)) then
          Result := Elements[Index];
        Exit;
      end;
    finally
      Scope.Free;
    end;
  end;
  for E in Elements do
    if E.Visible and E.HasBounds and E.Bounds.Contains(ClientPt) then
      Exit(E);
end;

function IsElement(Obj: TObject): Boolean;
begin
  Result := Obj is TVirtualElement;
end;

initialization
  Adapters := TObjectList<TAdapter>.Create;
  Chains := TDictionary<TClass, TArray<TAdapter>>.Create;
  Hosts := TObjectDictionary<TObject, THostElements>.Create([doOwnsValues]);
  Watcher := THostWatcher.Create(nil);
  Errors := TList<string>.Create;
  Graveyard := TObjectList<TVirtualElement>.Create;
finalization
  // Hosts that live on must not notify a freed watcher
  DropAllHosts;
  Watcher.Free;
  Hosts.Free;
  Chains.Free;
  Adapters.Free;
  Errors.Free;
  Graveyard.Free;
end.
