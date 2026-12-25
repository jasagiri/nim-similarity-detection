## External tests of the lexer (ADR-SIM-0001 LEX-*).

import std/[unittest, options, strutils]
import propcheck
import nim_similarity_detection/lexer

proc texts(source: string; lang: Language): seq[string] =
  for t in lex(source, lang): result.add t.text

proc kinds(source: string; lang: Language): seq[TokenKind] =
  for t in lex(source, lang): result.add t.kind

proc failure(source: string; lang: Language): ref LexError =
  try:
    discard lex(source, lang, "probe.src")
  except LexError as e:
    return e
  nil

suite "which files are read, as what":
  # SPEC: LEX-01
  test "Given each supported extension, When asked for its language, Then it is the one the ADR names":
    check languageOf("a/b.nim") == some(langNim)
    check languageOf("config.nims") == some(langNim)
    check languageOf("x.gleam") == some(langGleam)
    for ext in [".js", ".mjs", ".ts", ".tsx"]:
      check languageOf("x" & ext) == some(langJs)

  # SPEC: LEX-01
  test "Given an extension that is not supported, When asked for its language, Then there is none":
    check languageOf("README.md").isNone
    check languageOf("Makefile").isNone
    check languageOf("x.nimble").isNone
    check languageOf("x.cjs").isNone

suite "what a token is":
  # SPEC: LEX-02
  test "Given code with comments and blank space, When lexed, Then only the code is tokens, each with kind, text and lines":
    let toks = lex("let x = 12 # note\n\n  proc", langNim)
    check toks.len == 5
    check toks[0] == Token(kind: tkKeyword, text: "let", line: 1, endLine: 1)
    check toks[1] == Token(kind: tkIdent, text: "x", line: 1, endLine: 1)
    check toks[2] == Token(kind: tkOperator, text: "=", line: 1, endLine: 1)
    check toks[3] == Token(kind: tkNumber, text: "12", line: 1, endLine: 1)
    check toks[4] == Token(kind: tkKeyword, text: "proc", line: 3, endLine: 3)

  # SPEC: LEX-02
  test "Given indentation in Nim, When lexed, Then it makes no token":
    check texts("if a:\n    b\n  c", langNim) == @["if", "a", ":", "b", "c"]

suite "Nim":
  # SPEC: LEX-03
  test "Given line, doc and nested block comments, When lexed, Then nothing inside them is a token":
    let src = "let x = 1 # echo \"hi\"\n#[ a #[ inner ]# still comment ]# let y = 2\n## doc proc\n##[ doc\n]## z"
    check texts(src, langNim) == @["let", "x", "=", "1", "let", "y", "=", "2", "z"]

  # SPEC: LEX-04
  test "Given strings that hold comment and code lookalikes, When lexed, Then each is one string token":
    let toks = lex("let s = \"a # b \\\" c\" + \"\"\"x \"y\" # z\"\"\" & r\"C:\\dir\\\" & re\"a\"\"b\"", langNim)
    var strings: seq[string]
    for t in toks:
      if t.kind == tkString: strings.add t.text
    check strings == @["\"a # b \\\" c\"", "\"\"\"x \"y\" # z\"\"\"", "r\"C:\\dir\\\"", "re\"a\"\"b\""]

  # SPEC: LEX-04
  test "Given a triple-quoted string that ends in quotes, When lexed, Then the quotes that follow the closing three are part of it":
    check texts("x = \"\"\"abc\"\"\"\" + 1", langNim) == @["x", "=", "\"\"\"abc\"\"\"\"", "+", "1"]

  # SPEC: LEX-04
  test "Given character literals, When lexed, Then a closed one is a string token and a stray quote is an operator":
    check texts("'#' '\\'' 'x' '", langNim) == @["'#'", "'\\''", "'x'", "'"]
    check kinds("'#' '", langNim) == @[tkString, tkOperator]

  # SPEC: LEX-11
  test "Given numbers in Nim, When lexed, Then a range is number, operator, number":
    check texts("1..5 0x1F 1_000 1e-5 1'u8 2.5", langNim) == @["1", "..", "5", "0x1F", "1_000", "1e-5", "1'u8", "2.5"]

  # SPEC: LEX-12
  test "Given a keyword and a word that merely contains one, When lexed, Then only the keyword is a keyword":
    check kinds("proc procedure", langNim) == @[tkKeyword, tkIdent]
    check kinds("div mod and or not in", langNim) == @[tkKeyword, tkKeyword, tkKeyword, tkKeyword, tkKeyword, tkKeyword]

