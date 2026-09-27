# HWE-bench Artifacts

This repository stores evaluation artifacts for the HWE-bench.

The current layout is:

```text
jobs/
  <repo>/
    <model>/
      pr-<number>/
        agent/
        verifier/
        manifest.json
        result.json
        trial.log

results/
  <repo>/
    <model>/
      eval/
        final_report.json
      logs/
        run_evaluation.log
        gen_report.log
      eval_workdir/
        <org>/<repo>/evals/pr-<number>/
```

`jobs/` contains the model repair traces and raw patches. The primary patch file
for each case is `verifier/model_patch.diff`.

`results/` contains the evaluator output produced from those patches, including
per-case simulation logs when available.

The original release covers `ibex`, `cva6`, `caliptra`, `rocketchip`, and
`xiangshan`. Its models are `gpt5.4`, `sonnet4.6`, `opus4.6`,
`kimi_k2.5`, `qwen3.6plus`, and `deepseek_v3.2`.


## GPT-5.6 Sol (max)

The `gpt5.6-sol` directories contain all 417 cases from the six benchmark
repositories, including all 245 OpenTitan cases. The original six model
directories above retain their existing five-repository coverage.

This release uses the completed `hwe-full-gpt56-sol-max-codex-417-runtime-ro-clean-20260728`
run: GPT-5.6 Sol, Codex CLI 0.145.0, reasoning effort `max`, and web search disabled.
Each case includes its configuration, result, structured trajectory, native CLI
log, native session JSONL, and original exported repair patch. Available evaluation
reports, test scripts, and simulation logs are included under `results/`.
Thinking/reasoning content is retained.

Host-specific filesystem prefixes are normalized to `/hwe-bench` and `/host-home`.
This only affects publication copies; repair patches are byte-for-byte identical
to the recorded rollout and evaluation patches. Per-case manifests include the
patch SHA256, the agent-start Git commit, and the recorded context window.

| Repository | Cases | Resolved | Nonempty patches | Completed reports |
| --- | ---: | ---: | ---: | ---: |
| ibex | 35 | 32 | 35 | 35 |
| cva6 | 35 | 33 | 35 | 35 |
| caliptra | 16 | 15 | 16 | 16 |
| rocketchip | 32 | 27 | 32 | 32 |
| xiangshan | 54 | 42 | 52 | 52 |
| opentitan | 245 | 184 | 245 | 244 |

The run resolved 333 of 417 cases. Two XiangShan cases have empty patches;
OpenTitan PR1703 retains its original evaluation-error status. Per-repository
`final_report.json` files preserve the original evaluator's nonempty-submission
scope (415 submissions in total); `collection_summary.json` and the per-case
manifests retain all 417 cases. No cases were rerun or rescored for this release.
