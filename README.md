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

The `gpt5.6-sol` directories provide trajectories, repair patches, and evaluation
results for all 417 cases across six repositories, including 245 OpenTitan cases.

[OpenTitan trajectories](jobs/opentitan/gpt5.6-sol) · [OpenTitan results](results/opentitan/gpt5.6-sol)
