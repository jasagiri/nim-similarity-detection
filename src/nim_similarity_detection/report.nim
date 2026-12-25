## The report: a summary for people and a JSON document (ADR-SIM-0001 OUT-*).
##
## Nothing in either depends on the clock, the machine or the order the
## files were given in.

import std/[json, math, strutils]
import analysis, detect

proc lineCount(o: Occurrence): int {.raises: [].} = o.endLine - o.startLine + 1

proc percent(part, whole: int): string {.raises: [].} =
  if whole == 0: "0.0%"
  else: formatFloat(100.0 * part.float / whole.float, ffDecimal, 1) & "%"

proc renderText*(a: Analysis; config: Config): string {.raises: [].} =
  ## The summary printed on standard output (OUT-01, OUT-05).
  if a.skipped.len > 0:
    result.add "== 外したファイル: " & $a.skipped.len & " ==\n"
    for s in a.skipped:
      result.add "  " & s.path & (if s.line > 0: ":" & $s.line else: "") & ": " & s.reason & "\n"
    result.add "\n"
  result.add "== 重複の群: " & $a.groups.len & " ==\n"
  for i, g in a.groups:
    result.add "\n[" & $(i + 1) & "] " & $g.tokens & " 字句、" & $g.occurrences.len & " か所\n"
    for o in g.occurrences:
      result.add "  " & o.path & ":" & $o.startLine & "-" & $o.endLine & " (" & $o.lineCount & " 行)\n"
  result.add "\n== 要約 ==\n"
  result.add "設定: モード " & $config.mode & "、最小 " & $config.minTokens & " 字句\n"
  result.add "読んだファイル: " & $a.files.len & "\n"
  result.add "字句: " & $a.totalTokens & "\n"
  result.add "重複に入っている字句: " & $a.duplicatedTokens & " / " & $a.totalTokens & " (" &
             percent(a.duplicatedTokens, a.totalTokens) & ")\n"

proc renderJson*(a: Analysis; config: Config): string {.raises: [].} =
  ## The document written by `--json` (OUT-02).
  var cfg = newJObject()
  cfg["minTokens"] = %config.minTokens
  cfg["mode"] = %($config.mode)
  cfg["excludes"] = %config.excludes
  cfg["inputs"] = %config.inputs
  var files = newJArray()
  for f in a.files:
    var node = newJObject()
    node["path"] = %f.path
    node["language"] = %($f.language)
    node["tokens"] = %f.tokens
    files.add node
  var skipped = newJArray()
  for s in a.skipped:
    var node = newJObject()
    node["path"] = %s.path
    node["line"] = %s.line
    node["reason"] = %s.reason
    skipped.add node
  var groups = newJArray()
  for g in a.groups:
    var places = newJArray()
    for o in g.occurrences:
      var place = newJObject()
      place["path"] = %o.path
      place["startLine"] = %o.startLine
      place["endLine"] = %o.endLine
      place["lines"] = %o.lineCount
      places.add place
    var node = newJObject()
    node["tokens"] = %g.tokens
    node["occurrences"] = places
    groups.add node
  var summary = newJObject()
  summary["files"] = %a.files.len
  summary["totalTokens"] = %a.totalTokens
  summary["duplicatedTokens"] = %a.duplicatedTokens
  summary["duplicatedRatio"] = %(if a.totalTokens == 0: 0.0
                                 else: round(a.duplicatedTokens.float / a.totalTokens.float, 4))
  var doc = newJObject()
  doc["version"] = %1
  doc["config"] = cfg
  doc["files"] = files
  doc["skipped"] = skipped
  doc["groups"] = groups
  doc["summary"] = summary
  pretty(doc) & "\n"
