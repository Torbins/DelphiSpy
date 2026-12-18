unit DelphiSpy.Adapters;

(* Adapters tell DelphiSpy about controls that the framework's tree doesn't
  show, without vendor code in DelphiSpy: rules in JSON files, whose
  expressions (DelphiSpy.Expr) are evaluated through RTTI in the target.
  Runs inside the target, like DelphiSpy.Inspector. Knows no framework.

  VCL and FireMonkey have different controls, so each has a folder of its
  own: the files are Adapters\Vcl\*.json or Adapters\Fmx\*.json
  (AdapterFramework) in the inspector's folder or its parent
  (bin\Adapters\Vcl for bin\x86\DelphiSpyInspect280.dll), and in the Vcl or Fmx
  folders of those that the environment variable DELPHISPY_ADAPTERS lists.
  They are read again when they change. A file holds {"adapters": [...]}; each adapter applies to the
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
        "bounds": "ItemRect",              the rectangle in the control's
                                           client coordinates (TRect)
        "hitTest": "ItemAtPos(Point).ItemLink"
      }
    }

  "elements" may also be a list of such rules (a grid's column headers and
  its rows), whose elements follow each other. "vars" next to "elements"
  are values computed on the control (Self) each time elements are listed,
  for all the rules, nested ones too (a grid's geometry). A rule can have
  more:

    "vars": {"Top": "..."}                 values computed once per listing,
                                           before "items", for the other
                                           expressions (Self: the owner)
    "let": {"Left": "..."}                 values computed for each item,
                                           before "where", for the item's
                                           other expressions
    "key": "GridRecord.Index"              what identifies an item, so that its
                                           element stays the same when the
                                           items are made anew (default: the
                                           item object, else its index)
    "properties": {"Row": "...", ...}      more values of the element, shown
                                           and read like properties (Text is
                                           always one), and tested by paths
    "identity": ["Row", "Column"]          the properties that tell elements
                                           apart, for the paths that reports
                                           offer (default: all of them)
    "elements": {...} or [...]             the elements of each element (the
                                           cells of a row), in the same
                                           control's coordinates

  The owner of a rule's elements is the control, or for nested rules the
  element they belong to. In "vars", "items" and "hitTest", Self and Parent
  are the owner's item (the control at the top); in the other expressions
  Self is the item, Parent the owner's item, Index the item's index and
  Object the element's object. Host is the control everywhere. "hitTest"
  gets Point, in the control's client coordinates, and returns the item
  there (or its object, or its index), or nil; without it, the first
  visible element whose bounds hold the point is taken. Picking goes down to
  the deepest element at the point. Of the adapters of a class and of its
  ancestors, the most derived one that has a rule is used for it.

  Elements are objects of the inspector (TVirtualElement); an element stays
  the same instance while its key and owner live, so its address works in
  requests. Elements that are gone are freed at the next RefreshAdapters.
  Errors of files and expressions are collected for the next report
  ("adapterErrors"). *)

interface

uses
  System.SysUtils, System.Types, System.Classes, System.Rtti, System.Generics.Collections,
  DelphiSpy.Expr;

type
  TAdapter = class;
  TElementRule = class;

  TNamedExpr = record
    Name: string;
    Expr: IExpr;
  end;

  // A part of a control that the control paints itself: a toolbar button, a
  // grid's row or cell
  TVirtualElement = class
  private
    FKey: string;
  public
    // The control whose client coordinates Bounds are in
    Host: TObject;
    // The control, or the element this one is nested in
    Owner: TObject;
    Rule: TElementRule;
    // Position among the owner's elements
    Index: Integer;
    // The item of the rule's list
    Item: TValue;
    // The object whose properties reports show; may be nil
    Source: TObject;
    ElementName, ElementClass, Text, Hint: string;
    Enabled, Visible, HasBounds: Boolean;
    // In the host's client coordinates
    Bounds: TRect;
    // The values of the rule's "properties"
    Props: TArray<TPair<string, string>>;
    function Adapter: TAdapter;
    // False if the element has no value Name (Text, or one of "properties")
    function TryGetProp(const Name: string; out Value: string): Boolean;
  end;

  TElementRule = class
  public
    Adapter: TAdapter;
    // For messages: TcxGridSite.elements[1].elements
    Path: string;
    // Position among its sibling rules, part of the keys
    Index: Integer;
    Vars, Lets, Props: TArray<TNamedExpr>;
    // Names of Props that tell elements apart; empty for all
    Identity: TArray<string>;
    Items, Where, Key, Obj, Name, Cls, Text, Hint, Enabled, Visible, Bounds, HitTest: IExpr;
    Children: TObjectList<TElementRule>;
    constructor Create;
    destructor Destroy; override;
  end;

  TListRule = record
    Items, Where, Select: IExpr;
  end;

  TAdapter = class
  public
    FileName, ClassName: string;
    Parent: IExpr;
    Controls: TListRule;
    // Computed on the control for all the element rules
    Vars: TArray<TNamedExpr>;
    Elements: TObjectList<TElementRule>;
    constructor Create;
    destructor Destroy; override;
  end;

