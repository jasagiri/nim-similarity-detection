## A lexer driven by a table per language (ADR-SIM-0001 LEX-*).
##
## It does not parse. It splits a file into tokens (identifier, keyword,
## number, string, operator), drops comments and blank space, and keeps for
## every token its text and the lines it spans. What differs between the
## languages (comments, strings, identifiers, numbers, keywords, operators)
## is in the tables and the branches below; the loop is shared.

import std/[options, os, sets, strutils]

type
  Language* = enum
    langNim = "nim", langGleam = "gleam", langJs = "javascript"

  TokenKind* = enum
    tkIdent, tkKeyword, tkNumber, tkString, tkOperator

  Token* = object
    kind*: TokenKind
    text*: string
    line*: int       ## line of the first character, from 1
    endLine*: int    ## line of the last character

  LexError* = object of CatchableError
    path*: string
    line*: int       ## the line the unterminated construct opened on
    reason*: string

let
  nimKeywords = toHashSet([
    "addr", "and", "as", "asm", "bind", "block", "break", "case", "cast", "concept", "const", "continue",
    "converter", "defer", "discard", "distinct", "div", "do", "elif", "else", "end", "enum", "except",
    "export", "finally", "for", "from", "func", "if", "import", "in", "include", "interface", "is",
    "isnot", "iterator", "let", "macro", "method", "mixin", "mod", "nil", "not", "notin", "object", "of",
    "or", "out", "proc", "ptr", "raise", "ref", "return", "shl", "shr", "static", "template", "try",
    "tuple", "type", "using", "var", "when", "while", "xor", "yield"])
  gleamKeywords = toHashSet([
    "as", "assert", "auto", "case", "const", "delegate", "derive", "echo", "else", "fn", "if",
    "implement", "import", "let", "macro", "opaque", "panic", "pub", "test", "todo", "type", "use"])
  jsKeywords = toHashSet([
    "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger", "default",
    "delete", "do", "else", "enum", "export", "extends", "false", "finally", "for", "function", "if",
    "implements", "import", "in", "instanceof", "interface", "let", "new", "null", "of", "package",
    "private", "protected", "public", "return", "static", "super", "switch", "this", "throw", "true",
    "try", "typeof", "var", "void", "while", "with", "yield"])
  # JavaScript keywords after which a `/` starts a regular expression (LEX-09).
  jsRegexKeywords = toHashSet([
    "return", "typeof", "instanceof", "in", "of", "new", "delete", "void", "throw", "case", "do", "else",
    "yield", "await"])

const
  nimOperatorChars = {'+', '-', '*', '/', '\\', '<', '>', '!', '?', '^', '.', '|', '=', '%', '&', '$', '@', '~', ':'}
  # Longest first: the first that matches wins.
  gleamOperators = ["<=.", ">=.", "|>", "<>", "->", "<-", "..", "<<", ">>", "==", "!=", "<=", ">=", "&&", "||",
                    "+.", "-.", "*.", "/.", "<.", ">."]
  jsOperators = [">>>=", "...", "===", "!==", "**=", "<<=", ">>=", ">>>", "&&=", "||=", "??=", "=>", "==", "!=",
                 "<=", ">=", "&&", "||", "??", "?.", "++", "--", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=",
                 "<<", ">>", "**"]

type Scanner = object
  src: string
  pos: int
  line: int
  lang: Language
  path: string
  tokens: seq[Token]
  templateDepth: seq[int]   ## JavaScript: open `${` substitutions, each with its brace depth
  templateLine: seq[int]    ## ...and the line its template opened on

proc languageOf*(path: string): Option[Language] {.raises: [].} =
  ## The language a file is read as, by its extension (LEX-01).
  case path.splitFile.ext
  of ".nim", ".nims": some(langNim)
  of ".gleam": some(langGleam)
  of ".js", ".mjs", ".ts", ".tsx": some(langJs)
  else: none(Language)

proc fail(sc: Scanner; line: int; reason: string) {.noreturn, raises: [LexError].} =
  var e = newException(LexError, sc.path & ":" & $line & ": " & reason)
  e.path = sc.path
  e.line = line
  e.reason = reason
  raise e

