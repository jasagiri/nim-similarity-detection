# 開発の作業 (`nim <task>`)。make を使わない。一覧は `nim help` の末尾。
#
#   nim build          bin/similarity
#   nim test           bin/similarity を作り、tests/external の E テストを流す。コンパイラの警告があれば失敗
#   nim specCoverage   ../nim-spec-coverage で docs/quality/g1-spec-coverage.md を作る
#   nim fuzz           字句解析と全体の流れのファジング。RUNS=300000 nim fuzz で回数を指定する
#   nim clean
#
# 環境変数: RUNS (fuzz の回数。未指定ならファジングの道具の既定)。
# nimble の task にしないのは、build・test・install が nimble の組み込みのコマンドと重なり、
# 依存の解決も走るため。

import std/[os, strutils, algorithm]

# エラーだけでなく、コンパイラの警告でも落とす
proc compile(output, source: string, extra = "") =
  let (log, status) = gorgeEx("nim c --hints:off " & extra & " -o:" & output & " " & source)
  if log.len > 0: echo log
  if status != 0: quit(status)
  if "Warning:" in log:
    echo "compiler warnings in " & source
    quit(1)

task build, "bin/similarity":
  mkDir("bin")
  compile("bin/similarity", "src/similarity.nim", "-d:release")

task test, "E tests; fails on any compiler warning":
  buildTask()
  mkDir("bin/tests")
  var files: seq[string]
  for f in listFiles("tests/external"):
    let name = f.extractFilename
    if name.startsWith("test_") and name.endsWith(".nim"): files.add f
  files.sort()
  for t in files:
    echo "== " & t
    let exe = "bin/tests/" & t.extractFilename.changeFileExt("")
    compile(exe, t)
    exec exe

# 標準出力が docs/quality/g1-spec-coverage.md になる
task specCoverage, "write docs/quality/g1-spec-coverage.md with ../nim-spec-coverage":
  if not fileExists("../nim-spec-coverage/bin/spec_coverage"):
    withDir "../nim-spec-coverage":
      exec "nimble build --useSystemNim -d:release"
  exec "../nim-spec-coverage/bin/spec_coverage . > docs/quality/g1-spec-coverage.md"

# 見つかった入力は tests/fuzz/corpus に保存され、`nim test` が再生する
task fuzz, "long fuzzing run (RUNS=<n>)":
  mkDir("bin")
  exec "nim c --hints:off --cc:clang -d:fuzzCoverage -d:release --panics:off -o:bin/fuzz_lexer tests/fuzz/fuzz_lexer.nim"
  exec "./bin/fuzz_lexer " & getEnv("RUNS")

task clean, "remove build outputs":
  for f in ["bin/similarity", "bin/fuzz_lexer"]:
    rmFile(f)
