# HWE-Bench v1.1 results and agent patches

This branch contains per-task results for 10 of the 11 [v1.1 leaderboard](https://pku-liang.github.io/hwe-bench/?version=v1.1) entries. The complete Kimi K3 run was unavailable. We excluded trajectories, messages and execution logs for privacy.

| File | Contents |
| --- | --- |
| [outcomes-v1.1.jsonl](outcomes-v1.1.jsonl) | 5,838 outcomes across 14 runs of 417 tasks each, with links to available patches |
| [patches/](patches/) | 5,758 agent patches, organized by model and run |
| [paired-367.jsonl](paired-367.jsonl) | 2,202 paired results for six models on 367 tasks with unchanged problem statements |

Both JSONL files use one UTF-8 JSON object per line. The `task_id` format is `{repo}-pr-{number}`, using the repository name from the [dataset](https://huggingface.co/datasets/henryen/hwe-bench/tree/v1.1).

## Leaderboard outcomes

Each row in `outcomes-v1.1.jsonl` is identified by `model`, `run` and `task_id`. Select a model below to browse its patches.

| Model | Tasks resolved per run | Patch files |
| --- | ---: | ---: |
| [Claude Opus 5.5](patches/opus55/run-1/) | 413 | 417 |
| [GPT-6.1 Sol](patches/gpt61-sol/run-1/) | 405 | 417 |
| [GPT-6 Astra](patches/gpt6-astra/run-1/) | 405 | 417 |
| [GPT-6 Sol](patches/gpt6-sol/run-1/) | 390 | 417 |
| [Kimi K3.1 Pro](patches/kimi-k31-pro/run-1/) | 386 | 416 |
| [DeepSeek V4.1 Flash 1017](patches/deepseek-v41-flash-1017/run-1/) | 386 | 415 |
| [GLM 5.3](patches/glm53/run-1/) | 377 | 413 |
| [OriGent-RL](patches/origent-rl/) | 311, 312, 305 | 1,217 |
| [OriGent-SFT](patches/origent-sft/) | 272, 285, 279 | 1,236 |
| [Qwen3.6-35B-A3B](patches/qwen36-35b-a3b/run-1/) | 170 | 393 |

Claude Opus 5.5 left four OpenTitan tasks unresolved. See the patches for [#10675](patches/opus55/run-1/opentitan-pr-10675.diff), [#11428](patches/opus55/run-1/opentitan-pr-11428.diff), [#22906](patches/opus55/run-1/opentitan-pr-22906.diff) and [#23607](patches/opus55/run-1/opentitan-pr-23607.diff).

For OriGent, average the three run totals. The RL third run is the replacement run used on the leaderboard. The original third run scored 292 and is excluded. Run numbers identify the attempts included in the reported scores.

| Outcome | Rows | Interpretation |
| --- | ---: | --- |
| `resolved` | 4,696 | Credited as solved |
| `unresolved` | 1,070 | A patch was recorded and received no credit |
| `no_patch` | 68 | No usable patch was recorded |
| `scoring_error` | 4 | No valid test verdict was recorded. These count as zero in the reported score |

The outcome records distinguish submission availability from publication status. An empty submission and a failure to extract a patch can both result in `no_patch`. OriGent rows preserve the archived `source_status` as well. A score alone does not establish the cause of failure.

## Agent patches

The `patch` field gives the path from the repository root, for example `patches/opus55/run-1/opentitan-pr-11428.diff`. The `sha256` field covers the distributed bytes. Every credited submission has a patch. Rows without a distributed file omit both fields.

| Patch status | Rows | Meaning |
| --- | ---: | --- |
| `original` | 5,706 | Byte-identical to the archived patch |
| `filtered` | 52 | Removed entire file changes containing build products, debug output, temporary files or an absolute symlink. Retained file changes are byte-identical |
| `withheld` | 12 | Only excluded files remained. All 12 submissions received zero credit |
| `no_patch` | 68 | No usable submission recorded |

Scores refer to the original evaluation. Filtered patches have not been re-scored. Treat diffs as untrusted code and inspect them before use.

## Revisions

Compare `hwe_bench_full.jsonl` from [v1.0](https://huggingface.co/datasets/henryen/hwe-bench/resolve/v1.0/hwe_bench_full.jsonl) and [v1.1](https://huggingface.co/datasets/henryen/hwe-bench/resolve/v1.1/hwe_bench_full.jsonl) by repository and PR number. Across 208 revised tasks, 188 test scripts, 50 problem statements and one reference patch changed. Categories overlap. See the [release notes](https://pku-liang.github.io/hwe-bench/v1.1.html) for details.

## Cross-version comparison with fixed submissions

`paired-367.jsonl` compares the same patches under both test versions on the 367 tasks with identical problem statements. For Claude Opus 5.5, we scored the v1.1 leaderboard patches under v1.0. For the other five models, we scored the v1.0 patches under v1.1.

| Model | v1.0 | v1.1 | Fail to pass | Pass to fail |
| --- | ---: | ---: | ---: | ---: |
| Claude Opus 5.5 | 345 | 363 | 18 | 0 |
| Claude Opus 5 | 329 | 354 | 30 | 5 |
| GPT-6.1 Sol | 332 | 356 | 27 | 3 |
| GPT-6 Astra | 330 | 356 | 27 | 1 |
| GPT-6 Sol | 322 | 346 | 27 | 3 |
| GLM 5.3 | 331 | 332 | 18 | 17 |
| Total | 1,989 | 2,107 | 147 | 29 |

| Basis | Rows | Meaning |
| --- | ---: | --- |
| `unchanged` | 1,254 | Original verdict reused with unchanged tests |
| `replay` | 940 | The same patch was evaluated under the other test version |
| `earlier_pass` | 5 | A pass on OpenTitan 10732 carried forward from the earlier test revision |
| `empty_patch` | 2 | Empty submission retained as a failure |
| `protocol_exclusion` | 1 | A run was disqualified for accessing reference material. Exclude this row when measuring test effects |

Of the 940 replays, 146 changed from fail to pass and 28 from pass to fail. OpenTitan 10732 accounted for one additional gain and the protocol exclusion on Rocket Chip 177 for one additional loss.
