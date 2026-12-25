## Normalization: tokens to the integers that detection compares (ADR-SIM-0001 NRM-*).
##
## The kind of a token is part of its symbol, so an identifier `x`, a
## string `"x"` and a keyword never share one. Symbols are numbered by an
## `Interner`; the numbers mean something only among sequences made with
## the same interner.

import std/[strutils, tables]
import lexer

type
  Mode* = enum
    modeExact = "exact"       ## token text as written (Nim names: style-insensitive)
    modeRenamed = "renamed"   ## identifiers, numbers and strings each collapse to one symbol

  Interner* = object
    ids: Table[string, int32]

proc newInterner*(): Interner {.raises: [].} =
  Interner(ids: initTable[string, int32]())

proc intern(interner: var Interner; key: string): int32 {.raises: [].} =
  let next = interner.ids.len.int32
  interner.ids.mgetOrPut(key, next)

proc kindMark(kind: TokenKind): char {.raises: [].} =
  case kind
  of tkIdent: 'i'
  of tkKeyword: 'k'
  of tkNumber: 'n'
  of tkString: 's'
  of tkOperator: 'o'

proc nimStyleInsensitive*(name: string): string {.raises: [].} =
  ## Nim treats names as the same when they differ only in case or `_`
  ## after the first character.
  if name.len == 0: return name
  result = name[0 .. 0]
  for c in name[1 .. ^1]:
    if c != '_': result.add toLowerAscii(c)

proc normalize*(tokens: seq[Token]; lang: Language; mode: Mode; interner: var Interner): seq[int32]
               {.raises: [].} =
  ## One symbol per token. `modeExact`: the text. `modeRenamed`: keywords and
  ## operators by text; every identifier one symbol, every number one, every string one.
  result = newSeq[int32](tokens.len)
  for i, t in tokens:
    let mark = kindMark(t.kind)
    let key =
      case mode
      of modeExact:
        if lang == langNim and t.kind == tkIdent: mark & nimStyleInsensitive(t.text)
        else: mark & t.text
      of modeRenamed:
        case t.kind
        of tkIdent, tkNumber, tkString: $mark
        of tkKeyword, tkOperator: mark & t.text
    result[i] = interner.intern(key)
