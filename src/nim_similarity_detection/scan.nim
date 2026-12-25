## Finding and reading the files to analyze (ADR-SIM-0001 CLI-03, CLI-04, CLI-06).

import std/[algorithm, options, os, sets, strutils]
import analysis, lexer

type
  ScanError* = object of CatchableError
    ## An input that is not a readable file or directory of a supported kind.

  Collected* = object
    paths*: seq[string]         ## files to read, by path
    problems*: seq[Skipped]     ## directories that could not be listed

const skippedDirectories* = ["build", "nimcache", "node_modules", ".git", ".jj", "target", "bin"]

proc excluded(path: string; excludes: seq[string]): bool {.raises: [].} =
  for e in excludes:
    if e.len > 0 and e in path: return true

proc walk(dir: string; excludes: seq[string]; found: var seq[string]; problems: var seq[Skipped])
         {.raises: [].} =
  var entries: seq[(PathComponent, string)]
  try:
    for kind, path in walkDir(dir, relative = true):
      entries.add (kind, path)
  except OSError as e:
    problems.add Skipped(path: dir, line: 0, reason: e.msg)
    return
  entries.sort(proc(a, b: (PathComponent, string)): int = cmp(a[1], b[1]))
  for (kind, name) in entries:
    let path = normalizedPath(dir / name)
    if excluded(path, excludes): continue
    case kind
    of pcDir:
      if name notin skippedDirectories: walk(path, excludes, found, problems)
    of pcFile:
      if languageOf(path).isSome: found.add path
    of pcLinkToFile, pcLinkToDir:
      discard    # links are not followed (CLI-03)

proc collect*(inputs: seq[string]; excludes: seq[string]): Collected {.raises: [ScanError].} =
  ## Files named, and files under the directories named, in path order, each once.
  var seen = initHashSet[string]()
  var all: seq[string]
  for input in inputs:
    let shown = normalizedPath(input)
    if excluded(shown, excludes): continue
    var found: seq[string]
    if dirExists(shown):
      walk(shown, excludes, found, result.problems)
    elif fileExists(shown):
      if languageOf(shown).isNone:
        raise newException(ScanError, input & ": not a supported file kind (.nim .nims .gleam .js .mjs .ts .tsx)")
      found.add shown
    else:
      raise newException(ScanError, input & ": no such file or directory")
    for path in found:
      let absolute =
        try: absolutePath(path)
        except ValueError, OSError: raise newException(ScanError, path & ": " & getCurrentExceptionMsg())
      if not seen.containsOrIncl(absolute): all.add path
  all.sort()
  result.paths = all
  result.problems.sort(proc(a, b: Skipped): int = cmp(a.path, b.path))

proc readSources*(paths: seq[string]): seq[SourceInput] {.raises: [].} =
  ## The text of each file; a file that cannot be read carries the reason instead.
  for path in paths:
    try:
      result.add SourceInput(path: path, text: readFile(path))
    except IOError, OSError:
      result.add SourceInput(path: path, error: getCurrentExceptionMsg())