suite "Gleam":
  # SPEC: LEX-05
  test "Given //, /// and //// comments, When lexed, Then none of them is a token":
    check texts("// a\n/// doc let\n//// mod\nlet a = 1", langGleam) == @["let", "a", "=", "1"]

  # SPEC: LEX-06
  test "Given a string with an escape and a line break, When lexed, Then it is one token ending on its last line":
    let toks = lex("let s = \"a \\\" // b\nc\"\nlet t", langGleam)
    check toks[3] == Token(kind: tkString, text: "\"a \\\" // b\nc\"", line: 1, endLine: 2)
    check toks[4].line == 3

  # SPEC: LEX-06
  test "Given bit arrays and the multi-character operators, When lexed, Then each is a single operator":
    check texts("<<1, 2>> |> f <> g -> h <- i", langGleam) ==
      @["<<", "1", ",", "2", ">>", "|>", "f", "<>", "g", "->", "h", "<-", "i"]

  # SPEC: LEX-06
  test "Given Int and Float operators, When lexed, Then + and +. are different tokens":
    check texts("a + b +. c <= d <=. e", langGleam) == @["a", "+", "b", "+.", "c", "<=", "d", "<=.", "e"]

  # SPEC: LEX-11
  test "Given Gleam numbers, When lexed, Then floats, separators and bases are one token":
    check texts("1_000 3.14 1.5e-3 0xFF 0b101", langGleam) == @["1_000", "3.14", "1.5e-3", "0xFF", "0b101"]

  # SPEC: LEX-12
  test "Given Gleam constructors and keywords, When lexed, Then True is an identifier and case is a keyword":
    check kinds("case True", langGleam) == @[tkKeyword, tkIdent]

suite "JavaScript and TypeScript":
  # SPEC: LEX-07
  test "Given line and block comments and a shebang, When lexed, Then none is a token":
    check texts("#!/usr/bin/env node\nlet a = 1 // x\n/* b\n c */ let d", langJs) == @["let", "a", "=", "1", "let", "d"]

  # SPEC: LEX-08
  test "Given quoted strings with comment lookalikes, When lexed, Then each is one string token":
    check texts("a = 'x // y' + \"p /* q */\" + 'it\\'s'", langJs) == @["a", "=", "'x // y'", "+", "\"p /* q */\"", "+", "'it\\'s'"]

  # SPEC: LEX-08
  test "Given nested template literals, When lexed, Then the code inside ${ } is tokens and the text around it is strings":
    let toks = lex("`a${ `b${c}d` + e }f` + g", langJs)
    var pairs: seq[string]
    for t in toks: pairs.add ($t.kind & ":" & t.text)
    check pairs == @["tkString:`a${", "tkString:`b${", "tkIdent:c", "tkString:}d`", "tkOperator:+", "tkIdent:e",
                     "tkString:}f`", "tkOperator:+", "tkIdent:g"]

  # SPEC: LEX-08
  test "Given braces inside a template substitution, When lexed, Then the substitution ends at its own closing brace":
    check texts("`${ {a: 1}.a }!` x", langJs) == @["`${", "{", "a", ":", "1", "}", ".", "a", "}!`", "x"]

  # SPEC: LEX-09
  test "Given a regular expression literal, When lexed, Then it is one string token with its flags":
    check texts("x = /ab+\\/c[/]d/gi.test(y)", langJs) == @["x", "=", "/ab+\\/c[/]d/gi", ".", "test", "(", "y", ")"]

  # SPEC: LEX-09
  test "Given a slash after a value, When lexed, Then it is a division":
    check texts("a / b / c", langJs) == @["a", "/", "b", "/", "c"]
    check texts("(a) / 2 / 3", langJs) == @["(", "a", ")", "/", "2", "/", "3"]
    check texts("a++ / 2 / 3", langJs) == @["a", "++", "/", "2", "/", "3"]
    check texts("this / 2 / 3", langJs) == @["this", "/", "2", "/", "3"]

  # SPEC: LEX-09
  test "Given a slash after return, When lexed, Then it starts a regular expression":
    check texts("return /x/", langJs) == @["return", "/x/"]

  # SPEC: LEX-09
  test "Given a slash that could start a regular expression but does not close on the line, When lexed, Then it is a division operator":
    check texts("= / 2\nx /", langJs) == @["=", "/", "2", "x", "/"]

  # SPEC: LEX-09
  test "Given a regular expression right after a closing parenthesis, When lexed, Then it is read as a division (the known miss)":
    check texts("if (x) /a/.test(y)", langJs)[4 .. 5] == @["/", "a"]

  # SPEC: LEX-10
  test "Given JSX text with an apostrophe, When lexed, Then it fails on that line (JSX text is not read, LEX-09)":
    let e = failure("const a = <p>\n  don't stop\n</p>;", langJs)
    check e != nil
    if e != nil: check e.line == 2

  # SPEC: LEX-11
  test "Given JavaScript numbers, When lexed, Then bigint, floats and a leading dot are one token":
    check texts("10n 1.5e+3 .5 0xFFn a.b", langJs) == @["10n", "1.5e+3", ".5", "0xFFn", "a", ".", "b"]

  # SPEC: LEX-12
  test "Given contextual TypeScript words, When lexed, Then they are identifiers":
    check kinds("type readonly function", langJs) == @[tkIdent, tkIdent, tkKeyword]

