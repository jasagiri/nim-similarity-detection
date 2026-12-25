# G2 変異検出の記録 — similarity

**対象**: `src/nim_similarity_detection/*.nim` **E テスト**: `tests/external/`

**未測定** (2026-10-12 に作った。実物での確かめが済んでいない)。push の前に測り、生き残りを 1 件ずつ分けて理由を書く。

## 追加のモジュール (2026-11-13)

次のモジュールも**未測定**。実物 3 件での較正 (README) が済んだ段階で、push の前に 1 回まとめて測る。

| モジュール | E テスト | 状態 |
|---|---|---|
| `src/nim_similarity_detection/near.nim` | `tests/external/test_near.nim` (NEAR-01 〜 NEAR-08、NEAR-10) | 未測定 |
| `src/nim_similarity_detection/near_cli.nim` | `tests/external/test_near.nim` (NEAR-09、NEAR-11 〜 NEAR-15) | 未測定 |
