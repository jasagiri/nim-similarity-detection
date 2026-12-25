## External tests of the report and the command line (ADR-SIM-0001 OUT-*, CLI-*).

import std/[unittest, os, osproc, json, strutils, sequtils, algorithm]
import nim_similarity_detection/cli

let testsDir = currentSourcePath().parentDir.parentDir
let repoRoot = testsDir.parentDir
let work = getTempDir() / "nim_similarity_detection_test"

setCurrentDir(testsDir)

proc put(rel, text: string): string =
  ## Writes a file under the scratch tree; returns its path.
  result = work / rel
  createDir(parentDir(result))
  writeFile(result, text)

proc forget(paths: openArray[string]) =
  ## Removes the files this test made, one by one, then the emptied directories.
  for p in paths:
    setFilePermissions(p, {fpUserRead, fpUserWrite})
    removeFile(p)
  var dirs: seq[string]
  for p in paths:
    var d = parentDir(p)
    while d.len > work.len and d notin dirs:
      dirs.add d
      d = parentDir(d)
  for d in dirs.sortedByIt(-it.len): removeDir(d)

const block1 = "if (a) { b++; c--; d = e + f * g; h(i, j); }\nreturn k;\n"

suite "the report":
  # SPEC: OUT-01
  test "Given fixtures holding duplicates, When run, Then each group lists its places with lines and the summary closes the report":
    let r = runCli(@["fixtures/nim", "--min-tokens", "30"])
    check r.code == 0
    check r.stdout.contains("[1] 41 字句、2 か所")
    check r.stdout.contains("  fixtures/nim/samefile.nim:1-7 (7 行)")
    check r.stdout.contains("  fixtures/nim/samefile.nim:9-15 (7 行)")
    check r.stdout.contains("[2] 40 字句、3 か所")
    check r.stdout.contains("  fixtures/nim/triple_a.nim:4-11 (8 行)")
    check r.stdout.contains("  fixtures/nim/triple_b.nim:3-10 (8 行)")
    check r.stdout.contains("  fixtures/nim/triple_c.nim:5-12 (8 行)")
    check r.stdout.find("[1]") < r.stdout.find("[2]")
    check r.stdout.contains("読んだファイル: 6")
    let lines = r.stdout.splitLines.filterIt(it.startsWith("重複に入っている字句: "))
    check lines.len == 1
    check lines[0].startsWith("重複に入っている字句: 202 / ")
    check lines[0].endsWith("%)")

  # SPEC: OUT-04
  test "Given a file and its exact copy, When run, Then every token is counted once as duplicated":
    let a = put("copy/a.js", block1)
    let b = put("copy/b.js", block1)
    let r = runCli(@[work / "copy", "--min-tokens", "10"])
    check r.stdout.contains("(100.0%)")
    forget([a, b])

  # SPEC: OUT-02
  test "Given a run with --json, When it ends, Then the file holds the version, config, files, skipped, groups and summary":
    let jsonPath = work / "report.json"
    createDir(work)
    let r = runCli(@["fixtures/gleam", "fixtures/js", "--min-tokens", "30", "--mode", "renamed", "--exclude", "clean", "--json", jsonPath])
    check r.code == 0
    let doc = parseJson(readFile(jsonPath))
    check doc["version"].getInt == 1
    check doc["config"]["minTokens"].getInt == 30
    check doc["config"]["mode"].getStr == "renamed"
    check doc["config"]["excludes"].getElems.mapIt(it.getStr) == @["clean"]
    check doc["config"]["inputs"].getElems.mapIt(it.getStr) == @["fixtures/gleam", "fixtures/js"]
    check doc["files"].len == 8
    check toSeq(doc["files"][0].keys) == @["path", "language", "tokens"]
    check doc["skipped"].len == 0
    check doc["groups"].len == 4
    check doc["groups"][0]["tokens"].getInt == 50
    check toSeq(doc["groups"][0]["occurrences"][0].keys) == @["path", "startLine", "endLine", "lines"]
    check doc["groups"][0]["occurrences"][0]["path"].getStr == "fixtures/gleam/triple_a.gleam"
    check doc["groups"][0]["occurrences"][0]["startLine"].getInt == 3
    check doc["groups"][0]["occurrences"][0]["endLine"].getInt == 10
    check doc["groups"][0]["occurrences"][0]["lines"].getInt == 8
    check toSeq(doc["summary"].keys) == @["files", "totalTokens", "duplicatedTokens", "duplicatedRatio"]
    check doc["summary"]["files"].getInt == 8
    removeFile(jsonPath)

  # SPEC: OUT-03
  test "Given the same input twice, or the same inputs in another order, When run, Then the output is the same to the byte":
    let first = work / "first.json"
    let second = work / "second.json"
    createDir(work)
    let a = runCli(@["fixtures/gleam", "fixtures/nim", "fixtures/js", "--min-tokens", "30", "--json", first])
    let b = runCli(@["fixtures/gleam", "fixtures/nim", "fixtures/js", "--min-tokens", "30", "--json", second])
    check a.stdout == b.stdout
    check readFile(first) == readFile(second)
    let c = runCli(@["fixtures/js", "fixtures/nim", "fixtures/gleam", "--min-tokens", "30"])
    check c.stdout == a.stdout
    removeFile(first)
    removeFile(second)

  # SPEC: OUT-03
  test "Given a report, When read, Then it carries no time and no machine-dependent text":
    let r = runCli(@["fixtures/nim", "--min-tokens", "30"])
    check not r.stdout.contains("秒")
    check not r.stdout.contains(getHomeDir())