proc peek(sc: Scanner; offset = 1): char {.raises: [].} =
  ## The character `offset` ahead, '\0' past the end.
  if sc.pos + offset < sc.src.len: sc.src[sc.pos + offset] else: '\0'

proc bump(sc: var Scanner) {.raises: [].} =
  if sc.src[sc.pos] == '\n': inc sc.line
  inc sc.pos

proc emit(sc: var Scanner; kind: TokenKind; startPos, startLine: int) {.raises: [].} =
  sc.tokens.add Token(kind: kind, text: sc.src[startPos ..< sc.pos], line: startLine, endLine: sc.line)

proc isIdentStart(c: char; lang: Language): bool {.raises: [].} =
  c in {'a'..'z', 'A'..'Z', '_'} or c >= '\x80' or (lang == langJs and c == '$')

proc isIdentChar(c: char; lang: Language): bool {.raises: [].} =
  isIdentStart(c, lang) or c in {'0'..'9'}

proc isKeyword(text: string; lang: Language): bool {.raises: [].} =
  case lang
  of langNim: text in nimKeywords
  of langGleam: text in gleamKeywords
  of langJs: text in jsKeywords

proc skipLine(sc: var Scanner) {.raises: [].} =
  while sc.pos < sc.src.len and sc.src[sc.pos] != '\n': inc sc.pos

proc skipNimBlockComment(sc: var Scanner; doc: bool) {.raises: [LexError].} =
  ## `#[ … ]#` and `##[ … ]##`, both nesting.
  let openedOn = sc.line
  sc.pos += (if doc: 3 else: 2)
  var depth = 1
  while sc.pos < sc.src.len:
    if sc.src[sc.pos] == '#' and sc.peek() == '[':
      inc depth
      sc.pos += 2
    elif sc.src[sc.pos] == ']' and sc.peek() == '#':
      dec depth
      sc.pos += 2
      if depth == 0:
        if doc and sc.pos < sc.src.len and sc.src[sc.pos] == '#': inc sc.pos
        return
    else:
      sc.bump()
  sc.fail(openedOn, "unterminated block comment")

proc skipCBlockComment(sc: var Scanner) {.raises: [LexError].} =
  let openedOn = sc.line
  sc.pos += 2
  while sc.pos < sc.src.len:
    if sc.src[sc.pos] == '*' and sc.peek() == '/':
      sc.pos += 2
      return
    sc.bump()
  sc.fail(openedOn, "unterminated block comment")

proc scanNimString(sc: var Scanner; raw: bool) {.raises: [LexError].} =
  ## At the opening quote of `"…"` or `"""…"""`. `raw`: no escapes, `""` is a quote.
  let openedOn = sc.line
  if sc.src[sc.pos] == '"' and sc.peek() == '"' and sc.peek(2) == '"':
    sc.pos += 3
    while sc.pos < sc.src.len:
      if sc.src[sc.pos] == '"' and sc.peek() == '"' and sc.peek(2) == '"':
        sc.pos += 3
        while sc.pos < sc.src.len and sc.src[sc.pos] == '"': inc sc.pos
        return
      sc.bump()
    sc.fail(openedOn, "unterminated triple-quoted string")
  inc sc.pos
  while sc.pos < sc.src.len:
    let c = sc.src[sc.pos]
    if c == '"':
      if raw and sc.peek() == '"':
        sc.pos += 2
      else:
        inc sc.pos
        return
    elif c == '\\' and not raw:
      inc sc.pos
      if sc.pos < sc.src.len and sc.src[sc.pos] != '\n': inc sc.pos
    elif c == '\n':
      break
    else:
      inc sc.pos
  sc.fail(openedOn, "unterminated string")

proc nimCharLiteralEnd(sc: Scanner): int {.raises: [].} =
  ## The end (exclusive) of the character literal at `pos`, -1 if it is not one.
  let n = sc.src.len
  if sc.peek() == '\\':
    for k in sc.pos + 3 ..< min(n, sc.pos + 13):
      if sc.src[k] == '\'': return k + 1
      if sc.src[k] == '\n': return -1
    return -1
  if sc.peek() >= '\x80':
    for k in sc.pos + 2 ..< min(n, sc.pos + 6):
      if sc.src[k] == '\'': return k + 1
    return -1
  if sc.peek() != '\0' and sc.peek() != '\n' and sc.peek(2) == '\'': return sc.pos + 3
  -1

