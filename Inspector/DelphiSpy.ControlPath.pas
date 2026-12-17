unit DelphiSpy.ControlPath;

{ Paths that select a control, written like XPath: requests may name their
  control by "path" instead of "address", and reports list the paths that
  select their control ("paths").

  The tree is the target's forms (the root's children) and their controls'
  parent-child nesting, as reports show it. A path is steps separated by "/"
  (the children of the controls selected so far) or "//" (their
  descendants, at any depth):

    /frmMain//btnOk                       btnOk anywhere on frmMain
    /frmMain/pnlBottom/btnOk              by the names of all its parents
    /TfrmMain/TPanel[2]/TButton[1]        by classes; [n] counts from 1
    /frmMain//TButton[@Caption='OK']      by a property
    //TEdit[@Hint='Name' and @Visible='True']
    //*[contains(@Caption, 'Save')]

  A path that starts with "/" starts at the root; one that doesn't, at the
  scope (the control of "address", if the request has both), or at the root.
  With a scope, the root's only child is the scope.

  A step is a name test, then predicates in brackets. The test matches a
  control whose Name, StyleName (FireMonkey) or class name is the test, not
  case sensitive, with the wildcards * and ?; "*" matches every control, "."
  the current one and ".." its parent. Predicates keep, of the controls the
  test matched among one parent's children:
    [n], [last()]            the nth or the last one
    [@Prop]                  those whose property Prop is not empty
    [@Prop='text']           equal, not case sensitive; also !=
    [contains(@Prop, 'x')], [starts-with(@Prop, 'x')], [ends-with(@Prop, 'x')]
  joined with "and", "or", "not(...)" and parentheses. Prop is any property
  of the report's list (Caption, Font.Name, BoundsRect.Left), its value
  written as the report shows it; references to components compare by the
  component's name. Texts are quoted with ' or " (the quote doubled inside).

  The virtual elements of adapters (DelphiSpy.Adapters) are part of the tree:
  a step tests their name and class, predicates the properties of their
  object.

  The matches are in tree order: the forms' order, then depth first. }

interface

uses
  System.SysUtils, System.JSON;

type
  // The tree of a framework's controls
  TPathTree = record
    // The forms: the root's children
    Forms: TFunc<TArray<TObject>>;
    Children: TFunc<TObject, TArray<TObject>>;
    // nil for a form
    Parent: TFunc<TObject, TObject>;
  end;

  EPathError = class(Exception);

// The controls that Path selects, in tree order. Raises EPathError if Path
// isn't a valid path.
function FindByPath(const Tree: TPathTree; const Path: string; Scope: TObject): TArray<TObject>;
// The paths that select Ctrl and only Ctrl, as "paths" of a report: objects
// with "kind" (name, names, classes, text, property) and "path"
function ControlPathsJson(const Tree: TPathTree; Ctrl: TObject): TJSONArray;
// The error reply when no control matches: it has "notFound":true
function NotFoundReport(const Path: string): string;
// The control that "path" of Request selects, within Ctrl if it isn't nil
// (the control of "address"); Matches is how many it selects. Leaves Ctrl
// as it is, with Matches 0, if Request has no path. False, with the error
// reply in Error, if the path is invalid or selects nothing.
function ResolveRequestPath(const Tree: TPathTree; Request: TJSONObject; var Ctrl: TObject;
  out Matches: Integer; out Error: string): Boolean;

implementation

uses
  System.Classes, System.TypInfo, System.Generics.Collections, System.StrUtils, DelphiSpy.Target, DelphiSpy.Members,
  DelphiSpy.Report, DelphiSpy.Adapters;

{ Wildcards }

// Mask with * and ?, not case sensitive
function MatchesWild(const Mask, Text: string): Boolean;
var
  M, T: string;

  function Match(Mi, Ti: Integer): Boolean;
  var
    I: Integer;
  begin
    while Mi <= Length(M) do
    begin
      if M[Mi] = '*' then
      begin
        while (Mi <= Length(M)) and (M[Mi] = '*') do
          Inc(Mi);
        if Mi > Length(M) then
          Exit(True);
        for I := Ti to Length(T) do
          if Match(Mi, I) then
            Exit(True);
        Exit(False);
      end;
      if (Ti > Length(T)) or ((M[Mi] <> '?') and (M[Mi] <> T[Ti])) then
        Exit(False);
      Inc(Mi);
      Inc(Ti);
    end;
    Result := Ti > Length(T);
  end;

begin
  M := AnsiUpperCase(Mask);
  T := AnsiUpperCase(Text);
  Result := Match(1, 1);
end;

{ Syntax }