var
  // The framework whose adapters the inspector reads: Vcl or Fmx, the name
  // of their folder. The inspector sets it.
  AdapterFramework: string = 'Vcl';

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
// The virtual elements of a control or of an element, read again
function ElementsOf(Owner: TObject): TArray<TVirtualElement>;
function HasElements(Owner: TObject): Boolean;
// The deepest element of a control at a point in its client coordinates, or
// nil
function ElementAt(Ctrl: TObject; const ClientPt: TPoint): TVirtualElement;
function IsElement(Obj: TObject): Boolean;

implementation

uses
  System.IOUtils, System.JSON, DelphiSpy.Target, DelphiSpy.RttiAccess;

type
  TOwnerElements = class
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
  // The elements of each control and element that has some
  Owners: TDictionary<TObject, TOwnerElements>;
  Watcher: THostWatcher;
  Errors: TList<string>;
  // Elements that are gone, freed at the next RefreshAdapters: the request
  // that dropped them may still read them
  Graveyard: TObjectList<TVirtualElement>;
  Files: TArray<string>;
  Stamp: string;
  Loaded: Boolean;

{ TVirtualElement }

function TVirtualElement.Adapter: TAdapter;
begin
  Result := Rule.Adapter;
end;

function TVirtualElement.TryGetProp(const Name: string; out Value: string): Boolean;
var
  P: TPair<string, string>;
begin
  if SameText(Name, 'Text') then
  begin
    Value := Text;
    Exit(True);
  end;
  for P in Props do
    if SameText(P.Key, Name) then
    begin
      Value := P.Value;
      Exit(True);
    end;
  Result := False;
end;

{ TElementRule, TAdapter }

constructor TElementRule.Create;
begin
  inherited;
  Children := TObjectList<TElementRule>.Create;
end;

destructor TElementRule.Destroy;
begin
  Children.Free;
  inherited;
end;

constructor TAdapter.Create;
begin
  inherited;
  Elements := TObjectList<TElementRule>.Create;
end;

destructor TAdapter.Destroy;
begin
  Elements.Free;
  inherited;
end;

constructor TOwnerElements.Create;
begin
  inherited;
  List := TList<TVirtualElement>.Create;
end;

destructor TOwnerElements.Destroy;
begin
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

{ Owners }

// Watching works where the inspector shares the target's TComponent
function CanWatch(Owner: TObject): Boolean;
begin
  Result := not OwnRtl and not IsElement(Owner) and (Owner is TComponent);
end;

procedure Bury(E: TVirtualElement); forward;

// Forgets Owner's elements, and theirs
procedure DropOwner(Owner: TObject);
var
  Entry: TOwnerElements;
  E: TVirtualElement;
begin
  if not Owners.TryGetValue(Owner, Entry) then
    Exit;
  Owners.Remove(Owner);
  try
    for E in Entry.List do
      Bury(E);
  finally
    Entry.Free;
  end;
end;

procedure Bury(E: TVirtualElement);
begin
  Graveyard.Add(E);
  DropOwner(E);
end;

procedure THostWatcher.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited;
  if Operation = opRemove then
    DropOwner(AComponent);
end;

procedure DropAllOwners;
var
  Keys: TArray<TObject>;
  Owner: TObject;
