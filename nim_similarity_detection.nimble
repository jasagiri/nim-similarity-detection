# Package
version       = "0.1.0"
author        = "jasagiri"
description   = "Finds duplicated code (type-1 and type-2 clones) in Nim, Gleam and JavaScript/TypeScript from a token stream"
license       = "Apache-2.0"
srcDir        = "src"
bin           = @["similarity"]
binDir        = "bin"

# Dependencies
requires "nim >= 2.0.0"

# The property tests (tests/external/test_properties.nim); a program that uses the library does not need it.
taskRequires "test", "https://github.com/jasagiri/nim-propcheck >= 0.1.0"
# The fuzzing run (tests/fuzz/fuzz_lexer.nim); "nim test" replays the saved inputs without it.
taskRequires "fuzz", "https://github.com/jasagiri/nim-fuzz-inprocess >= 0.1.0"

task test, "Run the test suite":
  exec "nim test"

task fuzz, "Fuzz the lexer and the pipeline (RUNS=<n>; needs clang)":
  exec "nim fuzz"