type
  TExprKind = (ekOr, ekAnd, ekNot, ekHas, ekEquals, ekNotEquals, ekContains, ekStartsWith, ekEndsWith);

  TExpr = class
    Kind: TExprKind;
    Left, Right: TExpr;
    Prop, Value: string;
    destructor Destroy; override;
  end;

  TPredKind = (pkIndex, pkLast, pkExpr);

  TPred = class
    Kind: TPredKind;
    Index: Integer;
    Expr: TExpr;
    destructor Destroy; override;
  end;

  TStepKind = (skTest, skSelf, skParent);

  TStep = class
    Kind: TStepKind;
    Descendants: Boolean; // after "//"
    Test: string;
    Preds: TObjectList<TPred>;
    constructor Create;
    destructor Destroy; override;
  end;

  TParsedPath = class
    Absolute: Boolean;
    Steps: TObjectList<TStep>;
    constructor Create;
    destructor Destroy; override;
  end;

  TPathParser = record
  private
    S: string;
    P: Integer;
    procedure Fail(const Msg: string);
    function AtEnd: Boolean;
    function Peek: Char;
    function LookingAt(const Text: string): Boolean;
    procedure SkipSpaces;
    procedure Expect(const Text: string);
    function Ident: string;
    function PropName: string;
    function Literal: string;
    function ParseOr: TExpr;
    function ParseAnd: TExpr;
    function ParseUnary: TExpr;
    function ParsePred: TPred;
    function ParseStep: TStep;
  public
    function Parse(const Path: string): TParsedPath;
  end;

destructor TExpr.Destroy;
begin
  Left.Free;
  Right.Free;
  inherited;
end;

destructor TPred.Destroy;
begin
  Expr.Free;
  inherited;
end;

constructor TStep.Create;
begin
  inherited;
  Preds := TObjectList<TPred>.Create;
end;

destructor TStep.Destroy;
begin
  Preds.Free;
  inherited;
end;

constructor TParsedPath.Create;
begin
  inherited;
  Steps := TObjectList<TStep>.Create;
end;

destructor TParsedPath.Destroy;
begin
  Steps.Free;
  inherited;
end;

procedure TPathParser.Fail(const Msg: string);
begin
  raise EPathError.CreateFmt('Invalid path "%s": %s (at character %d).', [S, Msg, P]);
end;

function TPathParser.AtEnd: Boolean;
begin
  Result := P > Length(S);
end;

function TPathParser.Peek: Char;
begin
  if AtEnd then
    Result := #0
  else
    Result := S[P];
end;

function TPathParser.LookingAt(const Text: string): Boolean;
begin
  Result := SameText(Copy(S, P, Length(Text)), Text);
end;

procedure TPathParser.SkipSpaces;
begin
  while not AtEnd and (S[P] <= ' ') do
    Inc(P);
end;

procedure TPathParser.Expect(const Text: string);
begin
  SkipSpaces;
  if not LookingAt(Text) then
    Fail(Format('"%s" expected', [Text]));
  Inc(P, Length(Text));
end;