proc scanQuoted(sc: var Scanner; quote: char; multiline: bool) {.raises: [LexError].} =
  ## A string closed by `quote`, with backslash escapes (Gleam, JavaScript).
  let openedOn = sc.line
  inc sc.pos
  while sc.pos < sc.src.len:
    let c = sc.src[sc.pos]
    if c == quote:
      inc sc.pos
      return
    elif c == '\\':
      inc sc.pos
      if sc.pos < sc.src.len:
        if sc.src[sc.pos] == '\r' and sc.peek() == '\n': inc sc.pos
        sc.bump()
    elif c == '\n' and not multiline:
      break
    else:
      sc.bump()
  sc.fail(openedOn, "unterminated string")

proc scanTemplateChunk(sc: var Scanner; openedOn: int) {.raises: [LexError].} =
  ## From just after a backtick or the `}` that ends a substitution, to the
  ## closing backtick or the next `${`. One string token covers it, opener included.
  let startPos = sc.pos - 1
  let startLine = sc.line
  while sc.pos < sc.src.len:
    let c = sc.src[sc.pos]
    if c == '`':
      inc sc.pos
      sc.emit(tkString, startPos, startLine)
      return
    elif c == '$' and sc.peek() == '{':
      sc.pos += 2
      sc.emit(tkString, startPos, startLine)
      sc.templateDepth.add 0
      sc.templateLine.add openedOn
      return
    elif c == '\\':
      inc sc.pos
      if sc.pos < sc.src.len: sc.bump()
    else:
      sc.bump()
  sc.fail(openedOn, "unterminated template literal")

proc regexAllowed(sc: Scanner): bool {.raises: [].} =
  ## Whether a `/` here starts a regular expression rather than divides (LEX-09).
  if sc.tokens.len == 0: return true
  let last = sc.tokens[^1]
  case last.kind
  of tkIdent, tkNumber, tkString: false
  of tkKeyword: last.text in jsRegexKeywords
  of tkOperator: last.text notin [")", "]", "}", "++", "--"]

proc scanRegex(sc: var Scanner): bool {.raises: [].} =
  ## A regular expression literal at `pos` (a `/`), if it closes on its line.
  var k = sc.pos + 1
  var inClass = false
  while k < sc.src.len:
    let c = sc.src[k]
    if c == '\n': return false
    if c == '\\':
      if k + 1 >= sc.src.len or sc.src[k + 1] == '\n': return false
      k += 2
      continue
    if c == '[': inClass = true
    elif c == ']': inClass = false
    elif c == '/' and not inClass:
      inc k
      while k < sc.src.len and isIdentChar(sc.src[k], langJs): inc k
      sc.pos = k
      return true
    inc k
  false

proc scanNumber(sc: var Scanner) {.raises: [].} =
  let hexLike = sc.src[sc.pos] == '0' and sc.peek() in {'x', 'X', 'b', 'B', 'o', 'O'}
  while sc.pos < sc.src.len:
    let c = sc.src[sc.pos]
    if isIdentChar(c, sc.lang) and c != '$':
      inc sc.pos
      if not hexLike and c in {'e', 'E'} and sc.pos < sc.src.len and sc.src[sc.pos] in {'+', '-'} and
         sc.peek() in {'0'..'9'}:
        inc sc.pos
    elif c == '.' and sc.peek() in {'0'..'9'}:
      inc sc.pos
    elif sc.lang == langNim and c == '\'' and isIdentChar(sc.peek(), sc.lang):
      inc sc.pos
    else:
      break

proc matchOperator(sc: Scanner; table: openArray[string]): int {.raises: [].} =
  ## The length of the longest operator of `table` at `pos`; 1 if none.
  for op in table:
    if sc.pos + op.len <= sc.src.len and sc.src[sc.pos ..< sc.pos + op.len] == op: return op.len
  1

