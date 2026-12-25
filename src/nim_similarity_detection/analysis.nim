## The analysis of a set of sources: lex, normalize, detect (ADR-SIM-0001).
##
## It works on text it is handed and does no I/O, so the same input gives
## the same `Analysis` whoever calls it.

import std/[algorithm, options]
import lexer, normalize, detect

type
  Config* = object
    minTokens*: int
    mode*: Mode
    excludes*: seq[string]    ## only echoed into the report; the scan applies them
    inputs*: seq[string]      ## likewise

  SourceInput* = object
    path*: string
    text*: string
    error*: string            ## why the text could not be read; "" when it could

  Skipped* = object
    path*: string
    line*: int                ## 0 when no line applies
    reason*: string

  FileInfo* = object
    path*: string
    language*: Language
    tokens*: int

  Analysis* = object
    files*: seq[FileInfo]     ## by path
    skipped*: seq[Skipped]    ## by path
    groups*: seq[CloneGroup]
    totalTokens*: int
    duplicatedTokens*: int

const DefaultMinTokens* = 50

proc defaultConfig*(): Config {.raises: [].} =
  Config(minTokens: DefaultMinTokens, mode: modeRenamed)

proc firstBefore(a, b: CloneGroup): int {.raises: [].} =
  ## Longer first, then more places, then by the first place.
  if a.tokens != b.tokens: return cmp(b.tokens, a.tokens)
  if a.occurrences.len != b.occurrences.len: return cmp(b.occurrences.len, a.occurrences.len)
  let (p, q) = (a.occurrences[0], b.occurrences[0])
  if p.path != q.path: return cmp(p.path, q.path)
  cmp(p.startToken, q.startToken)

proc analyze*(inputs: seq[SourceInput]; config: Config): Analysis {.raises: [].} =
  ## Files of different languages are never compared with each other (NRM-05).
  var sorted = inputs
  sorted.sort(proc(a, b: SourceInput): int = cmp(a.path, b.path))
  var interners: array[Language, Interner]
  var byLanguage: array[Language, seq[SourceSymbols]]
  for lang in Language: interners[lang] = newInterner()
  for input in sorted:
    if input.error.len > 0:
      result.skipped.add Skipped(path: input.path, line: 0, reason: input.error)
      continue
    let lang = languageOf(input.path)
    if lang.isNone:
      result.skipped.add Skipped(path: input.path, line: 0, reason: "unsupported file extension")
      continue
    try:
      let tokens = lex(input.text, lang.get, input.path)
      var file = SourceSymbols(path: input.path, symbols: normalize(tokens, lang.get, config.mode, interners[lang.get]))
      for t in tokens:
        file.startLines.add t.line.int32
        file.endLines.add t.endLine.int32
      byLanguage[lang.get].add file
      result.files.add FileInfo(path: input.path, language: lang.get, tokens: tokens.len)
      result.totalTokens += tokens.len
    except LexError as e:
      result.skipped.add Skipped(path: input.path, line: e.line, reason: e.reason)
  for lang in Language:
    let found = findClones(byLanguage[lang], config.minTokens)
    result.groups.add found.groups
    result.duplicatedTokens += found.coveredTokens
  result.groups.sort(firstBefore)