function IsIdentChar(C: Char): Boolean;
begin
  Result := CharInSet(C, ['A'..'Z', 'a'..'z', '0'..'9', '_', '-']) or (C > #127);
end;

function TPathParser.Ident: string;
var
  Start: Integer;
begin
  SkipSpaces;
  Start := P;
  while not AtEnd and IsIdentChar(S[P]) do
    Inc(P);
  Result := Copy(S, Start, P - Start);
end;

// A property's path: Caption, Font.Name, Panels[0].Text
function TPathParser.PropName: string;
var
  Start: Integer;
begin
  Expect('@');
  Start := P;
  while not AtEnd and (IsIdentChar(S[P]) or (S[P] = '.') or
    ((S[P] = '[') and (P < Length(S)) and CharInSet(S[P + 1], ['0'..'9']))) do
    if S[P] = '[' then
    begin
      while not AtEnd and (S[P] <> ']') do
        Inc(P);
      Inc(P);
    end
    else
      Inc(P);
  Result := Copy(S, Start, P - Start);
  if Result = '' then
    Fail('a property name expected after "@"');
end;

// 'text', "text" (the quote doubled inside), or a bare word or number
function TPathParser.Literal: string;
var
  Quote: Char;
  Start: Integer;
begin
  SkipSpaces;
  if CharInSet(Peek, ['''', '"']) then
  begin
    Quote := Peek;
    Inc(P);
    Result := '';
    while True do
    begin
      if AtEnd then
        Fail('the text has no closing quote');
      if S[P] = Quote then
      begin
        if (P < Length(S)) and (S[P + 1] = Quote) then
        begin
          Result := Result + Quote;
          Inc(P, 2);
          Continue;
        end;
        Inc(P);
        Break;
      end;
      Result := Result + S[P];
      Inc(P);
    end;
  end
  else
  begin
    Start := P;
    while not AtEnd and (IsIdentChar(S[P]) or CharInSet(S[P], ['.', '+', '$'])) do
      Inc(P);
    Result := Copy(S, Start, P - Start);
    if Result = '' then
      Fail('a value expected');
  end;
end;

function TPathParser.ParseOr: TExpr;
var
  Save: Integer;
  Node: TExpr;
begin
  Result := ParseAnd;
  try
    while True do
    begin
      Save := P;
      if not SameText(Ident, 'or') then
      begin
        P := Save;
        Exit;
      end;
      Node := TExpr.Create;
      Node.Kind := ekOr;
      Node.Left := Result;
      Result := Node;
      Node.Right := ParseAnd;
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TPathParser.ParseAnd: TExpr;
var
  Save: Integer;
  Node: TExpr;
begin
  Result := ParseUnary;
  try
    while True do
    begin
      Save := P;
      if not SameText(Ident, 'and') then
      begin
        P := Save;
        Exit;
      end;
      Node := TExpr.Create;
      Node.Kind := ekAnd;
      Node.Left := Result;
      Result := Node;
      Node.Right := ParseUnary;
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TPathParser.ParseUnary: TExpr;
var
  Save: Integer;
  Name: string;
  Kind: TExprKind;
begin
  SkipSpaces;
  if Peek = '(' then
  begin
    Inc(P);
    Result := ParseOr;
    try
      Expect(')');
    except
      Result.Free;
      raise;
    end;
    Exit;
  end;

  if Peek = '@' then
  begin
    Result := TExpr.Create;
    try
      Result.Prop := PropName;
      SkipSpaces;
      if LookingAt('!=') then
      begin
        Inc(P, 2);
        Result.Kind := ekNotEquals;
        Result.Value := Literal;
      end
      else if LookingAt('=') then
      begin
        Inc(P);
        Result.Kind := ekEquals;
        Result.Value := Literal;
      end
      else
        Result.Kind := ekHas;
    except
      Result.Free;
      raise;
    end;
    Exit;
  end;

  Save := P;
  Name := Ident;
  SkipSpaces;
  if (Name = '') or (Peek <> '(') then
  begin
    P := Save;
    Fail('"@property", a function or "(" expected');
  end;
  Inc(P);
  if SameText(Name, 'not') then
  begin
    Result := TExpr.Create;
    try
      Result.Kind := ekNot;
      Result.Left := ParseOr;
      Expect(')');
    except
      Result.Free;
      raise;
    end;
    Exit;
  end;
  if SameText(Name, 'contains') then
    Kind := ekContains
  else if SameText(Name, 'starts-with') then
    Kind := ekStartsWith
  else if SameText(Name, 'ends-with') then
    Kind := ekEndsWith
  else
  begin
    P := Save;
    Fail(Format('unknown function %s(); use contains(), starts-with(), ends-with() or not()', [Name]));
    Kind := ekHas;
  end;
  Result := TExpr.Create;
  try
    Result.Kind := Kind;
    Result.Prop := PropName;
    Expect(',');
    Result.Value := Literal;
    Expect(')');
  except
    Result.Free;
    raise;
  end;
end;

function TPathParser.ParsePred: TPred;
var
  Start: Integer;
begin
  Result := TPred.Create;
  try
    SkipSpaces;
    if CharInSet(Peek, ['0'..'9']) then
    begin
      Start := P;
      while CharInSet(Peek, ['0'..'9']) do
        Inc(P);
      Result.Kind := pkIndex;
      Result.Index := StrToInt(Copy(S, Start, P - Start));
      if Result.Index < 1 then
        Fail('positions count from 1');
    end
    else if LookingAt('last()') then
    begin
      Inc(P, Length('last()'));
      Result.Kind := pkLast;
    end
    else
    begin
      Result.Kind := pkExpr;
      Result.Expr := ParseOr;
    end;
    Expect(']');
  except
    Result.Free;
    raise;
  end;
end;

function TPathParser.ParseStep: TStep;
var
  Start: Integer;
begin
  Result := TStep.Create;
  try
    if LookingAt('..') then
    begin
      Inc(P, 2);
      Result.Kind := skParent;
    end
    else if (Peek = '.') and ((P = Length(S)) or CharInSet(S[P + 1], ['/', '['])) then
    begin
      Inc(P);
      Result.Kind := skSelf;
    end
    else
    begin
      Start := P;
      while not AtEnd and not CharInSet(S[P], ['/', '[']) do
        Inc(P);
      Result.Test := Trim(Copy(S, Start, P - Start));
      if Result.Test = '' then
        Fail('a name or class expected');
    end;
    while Peek = '[' do
    begin
      Inc(P);
      Result.Preds.Add(ParsePred);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function TPathParser.Parse(const Path: string): TParsedPath;
var
  Descendants: Boolean;
  Step: TStep;
begin
  S := Trim(Path);
  P := 1;
  if S = '' then
    raise EPathError.Create('The path is empty.');
  Result := TParsedPath.Create;
  try
    Result.Absolute := Peek = '/';
    while not AtEnd do
    begin
      Descendants := False;
      if LookingAt('//') then
      begin
        Inc(P, 2);
        Descendants := True;
      end
      else if Peek = '/' then
        Inc(P)
      else if Result.Steps.Count > 0 then
        Fail('"/" expected');
      Step := ParseStep;
      Step.Descendants := Descendants;
      Result.Steps.Add(Step);
    end;
  except
    Result.Free;
    raise;
  end;
end;

{ Properties }

// The class name that steps test: an adapter's element has the class it names
function ClassNameOf(Obj: TObject): string;
begin
  if IsElement(Obj) then
    Result := TVirtualElement(Obj).ElementClass
  else
    Result := Obj.ClassName;
end;

// The object whose properties predicates read: an element's object
function PropObjectOf(Obj: TObject): TObject;
begin
  if IsElement(Obj) then
    Result := TVirtualElement(Obj).Source
  else
    Result := Obj;
end;

// The value of Obj's property Prop as reports show it; False if it has none
// or it can't be read
function PropText(Obj: TObject; const Prop: string; out Value: string): Boolean;
var
  Info: PPropInfo;
  Ref: TObject;
begin
  Result := True;
  // An element's own values (Text, its adapter's "properties") first
  if IsElement(Obj) and TVirtualElement(Obj).TryGetProp(Prop, Value) then
    Exit;
  Obj := PropObjectOf(Obj);
  if Obj = nil then
    Exit(False);
  try
    if (Pos('.', Prop) = 0) and (Pos('[', Prop) = 0) then
    begin
      Info := GetPropInfo(Obj, Prop);
      if Info <> nil then
        case Info.PropType^.Kind of
          tkString, tkLString, tkUString, tkWString:
            begin
              Value := GetStrProp(Obj, Info);
              Exit;
            end;
          tkInteger:
            begin
              Value := IntToStr(GetOrdProp(Obj, Info));
              Exit;
            end;
          tkInt64:
            begin
              Value := IntToStr(GetInt64Prop(Obj, Info));
              Exit;
            end;
          tkEnumeration:
            begin
              Value := GetEnumProp(Obj, Info);
              Exit;
            end;
          tkClass:
            begin
              Ref := GetObjectProp(Obj, Info);
              if Ref = nil then
              begin
                Value := '';
                Exit;
              end;
              if IsKindOf(Ref, TComponent) then
              begin
                Value := TComponent(Ref).Name;
                Exit;
              end;
            end;
        end;
    end;
    Value := MemberText(FindMember(Obj, Prop));
  except
    // Also exceptions of the target's getters
    Result := False;
  end;
end;

function NameOf(Obj: TObject): string;
begin
  if IsElement(Obj) then
    Result := TVirtualElement(Obj).ElementName
  else if IsKindOf(Obj, TComponent) then
    Result := TComponent(Obj).Name
  else
    Result := '';
end;

// FireMonkey's style objects are known by StyleName
function StyleNameOf(Obj: TObject): string;
var
  Info: PPropInfo;
begin
  Result := '';
  if IsElement(Obj) then
    Exit;
  Info := GetPropInfo(Obj, 'StyleName');
  if (Info <> nil) and (Info.PropType^.Kind in [tkString, tkLString, tkUString, tkWString]) then
  try
    Result := GetStrProp(Obj, Info);
  except
    Result := '';
  end;
end;

{ Evaluation }

type
  TPathEngine = class
  private
    FTree: TPathTree;
    FRoot: TObject; // stands for the root, whose children are the forms
    FScope: TObject;
    FChildren: TDictionary<TObject, TArray<TObject>>;
    FNames: TDictionary<TObject, string>;
    FStyleNames: TDictionary<TObject, string>;
    function ParentOf(Node: TObject): TObject;
    function Matches(Node: TObject; const Test: string): Boolean;
    function ExprTrue(Node: TObject; Expr: TExpr): Boolean;
    procedure ApplyChildStep(Node: TObject; Step: TStep; Result: TList<TObject>; Seen: TDictionary<TObject, Boolean>);
    procedure Walk(Node: TObject; Step: TStep; Result: TList<TObject>; Seen: TDictionary<TObject, Boolean>);
  public
    constructor Create(const Tree: TPathTree);
    destructor Destroy; override;
    function ChildrenOf(Node: TObject): TArray<TObject>;
    function NameOfNode(Node: TObject): string;
    function Find(Path: TParsedPath; Scope: TObject): TArray<TObject>; overload;
    function Find(const Path: string; Scope: TObject): TArray<TObject>; overload;
    property Root: TObject read FRoot;
  end;

constructor TPathEngine.Create(const Tree: TPathTree);
begin
  inherited Create;
  FTree := Tree;
  FRoot := TObject.Create;
  FChildren := TDictionary<TObject, TArray<TObject>>.Create;
  FNames := TDictionary<TObject, string>.Create;
  FStyleNames := TDictionary<TObject, string>.Create;
end;

destructor TPathEngine.Destroy;
begin
  FStyleNames.Free;
  FNames.Free;
  FChildren.Free;
  FRoot.Free;
  inherited;
end;

function TPathEngine.ChildrenOf(Node: TObject): TArray<TObject>;
var
  Form: TObject;
begin
  if Node = FRoot then
  begin
    if FScope <> nil then
      Exit(TArray<TObject>.Create(FScope));
    if not FChildren.TryGetValue(Node, Result) then
    begin
      Result := nil;
      // Forms parented in other forms are reached through their parents
      for Form in FTree.Forms() do
        if FTree.Parent(Form) = nil then
          Result := Result + [Form];
      FChildren.Add(Node, Result);
    end;
    Exit;
  end;
  if not FChildren.TryGetValue(Node, Result) then
  begin
    try
      Result := FTree.Children(Node);
    except
      Result := nil;
    end;
    FChildren.Add(Node, Result);
  end;
end;

function TPathEngine.ParentOf(Node: TObject): TObject;
begin
  if Node = FRoot then
    Exit(nil);
  if Node = FScope then
    Exit(FRoot);
  Result := FTree.Parent(Node);
  if Result = nil then
    Result := FRoot;
end;

function TPathEngine.NameOfNode(Node: TObject): string;
begin
  if not FNames.TryGetValue(Node, Result) then
  begin
    Result := NameOf(Node);
    FNames.Add(Node, Result);
  end;
end;

function TPathEngine.Matches(Node: TObject; const Test: string): Boolean;
var
  StyleName: string;
begin
  if Test = '*' then
    Exit(True);
  if MatchesWild(Test, NameOfNode(Node)) or MatchesWild(Test, ClassNameOf(Node)) then
    Exit(True);
  if not FStyleNames.TryGetValue(Node, StyleName) then
  begin
    StyleName := StyleNameOf(Node);
    FStyleNames.Add(Node, StyleName);
  end;
  Result := (StyleName <> '') and MatchesWild(Test, StyleName);
end;

function TPathEngine.ExprTrue(Node: TObject; Expr: TExpr): Boolean;
var
  Value: string;
begin
  case Expr.Kind of
    ekOr: Result := ExprTrue(Node, Expr.Left) or ExprTrue(Node, Expr.Right);
    ekAnd: Result := ExprTrue(Node, Expr.Left) and ExprTrue(Node, Expr.Right);
    ekNot: Result := not ExprTrue(Node, Expr.Left);
  else
    if not PropText(Node, Expr.Prop, Value) then
      Exit(Expr.Kind = ekNotEquals);
    case Expr.Kind of
      ekHas: Result := Value <> '';
      ekEquals: Result := SameText(Value, Expr.Value);
      ekNotEquals: Result := not SameText(Value, Expr.Value);
      ekContains: Result := Pos(AnsiLowerCase(Expr.Value), AnsiLowerCase(Value)) > 0;
      ekStartsWith: Result := AnsiLowerCase(Value).StartsWith(AnsiLowerCase(Expr.Value));
      ekEndsWith: Result := AnsiLowerCase(Value).EndsWith(AnsiLowerCase(Expr.Value));
    else
      Result := False;
    end;
  end;
end;

// The step from Node, as from Node's children
procedure TPathEngine.ApplyChildStep(Node: TObject; Step: TStep; Result: TList<TObject>;
  Seen: TDictionary<TObject, Boolean>);
var
  Candidates, Kept: TList<TObject>;
  Child: TObject;
  Pred: TPred;
begin
  Candidates := TList<TObject>.Create;
  Kept := TList<TObject>.Create;
  try
    case Step.Kind of
      skSelf: Candidates.Add(Node);
      skParent:
        begin
          Child := ParentOf(Node);
          if Child <> nil then
            Candidates.Add(Child);
        end;
    else
      for Child in ChildrenOf(Node) do
        if (Child <> nil) and Matches(Child, Step.Test) then
          Candidates.Add(Child);
    end;
    for Pred in Step.Preds do
    begin
      Kept.Clear;
      case Pred.Kind of
        pkIndex:
          if Pred.Index <= Candidates.Count then
            Kept.Add(Candidates[Pred.Index - 1]);
        pkLast:
          if Candidates.Count > 0 then
            Kept.Add(Candidates.Last);
        pkExpr:
          for Child in Candidates do
            if ExprTrue(Child, Pred.Expr) then
              Kept.Add(Child);
      end;
      Candidates.Clear;
      Candidates.AddRange(Kept);
    end;
    for Child in Candidates do
      if not Seen.ContainsKey(Child) then
      begin
        Seen.Add(Child, True);
        Result.Add(Child);
      end;
  finally
    Kept.Free;
    Candidates.Free;
  end;
end;

// "//": the step from Node and from each of its descendants
procedure TPathEngine.Walk(Node: TObject; Step: TStep; Result: TList<TObject>; Seen: TDictionary<TObject, Boolean>);
var
  Child: TObject;
begin
  ApplyChildStep(Node, Step, Result, Seen);
  for Child in ChildrenOf(Node) do
    if Child <> nil then
      Walk(Child, Step, Result, Seen);
end;

function TPathEngine.Find(Path: TParsedPath; Scope: TObject): TArray<TObject>;
var
  Context, Next: TList<TObject>;
  Seen: TDictionary<TObject, Boolean>;
  Step: TStep;
  Node: TObject;
begin
  if Scope <> FScope then
  begin
    FChildren.Remove(FRoot);
    FScope := Scope;
  end;
  Context := TList<TObject>.Create;
  Next := TList<TObject>.Create;
  Seen := TDictionary<TObject, Boolean>.Create;
  try
    if Path.Absolute or (Scope = nil) then
      Context.Add(FRoot)
    else
      Context.Add(Scope);
    for Step in Path.Steps do
    begin
      Next.Clear;
      Seen.Clear;
      for Node in Context do
        if Step.Descendants then
          Walk(Node, Step, Next, Seen)
        else
          ApplyChildStep(Node, Step, Next, Seen);
      Context.Clear;
      Context.AddRange(Next);
      if Context.Count = 0 then
        Break;
    end;
    // The root itself isn't a control
    Context.Remove(FRoot);
    Result := Context.ToArray;
  finally
    Seen.Free;
    Next.Free;
    Context.Free;
  end;
end;

function TPathEngine.Find(const Path: string; Scope: TObject): TArray<TObject>;
var
  Parser: TPathParser;
  Parsed: TParsedPath;
begin
  Parsed := Parser.Parse(Path);
  try
    Result := Find(Parsed, Scope);
  finally
    Parsed.Free;
  end;
end;

function FindByPath(const Tree: TPathTree; const Path: string; Scope: TObject): TArray<TObject>;
var
  Engine: TPathEngine;
begin
  Engine := TPathEngine.Create(Tree);
  try
    Result := Engine.Find(Path, Scope);
  finally
    Engine.Free;
  end;
end;

function NotFoundReport(const Path: string): string;
var
  Obj: TJSONObject;
begin
  Obj := TJSONObject.Create;
  try
    AddBool(Obj, 'ok', False);
    AddStr(Obj, 'error', Format('No control matches the path "%s".', [Path]));
    AddBool(Obj, 'notFound', True);
    Result := Obj.ToJSON;
  finally
    Obj.Free;
  end;
end;

function ResolveRequestPath(const Tree: TPathTree; Request: TJSONObject; var Ctrl: TObject;
  out Matches: Integer; out Error: string): Boolean;
var
  Path: string;
  Found: TArray<TObject>;
begin
  Matches := 0;
  Error := '';
  Path := Request.GetValue<string>('path', '');
  if Path = '' then
    Exit(True);
  try
    Found := FindByPath(Tree, Path, Ctrl);
  except
    on E: EPathError do
    begin
      Error := ErrorReport(E.Message);
      Exit(False);
    end;
  end;
  if Found = nil then
  begin
    Error := NotFoundReport(Path);
    Exit(False);
  end;
  Ctrl := Found[0];
  Matches := Length(Found);
  Result := True;
end;

{ Paths of a control }

type
  TPathMaker = class
  private
    FEngine: TPathEngine;
    FCtrl: TObject;
    FChain: TArray<TObject>; // the form ... FCtrl
    FPaths: TJSONArray;
    FAdded: TList<string>;
    function Usable(const Name: string): Boolean;
    function Step(Node: TObject; const Test: string): string;
    function NameStep(Node: TObject): string;
    function ClassStep(Node: TObject): string;
    function FormStep: string;
    function Selects(const Path: string): Boolean;
    function Add(const Kind, Path: string): Boolean;
    function NamedAnchors: TArray<Integer>;
    function ClassStepsBelow(Index: Integer): string;
    procedure AddByName;
    procedure AddByNames;
    procedure AddByClasses;
    function AddByProperty(const Kind: string; const Props: array of string): Boolean;
    procedure AddByElementProperties;
  public
    constructor Create(const Tree: TPathTree; Ctrl: TObject; Paths: TJSONArray);
    destructor Destroy; override;
    procedure Make;
  end;

function Quoted(const S: string): string;
begin
  if Pos('''', S) = 0 then
    Result := '''' + S + ''''
  else if Pos('"', S) = 0 then
    Result := '"' + S + '"'
  else
    Result := '''' + StringReplace(S, '''', '''''', [rfReplaceAll]) + '''';
end;

constructor TPathMaker.Create(const Tree: TPathTree; Ctrl: TObject; Paths: TJSONArray);
var
  Node: TObject;
begin
  inherited Create;
  FEngine := TPathEngine.Create(Tree);
  FCtrl := Ctrl;
  FPaths := Paths;
  FAdded := TList<string>.Create;
  Node := Ctrl;
  while Node <> nil do
  begin
    FChain := [Node] + FChain;
    Node := Tree.Parent(Node);
  end;
end;

destructor TPathMaker.Destroy;
begin
  FAdded.Free;
  FEngine.Free;
  inherited;
end;

// A name that a step can use as it is
function TPathMaker.Usable(const Name: string): Boolean;
var
  C: Char;
begin
  Result := Name <> '';
  for C in Name do
    if not IsIdentChar(C) or (C = '-') then
      Exit(False);
end;

// Test, with a position if more of Node's siblings match it
function TPathMaker.Step(Node: TObject; const Test: string): string;
var
  Parent, Sibling: TObject;
  Count, Index: Integer;
begin
  Parent := FEngine.ParentOf(Node);
  Count := 0;
  Index := 0;
  if Parent <> nil then
    for Sibling in FEngine.ChildrenOf(Parent) do
      if (Sibling <> nil) and FEngine.Matches(Sibling, Test) then
      begin
        Inc(Count);
        if Sibling = Node then
          Index := Count;
      end;
  Result := Test;
  if (Count > 1) and (Index > 0) then
    Result := Result + Format('[%d]', [Index]);
end;

// By Name, else by StyleName (FireMonkey's style objects), else by class
function TPathMaker.NameStep(Node: TObject): string;
var
  StyleName: string;
begin
  if Usable(FEngine.NameOfNode(Node)) then
    Exit(Step(Node, FEngine.NameOfNode(Node)));
  StyleName := StyleNameOf(Node);
  if Usable(StyleName) then
    Result := Step(Node, StyleName)
  else
    Result := ClassStep(Node);
end;

function TPathMaker.ClassStep(Node: TObject): string;
begin
  Result := Step(Node, ClassNameOf(Node));
end;

function TPathMaker.FormStep: string;
begin
  Result := '/' + NameStep(FChain[0]);
end;

function TPathMaker.Selects(const Path: string): Boolean;
var
  Found: TArray<TObject>;
begin
  try
    Found := FEngine.Find(Path, nil);
  except
    Exit(False);
  end;
  Result := (Length(Found) = 1) and (Found[0] = FCtrl);
end;

function TPathMaker.Add(const Kind, Path: string): Boolean;
var
  Item: TJSONObject;
begin
  Result := Selects(Path);
  if not Result or FAdded.Contains(Path) then
    Exit;
  FAdded.Add(Path);
  Item := TJSONObject.Create;
  AddStr(Item, 'kind', Kind);
  AddStr(Item, 'path', Path);
  FPaths.AddElement(Item);
end;

// The indexes in FChain of the named controls between the form and FCtrl,
// nearest first
function TPathMaker.NamedAnchors: TArray<Integer>;
var
  I: Integer;
begin
  Result := nil;
  for I := High(FChain) - 1 downto 1 do
    if Usable(FEngine.NameOfNode(FChain[I])) then
      Result := Result + [I];
end;

// "/TPanel/TLabel[2]": the steps by class from FChain[Index] down to FCtrl
function TPathMaker.ClassStepsBelow(Index: Integer): string;
var
  I: Integer;
begin
  Result := '';
  for I := Index + 1 to High(FChain) do
    Result := Result + '/' + ClassStep(FChain[I]);
end;

// /frmMain//btnOk, or /frmMain//fraAddress//edtCity if btnOk isn't unique;
// an unnamed control under its nearest named parent: /frmMain//pnlTop/TLabel[2]
procedure TPathMaker.AddByName;
var
  Name, Anchors: string;
  Index: Integer;
begin
  if Length(FChain) = 1 then
  begin
    Add('name', FormStep);
    Exit;
  end;
  Name := FEngine.NameOfNode(FCtrl);
  if Usable(Name) then
  begin
    if Add('name', FormStep + '//' + Name) then
      Exit;
    Anchors := '';
    for Index in NamedAnchors do
    begin
      Anchors := '//' + FEngine.NameOfNode(FChain[Index]) + Anchors;
      if Add('name', FormStep + Anchors + '//' + Name) then
        Exit;
    end;
  end
  else
    for Index in NamedAnchors do
      if Add('name', FormStep + '//' + FEngine.NameOfNode(FChain[Index]) + ClassStepsBelow(Index)) then
        Exit;
end;

// /frmMain/pnlBottom/btnOk
procedure TPathMaker.AddByNames;
var
  Node: TObject;
  Path: string;
begin
  Path := '';
  for Node in FChain do
    Path := Path + '/' + NameStep(Node);
  Add('names', Path);
end;

// /TfrmMain/TPanel[2]/TButton
procedure TPathMaker.AddByClasses;
var
  Node: TObject;
  Path: string;
begin
  Path := '';
  for Node in FChain do
    Path := Path + '/' + ClassStep(Node);
  Add('classes', Path);
end;

// /frmMain//TButton[@Caption='OK'], by the first of Props that tells FCtrl
// apart, under the form or a named parent
function TPathMaker.AddByProperty(const Kind: string; const Props: array of string): Boolean;

  // Published, or an element's own value
  function HasProp(const Prop: string): Boolean;
  var
    Value: string;
  begin
    if IsElement(FCtrl) and TVirtualElement(FCtrl).TryGetProp(Prop, Value) then
      Exit(True);
    Result := (PropObjectOf(FCtrl) <> nil) and (GetPropInfo(PropObjectOf(FCtrl), Prop) <> nil);
  end;

var
  Prop, Value, Pred: string;
  Ordered: TArray<string>;
  Index: Integer;
begin
  // Published properties first: an edit's Text rather than its Caption
  Ordered := nil;
  for Prop in Props do
    if HasProp(Prop) then
      Ordered := Ordered + [Prop];
  for Prop in Props do
    if not HasProp(Prop) then
      Ordered := Ordered + [Prop];
  for Prop in Ordered do
  begin
    if not PropText(FCtrl, Prop, Value) or (Value = '') or (Length(Value) > 100) or
      (Value.IndexOfAny([#13, #10]) >= 0) then
      Continue;
    if SameText(Prop, 'Tag') or SameText(Prop, 'HelpContext') then
      if Value = '0' then
        Continue;
    Pred := Format('%s[@%s=%s]', [ClassNameOf(FCtrl), Prop, Quoted(Value)]);
    if Length(FChain) = 1 then
    begin
      if Add(Kind, '/' + Pred) then
        Exit(True);
      Continue;
    end;
    if Add(Kind, FormStep + '//' + Pred) then
      Exit(True);
    for Index in NamedAnchors do
      if Add(Kind, FormStep + '//' + FEngine.NameOfNode(FChain[Index]) + '//' + Pred) then
        Exit(True);
  end;
  Result := False;
end;

// //TcxGridCell[@Row='3' and @Column='Company']: by all the values of an
// adapter's element (a cell's row and column), under the form or a named
// parent
procedure TPathMaker.AddByElementProperties;
var
  E: TVirtualElement;
  P: TPair<string, string>;
  Pred: string;
  Index: Integer;
begin
  if not IsElement(FCtrl) then
    Exit;
  E := TVirtualElement(FCtrl);
  Pred := '';
  for P in E.Props do
  begin
    // The rule's "identity", if it names some: values that change (Focused)
    // make poor paths
    if (Length(E.Rule.Identity) > 0) and (IndexText(P.Key, E.Rule.Identity) < 0) then
      Continue;
    if (P.Value = '') or (Length(P.Value) > 100) or (P.Value.IndexOfAny([#13, #10]) >= 0) or
      not Usable(P.Key) then
      Continue;
    if Pred <> '' then
      Pred := Pred + ' and ';
    Pred := Pred + Format('@%s=%s', [P.Key, Quoted(P.Value)]);
  end;
  if Pred = '' then
    Exit;
  Pred := Format('%s[%s]', [ClassNameOf(FCtrl), Pred]);
  if Add('element', FormStep + '//' + Pred) then
    Exit;
  for Index in NamedAnchors do
    if Add('element', FormStep + '//' + FEngine.NameOfNode(FChain[Index]) + '//' + Pred) then
      Exit;
end;

procedure TPathMaker.Make;
begin
  AddByName;
  AddByNames;
  AddByClasses;
  AddByElementProperties;
  AddByProperty('text', ['Text', 'Caption']);
  AddByProperty('property', ['Action', 'Hint', 'HelpKeyword', 'Tag', 'HelpContext', 'StyleLookup']);
end;

function ControlPathsJson(const Tree: TPathTree; Ctrl: TObject): TJSONArray;
var
  Maker: TPathMaker;
begin
  Result := TJSONArray.Create;
  try
    Maker := TPathMaker.Create(Tree, Ctrl, Result);
    try
      Maker.Make;
    finally
      Maker.Free;
    end;
  except
    // Paths are a convenience: never at the cost of the report
  end;
end;

end.