suite "files that cannot be read":
  # SPEC: OUT-05
  test "Given a file that cannot be lexed beside good ones, When run, Then it is named in the report and the JSON, the rest is analyzed, and the exit code is 1":
    let good1 = put("bad/a.js", block1)
    let good2 = put("bad/b.js", block1)
    let bad = put("bad/c.js", "let a = 1;\nlet s = 'oops;\n")
    let jsonPath = work / "bad.json"
    let r = runCli(@[work / "bad", "--min-tokens", "10", "--json", jsonPath])
    check r.code == 1
    check r.stdout.contains("外したファイル: 1")
    check r.stdout.contains(bad & ":2")
    check r.stdout.contains("読んだファイル: 2")
    check r.stdout.contains("2 か所")
    let doc = parseJson(readFile(jsonPath))
    check doc["skipped"].len == 1
    check doc["skipped"][0]["path"].getStr == bad
    check doc["skipped"][0]["line"].getInt == 2
    check doc["skipped"][0]["reason"].getStr.len > 0
    check doc["groups"].len == 1
    forget([good1, good2, bad, jsonPath])

  # SPEC: CLI-01
  test "Given a file that cannot be opened, When run, Then it is reported as excluded and the exit code is 1":
    let good = put("perm/a.js", block1)
    let locked = put("perm/b.js", block1)
    setFilePermissions(locked, {})
    let r = runCli(@[work / "perm", "--min-tokens", "10"])
    check r.code == 1
    check r.stdout.contains("外したファイル: 1")
    check r.stdout.contains(locked)
    forget([good, locked])

suite "exit codes":
  # SPEC: CLI-01
  test "Given duplicates, or none, When run, Then the exit code is 0":
    check runCli(@["fixtures/nim", "--min-tokens", "30"]).code == 0
    check runCli(@["fixtures/nim/clean", "--min-tokens", "30"]).code == 0

  # SPEC: CLI-05
  test "Given a minimum so small that nearly everything repeats, When run, Then the exit code is still 0":
    let r = runCli(@["fixtures", "--min-tokens", "2"])
    check r.code == 0
    check r.stdout.contains("重複の群: ")

  # SPEC: CLI-01
  test "Given the built command, When it is run on fixtures, Then the process ends with the codes the ADR names":
    let exe = repoRoot / "bin" / "similarity"
    require fileExists(exe)
    let clean = execCmdEx(quoteShell(exe) & " " & quoteShell(testsDir / "fixtures" / "nim" / "clean"))
    check clean.exitCode == 0
    let usage = execCmdEx(quoteShell(exe) & " --nope")
    check usage.exitCode == 2

