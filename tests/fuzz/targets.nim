## What the fuzzer runs against the lexer and the pipeline, and the seeds it starts from.
##
## Every proc here takes whatever bytes arrive and says what is wrong with
## how the tool handled them: "" for nothing. A defect (an index out of
## range, an overflow) is caught by the fuzzer itself.
##
## Used by `fuzz_lexer.nim` (a fuzzing run, started by hand) and by
## `../external/test_fuzz_regressions.nim` (the inputs fuzzing found, run
## with the other tests).

import std/strutils
import nim_similarity_detection/[lexer, normalize, analysis]

proc lexing*(input: string): string {.raises: [].} =
  ## Any bytes, any language: tokens come back with lines in range, or a
  ## `LexError` does, with a line in range.
  let lineCount = input.count('\n') + 1
  for lang in [langNim, langGleam, langJs]:
    try:
      var previousLine = 1
      for t in lex(input, lang, "fuzz"):
        if t.text.len == 0: return $lang & ": empty token"
        if t.line < 1 or t.endLine > lineCount or t.line > t.endLine:
          return $lang & ": token " & t.text.escape & " has lines " & $t.line & ".." & $t.endLine & " of " & $lineCount
        if t.line < previousLine: return $lang & ": lines go backwards at " & t.text.escape
        previousLine = t.line
    except LexError as e:
      if e.line < 1 or e.line > lineCount: return $lang & ": error line " & $e.line & " of " & $lineCount
      if e.path != "fuzz" or e.reason.len == 0: return $lang & ": error without file or reason"

proc pipeline*(input: string): string {.raises: [].} =
  ## The whole analysis on two copies of the input: it ends, and when the
  ## input lexes, the copy is found whole if it is long enough.
  for ext in [".nim", ".gleam", ".js"]:
    let minTokens = 4
    let a = analyze(@[SourceInput(path: "a" & ext, text: input), SourceInput(path: "b" & ext, text: input)],
                    Config(minTokens: minTokens, mode: modeRenamed))
    if a.skipped.len == 2:
      if a.files.len != 0 or a.groups.len != 0: return ext & ": skipped files still analyzed"
    elif a.skipped.len != 0 or a.files.len != 2:
      return ext & ": one copy skipped, the other not"
    elif a.files[0].tokens >= minTokens:
      if a.groups.len == 0: return ext & ": a copy of " & $a.files[0].tokens & " tokens was not found"
      if a.groups[0].tokens != a.files[0].tokens: return ext & ": the copy was not found whole"

const
  lexerSeeds* = [
    "proc total(items: seq[int]): int =\n  result = 0 # sum\n  #[ nested #[ x ]# ]#\n  echo r\"a\"\"b\", \"\"\"q\"\"\"\"\n",
    "pub fn main() {\n  <<1, 2>> |> list.map(fn(x) { x +. 1.5e-3 })\n  \"a\\\"b\"\n}\n// c\n",
    "const a = `x${ `y${z}` + {k: 1}.k }w`; /re[/]x/g.test(a) / 2; // end\n/* c */ 10n .5",
    "'x' '\\'' '", "\"unterminated", "`${", "#[", "/*", "\"\"\"", "a++ / 2 / 3", "return /x/", "\xff\xfe\x00\n\r\n",
    "r\"", "x\"y", "0x", "1e", "1.", "..", "##[ ]##", "#[ ]##"]
  lexerWords* = ["#[", "]#", "##[", "]##", "\"\"\"", "${", "}", "`", "/*", "*/", "//", "'", "\"", "\\", "\n", "r\"", "/", "<<", ">>",
                 "|>", "+.", "0x", "1e-", "return", "proc", "fn"]
