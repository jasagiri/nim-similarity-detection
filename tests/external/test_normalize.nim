## External tests of normalization (ADR-SIM-0001 NRM-*).

import std/unittest
import nim_similarity_detection/[lexer, normalize]

proc symbols(source: string; lang: Language; mode: Mode; interner: var Interner): seq[int32] =
  normalize(lex(source, lang), lang, mode, interner)

proc same(a, b: string; lang: Language; mode: Mode): bool =
  var interner = newInterner()
  symbols(a, lang, mode, interner) == symbols(b, lang, mode, interner)

suite "exact":
  # SPEC: NRM-01
  test "Given two snippets that differ only in comments and spacing, When normalized exactly, Then they are equal":
    check same("let total = a + 1 # one", "let   total=a+1\n#[ two ]#", langNim, modeExact)

  # SPEC: NRM-01
  test "Given two snippets that differ in a name or a constant, When normalized exactly, Then they differ":
    check not same("let total = a + 1", "let sum = a + 1", langNim, modeExact)
    check not same("let total = a + 1", "let total = a + 2", langNim, modeExact)
    check not same("x = \"a\"", "x = \"b\"", langJs, modeExact)

  # SPEC: NRM-01
  test "Given Nim names that differ in case or underscores after the first letter, When normalized exactly, Then they are the same name":
    check same("fooBar", "foo_bar", langNim, modeExact)
    check not same("fooBar", "fOObar_X", langNim, modeExact)
    check not same("FooBar", "fooBar", langNim, modeExact)

  # SPEC: NRM-01
  test "Given names that differ in case in Gleam or JavaScript, When normalized exactly, Then they are different names":
    check not same("fooBar", "foobar", langJs, modeExact)
    check not same("foo_bar", "foobar", langGleam, modeExact)

suite "renamed":
  # SPEC: NRM-02
  test "Given snippets that differ in names and constants, When normalized as renamed, Then they are equal":
    check same("let total = a + 1", "let sum = b + 99", langNim, modeRenamed)
    check same("x = \"a\" + f(1)", "y = 'bb' + g(2.5)", langJs, modeRenamed)
    check same("pub fn f(a: Int) { a + 1 }", "pub fn g(b: Int) { b + 2 }", langGleam, modeRenamed)

  # SPEC: NRM-02
  test "Given a name used twice and two different names, When normalized as renamed, Then they are not told apart":
    check same("a + a", "a + b", langJs, modeRenamed)

  # SPEC: NRM-03
  test "Given snippets that differ in a keyword or an operator, When normalized as renamed, Then they differ":
    check not same("if a { b }", "while a { b }", langJs, modeRenamed)
    check not same("a + b", "a - b", langJs, modeRenamed)
    check not same("a + b", "a +. b", langGleam, modeRenamed)
    check not same("x = a and b", "x = a or b", langNim, modeRenamed)

suite "kinds":
  # SPEC: NRM-04
  test "Given a name, a string and a keyword with the same letters, When normalized exactly, Then none of them is the same symbol":
    var interner = newInterner()
    let a = symbols("x", langJs, modeExact, interner)
    let b = symbols("'x'", langJs, modeExact, interner)
    check a != b
    var other = newInterner()
    let c = symbols("in", langJs, modeExact, other)
    let d = symbols("\"in\"", langJs, modeExact, other)
    check c != d

  # SPEC: NRM-04
  test "Given an identifier, a number and a string, When normalized as renamed, Then the three symbols differ":
    var interner = newInterner()
    let s = symbols("a 1 'b'", langJs, modeRenamed, interner)
    check s.len == 3
    check s[0] != s[1] and s[1] != s[2] and s[0] != s[2]