begin
  Keys := Owners.Keys.ToArray;
  for Owner in Keys do
    if Owners.ContainsKey(Owner) then
    begin
      if CanWatch(Owner) then
        TComponent(Owner).RemoveFreeNotification(Watcher);
      DropOwner(Owner);
    end;
end;

function OwnerEntry(Owner: TObject): TOwnerElements;
begin
  if not Owners.TryGetValue(Owner, Result) then
  begin
    Result := TOwnerElements.Create;
    Owners.Add(Owner, Result);
    if CanWatch(Owner) then
      TComponent(Owner).FreeNotification(Watcher);
  end;
end;

{ Loading }

// Adapters\Vcl or Adapters\Fmx next to the inspector and in its parent folder,
// and the Vcl or Fmx folders of those in DELPHISPY_ADAPTERS
function AdapterFolders: TArray<string>;
var
  Dir, S: string;
begin
  Dir := ExtractFilePath(GetModuleName(HInstance));
  Result := [Dir + 'Adapters\' + AdapterFramework, ExpandFileName(Dir + '..\Adapters\' + AdapterFramework)];
  for S in GetEnvironmentVariable('DELPHISPY_ADAPTERS').Split([';']) do
    if Trim(S) <> '' then
      Result := Result + [IncludeTrailingPathDelimiter(Trim(S)) + AdapterFramework];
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

function CompileText(Value: TJSONValue; const Where, Key: string): IExpr;
begin
  Result := nil;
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

function Compile(Obj: TJSONObject; const Key, Where: string): IExpr;
var
  Value: TJSONValue;
begin
  Result := nil;
  if Obj = nil then
    Exit;
  Value := Obj.GetValue(Key);
  if Value <> nil then
    Result := CompileText(Value, Where, Key);
end;

// {"Name": "expression", ...}, in order
function CompileNamed(Obj: TJSONObject; const Key, Where: string): TArray<TNamedExpr>;
var
  Value: TJSONValue;
  Pair: TJSONPair;
  N: TNamedExpr;
begin
  Result := nil;
  Value := Obj.GetValue(Key);
  if Value = nil then
    Exit;
  if not (Value is TJSONObject) then
  begin
    AddError(Format('%s: "%s" must be an object of names and expressions.', [Where, Key]));
    Exit;
  end;
  for Pair in TJSONObject(Value) do
  begin
    N.Name := Pair.JsonString.Value;
    N.Expr := CompileText(Pair.JsonValue, Where + '.' + Key, N.Name);
    if N.Expr <> nil then
      Result := Result + [N];
  end;
end;

procedure LoadRules(A: TAdapter; Value: TJSONValue; List: TObjectList<TElementRule>; const Where: string;
  const LegacyHitTest: IExpr);
var
  Items: TArray<TJSONValue>;
  Item: TJSONValue;
  Obj: TJSONObject;
  R: TElementRule;
  I: Integer;
  RuleWhere: string;
  Id: TJSONValue;
begin
  Items := nil;
  if Value is TJSONArray then
    for I := 0 to TJSONArray(Value).Count - 1 do
      Items := Items + [TJSONArray(Value).Items[I]]
  else
    Items := [Value];
  for I := 0 to High(Items) do
  begin
    Item := Items[I];
    if Value is TJSONArray then
      RuleWhere := Format('%s[%d]', [Where, I])
    else
      RuleWhere := Where;
    if not (Item is TJSONObject) then
    begin
      AddError(Format('%s: must be an object.', [RuleWhere]));
      Continue;
    end;
    Obj := TJSONObject(Item);
    R := TElementRule.Create;
    List.Add(R);
    R.Adapter := A;
    R.Path := RuleWhere;
    R.Index := I;
    R.Vars := CompileNamed(Obj, 'vars', RuleWhere);
    R.Lets := CompileNamed(Obj, 'let', RuleWhere);
    R.Props := CompileNamed(Obj, 'properties', RuleWhere);
    if Obj.GetValue('identity') is TJSONArray then
      for Id in TJSONArray(Obj.GetValue('identity')) do
        R.Identity := R.Identity + [Id.Value]
    else if Obj.GetValue('identity') <> nil then
      AddError(Format('%s: "identity" must be a list of property names.', [RuleWhere]));
    R.Items := Compile(Obj, 'items', RuleWhere);
    if R.Items = nil then
      AddError(Format('%s: "items" is missing.', [RuleWhere]));
    R.Where := Compile(Obj, 'where', RuleWhere);
    R.Key := Compile(Obj, 'key', RuleWhere);
    R.Obj := Compile(Obj, 'object', RuleWhere);
    R.Name := Compile(Obj, 'name', RuleWhere);
    R.Cls := Compile(Obj, 'class', RuleWhere);
    R.Text := Compile(Obj, 'text', RuleWhere);
    R.Hint := Compile(Obj, 'hint', RuleWhere);
    R.Enabled := Compile(Obj, 'enabled', RuleWhere);
    R.Visible := Compile(Obj, 'visible', RuleWhere);
    R.Bounds := Compile(Obj, 'bounds', RuleWhere);
    R.HitTest := Compile(Obj, 'hitTest', RuleWhere);
    if (R.HitTest = nil) and (I = 0) then
      R.HitTest := LegacyHitTest;
    if Obj.GetValue('elements') <> nil then
      LoadRules(A, Obj.GetValue('elements'), R.Children, RuleWhere + '.elements', nil);
  end;
end;

procedure LoadAdapter(const FileName: string; Obj: TJSONObject);
var
  A: TAdapter;
  Where: string;
  Controls: TJSONObject;
  Value: TJSONValue;
begin
  A := TAdapter.Create;
  Adapters.Add(A);
  A.FileName := FileName;
  A.ClassName := Obj.GetValue<string>('class', '');
  Where := Format('%s, %s', [ExtractFileName(FileName), A.ClassName]);
  if A.ClassName = '' then
    AddError(Format('%s: an adapter has no "class".', [ExtractFileName(FileName)]));
  A.Parent := Compile(Obj, 'parent', Where);
  Value := Obj.GetValue('controls');
  if Value is TJSONObject then
  begin
    Controls := TJSONObject(Value);
    A.Controls.Items := Compile(Controls, 'items', Where + '.controls');
    A.Controls.Where := Compile(Controls, 'where', Where + '.controls');
    A.Controls.Select := Compile(Controls, 'select', Where + '.controls');
  end
  else if Value <> nil then
    AddError(Format('%s: "controls" must be an object.', [Where]));
  A.Vars := CompileNamed(Obj, 'vars', Where);
  Value := Obj.GetValue('elements');
  if Value <> nil then
    // A "hitTest" next to "elements" is the first rule's
    LoadRules(A, Value, A.Elements, Where + '.elements', Compile(Obj, 'hitTest', Where));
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
  // Elements refer to the rules
  DropAllOwners;
  Graveyard.Clear;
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

{ Evaluation }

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

// Evaluates E; False after recording the error
function TryEval(const Where, Rule: string; const E: IExpr; Scope: TExprScope; out V: TValue): Boolean;
begin
  try
    V := E.Eval(Scope);
    Result := True;
  except
    AddError(Format('%s.%s "%s": %s', [Where, Rule, E.Text, ExceptionMessage]));
    V := TValue.Empty;
    Result := False;
  end;
end;

function TryItems(const Where, Rule: string; const E: IExpr; Scope: TExprScope; out Items: TArray<TValue>): Boolean;
var
  V: TValue;
begin
  Items := nil;
  Result := TryEval(Where, Rule, E, Scope, V);
  if Result then
  try
    Items := ValueItems(V);
  except
    AddError(Format('%s.%s "%s": %s', [Where, Rule, E.Text, ExceptionMessage]));
    Result := False;
  end;
end;

function AdapterWhere(A: TAdapter): string;
begin
  Result := Format('%s, %s', [ExtractFileName(A.FileName), A.ClassName]);
end;

function AdapterParent(Ctrl: TObject): TObject;
var
  A: TAdapter;
  Scope: TExprScope;
  V: TValue;
begin
  Result := nil;
  if (Ctrl = nil) or IsElement(Ctrl) then
    Exit;
  for A in ChainOf(Ctrl) do
    if A.Parent <> nil then
    begin
      Scope := TExprScope.Create(Ctrl);
      try
        Scope.SetVar('Host', Ctrl);
        if TryEval(AdapterWhere(A), 'parent', A.Parent, Scope, V) then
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
  Scope, ItemScope: TExprScope;
  I: Integer;
  Obj: TObject;
begin
  Result := nil;
  if IsElement(Ctrl) then
    Exit;
  for A in ChainOf(Ctrl) do
    if A.Controls.Items <> nil then
    begin
      Scope := TExprScope.Create(Ctrl);
      try
        Scope.SetVar('Host', Ctrl);
        if not TryItems(AdapterWhere(A), 'controls.items', A.Controls.Items, Scope, Items) then
          Exit;
        for I := 0 to High(Items) do
        begin
          Item := Items[I];
          ItemScope := TExprScope.Create(Item, Scope);
          try
            ItemScope.SetVar('Index', TValue.From<Integer>(I));
            if A.Controls.Where <> nil then
              if not TryEval(AdapterWhere(A), 'controls.where', A.Controls.Where, ItemScope, V) or
                not ValueToBool(V) then
                Continue;
            if A.Controls.Select <> nil then
            begin
              if not TryEval(AdapterWhere(A), 'controls.select', A.Controls.Select, ItemScope, V) then
                Continue;
              Obj := ValueToObject(V);
            end
            else
              Obj := ValueToObject(Item);
            if (Obj <> nil) and (Obj <> Ctrl) then
              Result := Result + [Obj];
          finally
            ItemScope.Free;
          end;
        end;
      finally
        Scope.Free;
      end;
      Exit;
    end;
end;

// The rules for Owner's elements; Host and the owner's item with them
function RulesOf(Owner: TObject; out Host: TObject; out OwnerItem: TValue): TList<TElementRule>;
var
  A: TAdapter;
  E: TVirtualElement;
begin
  Result := nil;
  if Owner = nil then
    Exit;
  if IsElement(Owner) then
  begin
    E := TVirtualElement(Owner);
    Host := E.Host;
    OwnerItem := E.Item;
    if E.Rule.Children.Count > 0 then
      Result := E.Rule.Children;
    Exit;
  end;
  Host := Owner;
  OwnerItem := Owner;
  for A in ChainOf(Owner) do
    if A.Elements.Count > 0 then
      Exit(A.Elements);
end;

function HasElements(Owner: TObject): Boolean;
var
  Host: TObject;
  OwnerItem: TValue;
begin
  Result := RulesOf(Owner, Host, OwnerItem) <> nil;
end;

// The adapter's "vars", computed on the control; the parent of the rules'
// scopes
function HostScope(A: TAdapter; Host: TObject): TExprScope;
var
  N: TNamedExpr;
  V: TValue;
begin
  Result := TExprScope.Create(Host);
  Result.SetVar('Host', Host);
  for N in A.Vars do
  begin
    TryEval(AdapterWhere(A), 'vars.' + N.Name, N.Expr, Result, V);
    Result.SetVar(N.Name, V);
  end;
end;

// Scope of "vars", "items" and "hitTest": Self and Parent are the owner's item
function OwnerScope(R: TElementRule; Host: TObject; const OwnerItem: TValue; Outer: TExprScope): TExprScope;
var
  N: TNamedExpr;
  V: TValue;
begin
  Result := TExprScope.Create(OwnerItem, Outer);
  Result.SetVar('Host', Host);
  Result.SetVar('Parent', OwnerItem);
  for N in R.Vars do
  begin
    TryEval(R.Path, 'vars.' + N.Name, N.Expr, Result, V);
    Result.SetVar(N.Name, V);
  end;
end;

function ItemKey(R: TElementRule; const Item: TValue; Index: Integer; Scope: TExprScope): string;
var
  V: TValue;
begin
  if (R.Key <> nil) and TryEval(R.Path, 'key', R.Key, Scope, V) then
    Result := Format('%d:k:%s', [R.Index, ValueToText(V)])
  else if (Item.Kind = tkClass) and not Item.IsEmpty then
    Result := Format('%d:o:%p', [R.Index, Pointer(Item.AsObject)])
  else
    Result := Format('%d:i:%d', [R.Index, Index]);
end;

procedure FillElement(R: TElementRule; E: TVirtualElement; Scope: TExprScope);
var
  V: TValue;
  S: string;
  N: TNamedExpr;
begin
  // The object first: the defaults of the other values come from it
  E.Source := ValueToObject(E.Item);
  if (R.Obj <> nil) and TryEval(R.Path, 'object', R.Obj, Scope, V) then
    E.Source := ValueToObject(V);
  Scope.SetVar('Object', E.Source);

  E.ElementName := '';
  if (R.Name <> nil) and TryEval(R.Path, 'name', R.Name, Scope, V) then
    E.ElementName := ValueToText(V)
  else if (E.Source <> nil) and IsKindOf(E.Source, TComponent) then
    E.ElementName := TComponent(E.Source).Name;

  if (R.Cls <> nil) and TryEval(R.Path, 'class', R.Cls, Scope, V) then
    E.ElementClass := ValueToText(V)
  else if E.Source <> nil then
    E.ElementClass := E.Source.ClassName
  else
    E.ElementClass := 'TVirtualElement';

  E.Text := '';
  if (R.Text <> nil) and TryEval(R.Path, 'text', R.Text, Scope, V) then
    E.Text := ValueToText(V)
  else if (E.Source <> nil) and PropString(E.Source, 'Caption', S) then
    E.Text := S;

  E.Hint := '';
  if (R.Hint <> nil) and TryEval(R.Path, 'hint', R.Hint, Scope, V) then
    E.Hint := ValueToText(V)
  else if (E.Source <> nil) and PropString(E.Source, 'Hint', S) then
    E.Hint := S;

  if (R.Enabled <> nil) and TryEval(R.Path, 'enabled', R.Enabled, Scope, V) then
    E.Enabled := ValueToBool(V)
  else
    E.Enabled := (E.Source = nil) or PropBool(E.Source, 'Enabled', True);

  E.Visible := True;
  if (R.Visible <> nil) and TryEval(R.Path, 'visible', R.Visible, Scope, V) then
    E.Visible := ValueToBool(V);

  E.HasBounds := False;
  E.Bounds := TRect.Empty;
  if (R.Bounds <> nil) and TryEval(R.Path, 'bounds', R.Bounds, Scope, V) then
  begin
    E.HasBounds := ValueToRect(V, E.Bounds);
    if not E.HasBounds and not ValueIsNil(V) then
      AddError(Format('%s.bounds "%s": %s is not a TRect.', [R.Path, R.Bounds.Text, ValueToText(V)]));
  end;

  E.Props := nil;
  for N in R.Props do
    if TryEval(R.Path, 'properties.' + N.Name, N.Expr, Scope, V) then
      E.Props := E.Props + [TPair<string, string>.Create(N.Name, ValueToText(V))];
end;

function ElementsOf(Owner: TObject): TArray<TVirtualElement>;
var
  Rules: TList<TElementRule>;
  R: TElementRule;
  Host: TObject;
  OwnerItem, Item, V: TValue;
  Items: TArray<TValue>;
  Entry: TOwnerElements;
  Old: TDictionary<string, TVirtualElement>;
  Outer, Scope, ItemScope: TExprScope;
  E: TVirtualElement;
  Key: string;
  N: TNamedExpr;
  I: Integer;
begin
  Result := nil;
  Rules := RulesOf(Owner, Host, OwnerItem);
  if Rules = nil then
  begin
    DropOwner(Owner);
    Exit;
  end;
  Entry := OwnerEntry(Owner);
  Outer := HostScope(Rules[0].Adapter, Host);
  // The same instance for the same key, so that addresses stay valid
  Old := TDictionary<string, TVirtualElement>.Create;
  try
    for E in Entry.List do
      if Old.ContainsKey(E.FKey) then
        Bury(E)
      else
        Old.Add(E.FKey, E);
    Entry.List.Clear;
    for R in Rules do
    begin
      if R.Items = nil then
        Continue;
      Scope := OwnerScope(R, Host, OwnerItem, Outer);
      try
        if not TryItems(R.Path, 'items', R.Items, Scope, Items) then
          Continue;
        for I := 0 to High(Items) do
        begin
          Item := Items[I];
          ItemScope := TExprScope.Create(Item, Scope);
          try
            ItemScope.SetVar('Index', TValue.From<Integer>(I));
            for N in R.Lets do
            begin
              TryEval(R.Path, 'let.' + N.Name, N.Expr, ItemScope, V);
              ItemScope.SetVar(N.Name, V);
            end;
            if R.Where <> nil then
              if not TryEval(R.Path, 'where', R.Where, ItemScope, V) or not ValueToBool(V) then
                Continue;
            Key := ItemKey(R, Item, I, ItemScope);
            if Old.TryGetValue(Key, E) then
              Old.Remove(Key)
            else
            begin
              // Two items with one key: the second gets an element of its own
              E := TVirtualElement.Create;
              E.FKey := Key;
            end;
            E.Host := Host;
            E.Owner := Owner;
            E.Rule := R;
            E.Item := Item;
            E.Index := Entry.List.Count;
            Entry.List.Add(E);
            FillElement(R, E, ItemScope);
          finally
            ItemScope.Free;
          end;
        end;
      finally
        Scope.Free;
      end;
    end;
    for E in Old.Values do
      Bury(E);
  finally
    Old.Free;
    Outer.Free;
  end;
  Result := Entry.List.ToArray;
end;

// Owner's element at the point, by a rule's hitTest or by bounds
function DirectElementAt(Owner: TObject; const ClientPt: TPoint): TVirtualElement;
var
  Elements: TArray<TVirtualElement>;
  Rules: TList<TElementRule>;
  R: TElementRule;
  Host: TObject;
  OwnerItem, V: TValue;
  E: TVirtualElement;
  Outer, Scope: TExprScope;
  Obj: TObject;
  Index, N: Int64;
begin
  Result := nil;
  Elements := ElementsOf(Owner);
  if Elements = nil then
    Exit;
  Rules := RulesOf(Owner, Host, OwnerItem);
  Outer := nil;
  try
  for R in Rules do
  begin
    if R.HitTest = nil then
      Continue;
    if Outer = nil then
      Outer := HostScope(R.Adapter, Host);
    Scope := OwnerScope(R, Host, OwnerItem, Outer);
    try
      Scope.SetVar('Point', TValue.From<TPoint>(ClientPt));
      if not TryEval(R.Path, 'hitTest', R.HitTest, Scope, V) or ValueIsNil(V) then
        Continue;
      Obj := ValueToObject(V);
      if Obj <> nil then
      begin
        for E in Elements do
          if (E.Rule = R) and ((ValueToObject(E.Item) = Obj) or (E.Source = Obj)) then
            Exit(E);
        Continue;
      end;
      Index := ValueToInt(V);
      N := 0;
      for E in Elements do
        if E.Rule = R then
        begin
          if N = Index then
            Exit(E);
          Inc(N);
        end;
    finally
      Scope.Free;
    end;
  end;
  finally
    Outer.Free;
  end;
  for E in Elements do
    if E.Visible and E.HasBounds and E.Bounds.Contains(ClientPt) then
      Exit(E);
end;

function ElementAt(Ctrl: TObject; const ClientPt: TPoint): TVirtualElement;
var
  Inner: TVirtualElement;
  Depth: Integer;
begin
  Result := DirectElementAt(Ctrl, ClientPt);
  Depth := 0;
  while (Result <> nil) and (Depth < 20) do
  begin
    Inner := DirectElementAt(Result, ClientPt);
    if Inner = nil then
      Break;
    Result := Inner;
    Inc(Depth);
  end;
end;

function IsElement(Obj: TObject): Boolean;
begin
  Result := Obj is TVirtualElement;
end;

initialization
  Adapters := TObjectList<TAdapter>.Create;
  Chains := TDictionary<TClass, TArray<TAdapter>>.Create;
  Owners := TDictionary<TObject, TOwnerElements>.Create;
  Watcher := THostWatcher.Create(nil);
  Errors := TList<string>.Create;
  Graveyard := TObjectList<TVirtualElement>.Create;
finalization
  // Controls that live on must not notify a freed watcher
  DropAllOwners;
  Watcher.Free;
  Owners.Free;
  Chains.Free;
  Adapters.Free;
  Errors.Free;
  Graveyard.Free;
end.
