## A fuzzing run over the lexer and the pipeline with nim-fuzz-inprocess, one
## engine for the targets of `targets.nim`, which import no fuzzer. Not part of
## the tests: it runs for minutes. From the repository root:
##
##   nim c -r --cc:clang -d:fuzzCoverage -d:release --panics:off \
##     -o:bin/fuzz_lexer tests/fuzz/fuzz_lexer.nim [runs]
##
## A finding is printed and saved under tests/fuzz/corpus/, where
## `tests/external/test_fuzz_regressions.nim` runs it from then on. Exits 1
## if anything was found.

import std/[os, strutils]
import nim_fuzz_inprocess
import ./targets

let runs = if paramCount() >= 1: parseInt(paramStr(1)) else: 300_000
let corpus = currentSourcePath().parentDir / "corpus"
var found = 0
for (name, target, maxLen) in [("lexing", FuzzTarget(lexing), 256), ("pipeline", FuzzTarget(pipeline), 256)]:
  let report = fuzz(target, @lexerSeeds, FuzzConfig(runs: runs, seed: 0, maxLen: maxLen, dictionary: @lexerWords,
                                                    slowAfterMs: 500,
                                                    inFlightPath: getTempDir() / "nim_similarity_detection_fuzz_in_flight"))
  echo name, ": ", report.runs, " inputs, ", report.corpusSize, " kept, ", report.edges, " edges, ",
       report.findings.len, " findings", (if report.coverageGuided: "" else: " (no coverage signal)")
  for finding in report.findings:
    inc found
    echo "  ", finding.kind, " | ", finding.reason, " | ", finding.input.escape
    echo "  saved: ", saveInput(corpus / name, finding.input)
quit(if found == 0: 0 else: 1)