suite "what cannot be lexed":
  # SPEC: LEX-10
  test "Given an unterminated string in each language, When lexed, Then it fails with the file and the line it opened on":
    for (src, lang) in [("let a = 1\nlet s = \"abc\nlet b = 2", langNim),
                        ("let a = 1\nlet s = \"abc\nlet b = 2", langGleam),
                        ("let a = 1;\nlet s = 'abc\nlet b = 2;", langJs)]:
      let e = failure(src, lang)
      check e != nil
      if e != nil:
        check e.path == "probe.src"
        check e.line == 2
        check "probe.src:2" in e.msg

  # SPEC: LEX-10
  test "Given an unterminated comment or triple-quoted string, When lexed, Then it fails on the line it opened":
    check failure("x\n#[ never closed\n", langNim).line == 2
    check failure("x\n\"\"\" never closed\n", langNim).line == 2
    check failure("x\ny /* never closed\n", langJs).line == 2

  # SPEC: LEX-10
  test "Given an unterminated template literal or substitution, When lexed, Then it fails on the line the template opened":
    check failure("x\n`never closed\n", langJs).line == 2
    check failure("x\n`a${ b\n", langJs).line == 2
    check failure("x\n`a${ `b", langJs).line == 2

  # SPEC: LEX-10
  test "Given Gleam text that is closed only by a quote on a later line, When lexed, Then it is fine":
    check texts("\"a\nb\"", langGleam) == @["\"a\nb\""]

suite "positions":
  # SPEC: LEX-02
  test "Given tokens on several lines, When lexed, Then each token carries its own line":
    let toks = lex("a\n\n  b c\nd", langJs)
    var lines: seq[int]
    for t in toks: lines.add t.line
    check lines == @[1, 3, 3, 4]

  # SPEC: LEX-13
  test "Given any text made of the characters that matter to the lexer, When lexed, Then it returns tokens or fails cleanly, with lines in range":
    let alphabet = "ab1 \n\t\"'`#[]{}$/*\\.<>|-+=_:,;(r"
    for lang in [langNim, langGleam, langJs]:
      let outcome = check(stringOf(alphabet, 0, 40), proc(src: string): bool =
        let lineCount = src.count('\n') + 1
        try:
          for t in lex(src, lang, "p"):
            if t.line < 1 or t.endLine > lineCount or t.line > t.endLine or t.text.len == 0: return false
          true
        except LexError as e:
          e.line >= 1 and e.line <= lineCount and e.path == "p",
        CheckConfig(runs: 3000, seed: 20261012, maxShrinks: 2000))
      check outcome.passed
      if not outcome.passed: echo describe(outcome)