proc lex*(source: string; lang: Language; path = ""): seq[Token] {.raises: [LexError].} =
  ## The tokens of `source`. Raises `LexError` (naming `path` and the line
  ## the construct opened on) for an unterminated string, comment or template.
  var sc = Scanner(src: source, pos: 0, line: 1, lang: lang, path: path)
  if lang == langJs and source.startsWith("#!"): sc.skipLine()
  while sc.pos < sc.src.len:
    let c = sc.src[sc.pos]
    if c in {' ', '\t', '\r', '\n', '\f', '\v'}:
      sc.bump()
      continue
    # Comments.
    case lang
    of langNim:
      if c == '#':
        if sc.peek() == '[': sc.skipNimBlockComment(false)
        elif sc.peek() == '#' and sc.peek(2) == '[': sc.skipNimBlockComment(true)
        else: sc.skipLine()
        continue
    of langGleam:
      if c == '/' and sc.peek() == '/':
        sc.skipLine()
        continue
    of langJs:
      if c == '/' and sc.peek() == '/':
        sc.skipLine()
        continue
      if c == '/' and sc.peek() == '*':
        sc.skipCBlockComment()
        continue
    let startPos = sc.pos
    let startLine = sc.line
    # Identifiers, keywords, strings, numbers.
    if isIdentStart(c, lang):
      while sc.pos < sc.src.len and isIdentChar(sc.src[sc.pos], lang): inc sc.pos
      let word = sc.src[startPos ..< sc.pos]
      if lang == langNim and sc.pos < sc.src.len and sc.src[sc.pos] == '"' and not isKeyword(word, lang):
        sc.scanNimString(raw = true)       # r"…", re"…": the prefix is part of the literal
        sc.emit(tkString, startPos, startLine)
      else:
        sc.emit(if isKeyword(word, lang): tkKeyword else: tkIdent, startPos, startLine)
    elif c in {'0'..'9'} or (lang == langJs and c == '.' and sc.peek() in {'0'..'9'}):
      sc.scanNumber()
      sc.emit(tkNumber, startPos, startLine)
    elif c == '"':
      case lang
      of langNim: sc.scanNimString(raw = false)
      of langGleam: sc.scanQuoted('"', multiline = true)
      of langJs: sc.scanQuoted('"', multiline = false)
      sc.emit(tkString, startPos, startLine)
    elif c == '\'' and lang == langNim:
      let finish = sc.nimCharLiteralEnd()
      if finish > 0:
        sc.pos = finish
        sc.emit(tkString, startPos, startLine)
      else:
        inc sc.pos
        sc.emit(tkOperator, startPos, startLine)
    elif c == '\'' and lang == langJs:
      sc.scanQuoted('\'', multiline = false)
      sc.emit(tkString, startPos, startLine)
    elif c == '`' and lang == langJs:
      inc sc.pos
      sc.scanTemplateChunk(startLine)
    elif lang == langJs and c == '/' and sc.regexAllowed() and sc.scanRegex():
      sc.emit(tkString, startPos, startLine)
    elif lang == langJs and c == '{':
      if sc.templateDepth.len > 0: inc sc.templateDepth[^1]
      inc sc.pos
      sc.emit(tkOperator, startPos, startLine)
    elif lang == langJs and c == '}':
      if sc.templateDepth.len > 0 and sc.templateDepth[^1] == 0:
        let openedOn = sc.templateLine[^1]
        sc.templateDepth.setLen(sc.templateDepth.len - 1)
        sc.templateLine.setLen(sc.templateLine.len - 1)
        inc sc.pos
        sc.scanTemplateChunk(openedOn)
      else:
        if sc.templateDepth.len > 0: dec sc.templateDepth[^1]
        inc sc.pos
        sc.emit(tkOperator, startPos, startLine)
    else:
      # Operators and separators.
      case lang
      of langNim:
        if c in nimOperatorChars:
          while sc.pos < sc.src.len and sc.src[sc.pos] in nimOperatorChars: inc sc.pos
        else:
          inc sc.pos
      of langGleam: sc.pos += sc.matchOperator(gleamOperators)
      of langJs: sc.pos += sc.matchOperator(jsOperators)
      sc.emit(tkOperator, startPos, startLine)
  if sc.templateDepth.len > 0:
    sc.fail(sc.templateLine[^1], "unterminated template substitution")
  sc.tokens
