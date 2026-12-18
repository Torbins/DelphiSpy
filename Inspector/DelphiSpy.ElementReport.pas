unit DelphiSpy.ElementReport;

{ What reports and requests do with adapters (DelphiSpy.Adapters) and their
  virtual elements, as far as it doesn't depend on the framework. The VCL
  inspectors (DelphiSpy.Inspector, DelphiSpy.VclRttiInspector) and the FMX
  inspector (DelphiSpy.FmxInspector) give it their tree (TFrameworkTree) and
  what only they can work out: an element's rectangle on the screen, its
  form, the paths that select it. Runs inside the target, on its GUI thread.

  The tree that reports show is the framework's, with what adapters add: a
  control without a parent gets the parent an adapter names, controls get the
  parentless controls an adapter adds as more children, then their virtual
  elements; an element's children are its nested elements. }

interface

uses
  Winapi.Windows, System.Types, System.SysUtils, System.JSON,
  DelphiSpy.Adapters, DelphiSpy.Input;

type
  // The framework's tree, without adapters
  TFrameworkTree = record
    // A control's parent, or nil
    Parent: TFunc<TObject, TObject>;
    Children: TFunc<TObject, TArray<TObject>>;
    // The objects adapters apply to: controls
    IsControl: TFunc<TObject, Boolean>;
  end;

  // What only the inspector can say about an element, for its report
  TElementParts = record
    // In physical screen coordinates
    ScreenRect: TRect;
    ParentPath: string;
    Paths, Parents, Children: TJSONArray;
    // The form, or nil
    Form: TJSONObject;
  end;

const
  // Guards walks of the tree against cycles that adapters could make
  MaxTreeDepth = 100;

// Obj's parent: an element's owner (its control, or the element it is nested
// in), a control's parent, else the parent an adapter gives it
function NodeParentOf(const Tree: TFrameworkTree; Obj: TObject): TObject;
// Obj's children: a control's, then the parentless controls an adapter adds,
// then its elements; an element's nested elements
function NodeChildrenOf(const Tree: TFrameworkTree; Obj: TObject): TArray<TObject>;

// An element's name, or <its class>, for parent paths
function ElementDisplayName(E: TVirtualElement): string;
// The item of "children" for an element
function ElementChildJson(E: TVirtualElement; ChildCount: Integer): TJSONObject;
// The item of "parents" for an element, without its "children"
function ElementParentJson(E: TVirtualElement): TJSONObject;
// The report's "control" for an element. The JSON of Parts becomes part of
// it.
function ElementJson(E: TVirtualElement; const Parts: TElementParts): TJSONObject;

// "adapterErrors" of a report: the errors of the adapter files and their
// expressions since the last report, for whoever writes them
procedure AddAdapterErrors(Report: TJSONObject);
// Op "eval": the value of "expression" (DelphiSpy.Expr). Self is the
// control, or an element's item; for an element, Object is its object, Parent
// its owner's item, and Host its control.
function EvalReply(Node: TObject; Request: TJSONObject): string;
// Op "value" for an element's own values (Text, its adapter's "properties");
// '' if "property" isn't one
function ElementValueReply(E: TVirtualElement; Request: TJSONObject): string;
// Op "input" for an element: the input target of its control, with the
// state of the element and of those it is nested in, and its center
function ElementInputTarget(E: TVirtualElement; const HostTarget: TInputTarget;
  const ScreenRect: TRect): TInputTarget;

implementation

uses
  System.Classes, System.TypInfo, System.Rtti, System.Generics.Collections,
  DelphiSpy.Expr, DelphiSpy.Members, DelphiSpy.Report, DelphiSpy.Target;

{ Tree }

function NodeParentOf(const Tree: TFrameworkTree; Obj: TObject): TObject;
var
  P: TObject;
begin
  Result := nil;
  if Obj = nil then
    Exit;
  if IsElement(Obj) then
    Exit(TVirtualElement(Obj).Owner);
  if not Tree.IsControl(Obj) then
    Exit;
  Result := Tree.Parent(Obj);
  if Result <> nil then
    Exit;
  P := AdapterParent(Obj);
  if (P <> nil) and (P <> Obj) and Tree.IsControl(P) then
    Result := P;
end;

function NodeChildrenOf(const Tree: TFrameworkTree; Obj: TObject): TArray<TObject>;
var
  Extra: TObject;
  E: TVirtualElement;
begin
  Result := nil;
  if Obj = nil then
    Exit;
  if not IsElement(Obj) then
  begin
    if not Tree.IsControl(Obj) then
      Exit;
    Result := Tree.Children(Obj);
    for Extra in AdapterControls(Obj) do
      if Tree.IsControl(Extra) and (Tree.Parent(Extra) = nil) then
        Result := Result + [Extra];
  end;
  for E in ElementsOf(Obj) do
    Result := Result + [TObject(E)];
end;

{ JSON }

function ElementDisplayName(E: TVirtualElement): string;
begin
  Result := E.ElementName;
  if Result = '' then
    Result := '<' + E.ElementClass + '>';
end;

function ElementChildJson(E: TVirtualElement; ChildCount: Integer): TJSONObject;
begin
  Result := TJSONObject.Create;
  AddStr(Result, 'name', E.ElementName);
  AddStr(Result, 'className', E.ElementClass);
  AddStr(Result, 'address', AddressText(E));
  AddBool(Result, 'visible', E.Visible);
  AddBool(Result, 'enabled', E.Enabled);
  if E.Text <> '' then
    AddStr(Result, 'text', Shorten(E.Text));
  AddInt(Result, 'childCount', ChildCount);
  AddBool(Result, 'element', True);
end;

function ElementParentJson(E: TVirtualElement): TJSONObject;
begin
  Result := TJSONObject.Create;
  AddStr(Result, 'name', E.ElementName);
  AddStr(Result, 'className', E.ElementClass);
  AddStr(Result, 'kind', 'element');
  AddStr(Result, 'address', AddressText(E));
  AddBool(Result, 'visible', E.Visible);
  AddBool(Result, 'enabled', E.Enabled);
  AddBool(Result, 'element', True);
end;

// An element's values (Text and the adapter's "properties") as properties,
// before those of its object
procedure AddElementProperties(Report: TJSONObject; E: TVirtualElement);
var
  Old, List: TJSONArray;
  Pair: TJSONPair;
  P: TPair<string, string>;

  procedure Add(const Name, Value: string);
  var
    Item: TJSONObject;
  begin
    Item := TJSONObject.Create;
    AddStr(Item, 'name', Name);
    AddStr(Item, 'path', Name);
    AddStr(Item, 'type', 'string');
    AddStr(Item, 'kind', 'string');
    AddStr(Item, 'value', Shorten(Value));
    AddStr(Item, 'scope', 'element');
    AddBool(Item, 'editable', False);
    List.AddElement(Item);
  end;

begin
  List := TJSONArray.Create;
  Add('Text', E.Text);
  for P in E.Props do
    Add(P.Key, P.Value);
  Pair := Report.RemovePair('properties');
  if Pair <> nil then
  try
    if Pair.JsonValue is TJSONArray then
    begin
      Old := TJSONArray(Pair.JsonValue);
      while Old.Count > 0 do
        List.AddElement(Old.Remove(0));
    end;
  finally
    Pair.Free;
  end;
  Report.AddPair('properties', List);
end;

function ElementJson(E: TVirtualElement; const Parts: TElementParts): TJSONObject;
var
  Src: TObject;
  Bounds, Info: TJSONObject;
begin
  Src := E.Source;
  Result := TJSONObject.Create;
  AddStr(Result, 'name', E.ElementName);
  AddStr(Result, 'className', E.ElementClass);
  if Src <> nil then
  begin
    AddStr(Result, 'unitName', Src.UnitName);
    AddStr(Result, 'module', ModulePath(ModuleOf(Src.ClassType)));
  end;
  AddStr(Result, 'address', AddressText(E));
  if (Src <> nil) and IsKindOf(Src, TComponent) then
    AddStr(Result, 'path', ComponentPath(TComponent(Src)));
  AddStr(Result, 'parentPath', Parts.ParentPath);
  Result.AddPair('paths', Parts.Paths);
  AddStr(Result, 'text', Shorten(E.Text));
  AddStr(Result, 'hint', Shorten(E.Hint));
  AddBool(Result, 'visible', E.Visible);
  AddBool(Result, 'enabled', E.Enabled);
  AddBool(Result, 'isWinControl', False);

  Info := TJSONObject.Create;
  AddStr(Info, 'adapter', ExtractFileName(E.Adapter.FileName));
  AddStr(Info, 'adapterClass', E.Adapter.ClassName);
  AddStr(Info, 'rule', E.Rule.Path);
  AddStr(Info, 'host', AddressText(E.Host));
  AddStr(Info, 'owner', AddressText(E.Owner));
  AddInt(Info, 'index', E.Index);
  if Src <> nil then
  begin
    AddStr(Info, 'objectClass', Src.ClassName);
    AddStr(Info, 'objectAddress', AddressText(Src));
  end;
  Result.AddPair('element', Info);

  Bounds := TJSONObject.Create;
  AddInt(Bounds, 'left', E.Bounds.Left);
  AddInt(Bounds, 'top', E.Bounds.Top);
  AddInt(Bounds, 'width', E.Bounds.Width);
  AddInt(Bounds, 'height', E.Bounds.Height);
  Result.AddPair('bounds', Bounds);
  Result.AddPair('screenRect', RectJson(Parts.ScreenRect));
  if Parts.Form <> nil then
    Result.AddPair('form', Parts.Form);

  if (Src <> nil) and IsKindOf(Src, TComponent) then
    Result.AddPair('owners', OwnersJson(TComponent(Src)))
  else
    Result.AddPair('owners', TJSONArray.Create);
  Result.AddPair('parents', Parts.Parents);
  Result.AddPair('children', Parts.Children);
  if Src <> nil then
  begin
    Result.AddPair('classHierarchy', ClassHierarchyJson(Src.ClassType));
    AddProperties(Result, Src);
  end
  else
  begin
    Result.AddPair('classHierarchy', TJSONArray.Create);
    Result.AddPair('properties', TJSONArray.Create);
    Result.AddPair('events', TJSONArray.Create);
  end;
  AddElementProperties(Result, E);
end;

procedure AddAdapterErrors(Report: TJSONObject);
var
  Errors: TArray<string>;
  List: TJSONArray;
  S: string;
begin
  Errors := TakeAdapterErrors;
  if Errors = nil then
    Exit;
  List := TJSONArray.Create;
  for S in Errors do
    List.Add(S);
  Report.AddPair('adapterErrors', List);
end;

{ Requests }

function EvalReply(Node: TObject; Request: TJSONObject): string;
var
  Text: string;
  Scope: TExprScope;
  E: TVirtualElement;
  V: TValue;
  Reply: TJSONObject;
begin
  Text := Request.GetValue<string>('expression', '');
  if IsElement(Node) then
  begin
    E := TVirtualElement(Node);
    Scope := TExprScope.Create(E.Item);
    Scope.SetVar('Object', E.Source);
    Scope.SetVar('Host', E.Host);
    if IsElement(E.Owner) then
      Scope.SetVar('Parent', TVirtualElement(E.Owner).Item)
    else
      Scope.SetVar('Parent', E.Host);
  end
  else
  begin
    Scope := TExprScope.Create(Node);
    Scope.SetVar('Host', Node);
  end;
  try
    try
      V := CompileExpr(Text).Eval(Scope);
    except
      Exit(ErrorReport(Format('Cannot evaluate %s: %s', [Text, ExceptionMessage])));
    end;
    Reply := TJSONObject.Create;
    try
      AddBool(Reply, 'ok', True);
      AddStr(Reply, 'address', AddressText(Node));
      AddStr(Reply, 'expression', Text);
      AddStr(Reply, 'value', ValueToText(V));
      if V.IsEmpty then
        AddStr(Reply, 'type', 'nil')
      else if V.Kind = tkClass then
        AddStr(Reply, 'type', V.AsObject.ClassName)
      else
        AddStr(Reply, 'type', GetTypeName(V.TypeInfo));
      Result := Reply.ToJSON;
    finally
      Reply.Free;
    end;
  finally
    Scope.Free;
  end;
end;

function ElementValueReply(E: TVirtualElement; Request: TJSONObject): string;
var
  Name, Text: string;
  Reply: TJSONObject;
begin
  Name := Request.GetValue<string>('property', '');
  if not E.TryGetProp(Name, Text) then
    Exit('');
  Reply := TJSONObject.Create;
  try
    AddBool(Reply, 'ok', True);
    AddStr(Reply, 'address', AddressText(E));
    AddStr(Reply, 'property', Name);
    AddStr(Reply, 'value', Text);
    Result := Reply.ToJSON;
  finally
    Reply.Free;
  end;
end;

function ElementInputTarget(E: TVirtualElement; const HostTarget: TInputTarget;
  const ScreenRect: TRect): TInputTarget;
var
  Owner: TObject;
begin
  Result := HostTarget;
  Result.Ctrl := E;
  // The cell City, not TVirtualElement
  Result.Name := Trim(E.ElementClass + ' ' + E.ElementName);
  Owner := E;
  while IsElement(Owner) do
  begin
    Result.Enabled := Result.Enabled and TVirtualElement(Owner).Enabled;
    Result.Visible := Result.Visible and TVirtualElement(Owner).Visible;
    Owner := TVirtualElement(Owner).Owner;
  end;
  Result.Focus := nil;
  if Result.MouseWnd <> 0 then
    Result.Center := ScreenRect.CenterPoint;
end;

end.