suite "arguments":
  # SPEC: CLI-02
  test "Given a wrong command line, When run, Then the exit code is 2 with the reason and the usage on stderr, and nothing on stdout":
    for args in [newSeq[string](), @["--bogus", "fixtures"], @["fixtures", "--min-tokens"], @["fixtures", "--min-tokens", "0"],
                 @["fixtures", "--min-tokens", "x"], @["fixtures", "--mode", "fuzzy"], @["fixtures", "--mode"],
                 @["fixtures", "--json"], @["fixtures", "--exclude"], @["no/such/dir"], @["../README.md"], @["../nim.cfg"]]:
      let r = runCli(args)
      check r.code == 2
      check r.stderr.contains("使い方")
      check r.stdout == ""

  # SPEC: CLI-02
  test "Given valid options, When run, Then the mode and the minimum take effect":
    check runCli(@["fixtures/nim", "--min-tokens", "30", "--mode", "exact"]).stdout.contains("重複の群: 0")
    check runCli(@["fixtures/nim", "--min-tokens", "30", "--mode", "renamed"]).stdout.contains("重複の群: 2")
    check runCli(@["fixtures/nim", "--min-tokens", "42"]).stdout.contains("重複の群: 0")

suite "which files are read":
  # SPEC: CLI-03
  test "Given a tree with directories that hold built or vendored code, When run on it, Then those are not read":
    let kept = put("tree/src/a.js", block1)
    let other = put("tree/src/b.js", block1)
    var skipped: seq[string]
    for d in ["build", "nimcache", "node_modules", ".git", ".jj", "target", "bin"]:
      skipped.add put("tree/sub/" & d & "/x.js", block1)
    let r = runCli(@[work / "tree", "--min-tokens", "10"])
    check r.stdout.contains("読んだファイル: 2")
    forget(@[kept, other] & skipped)

  # SPEC: CLI-03
  test "Given a directory named bin passed directly, When run, Then it is read":
    let a = put("direct/bin/a.js", block1)
    let b = put("direct/bin/b.js", block1)
    let r = runCli(@[work / "direct" / "bin", "--min-tokens", "10"])
    check r.stdout.contains("読んだファイル: 2")
    forget([a, b])

  # SPEC: CLI-03
  test "Given files of other kinds in a tree, When run, Then only the supported extensions are read":
    let a = put("kinds/a.js", block1)
    let b = put("kinds/notes.md", block1)
    let c = put("kinds/b.nimble", block1)
    let r = runCli(@[work / "kinds", "--min-tokens", "10"])
    check r.stdout.contains("読んだファイル: 1")
    forget([a, b, c])

  # SPEC: CLI-03
  test "Given a link to a file and a link to a directory in a tree, When run on it, Then neither is followed":
    let real = put("links/real/a.js", block1)
    createDir(work / "links" / "tree")
    let tree = work / "links" / "tree"
    createSymlink(work / "links" / "real", tree / "linked_dir")
    createSymlink(real, tree / "linked_file.js")
    let r = runCli(@[tree, "--min-tokens", "10"])
    check r.stdout.contains("読んだファイル: 0")
    removeFile(tree / "linked_dir")
    removeFile(tree / "linked_file.js")
    forget([real])
    removeDir(tree)

  # SPEC: CLI-04
  test "Given --exclude, When run, Then paths holding the substring are not read, files and directories alike":
    let a = put("ex/src/a.js", block1)
    let b = put("ex/generated/b.js", block1)
    let c = put("ex/src/c.generated.js", block1)
    let r = runCli(@[work / "ex", "--min-tokens", "10", "--exclude", "generated"])
    check r.stdout.contains("読んだファイル: 1")
    let two = runCli(@[work / "ex", "--min-tokens", "10", "--exclude", "generated", "--exclude", "src"])
    check two.stdout.contains("読んだファイル: 0")
    forget([a, b, c])

  # SPEC: CLI-06
  test "Given the same file reached by several arguments, When run, Then it is read once":
    let a = put("dup/a.js", block1)
    let r = runCli(@[work / "dup", a, work / "dup" / ".." / "dup" / "a.js", "--min-tokens", "10"])
    check r.stdout.contains("読んだファイル: 1")
    check r.stdout.contains("重複の群: 0")
    forget([a])
