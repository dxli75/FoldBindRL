# Training continuation

Run from the repository root using the main Linux Python environment. First prepare a complete training deployment with `code/train/start.sh start --prepare-only`, as documented in the root README. Its original ten-window plan, matching training resources and initial checkpoint are required.

```bash
python code/train/train.py --deployment /absolute/path/to/deployment --until-round 2 --check-only
python -u code/train/train.py --deployment /absolute/path/to/deployment --until-round 2
# Continue through the end of the original ten-round plan:
python -u code/train/train.py --deployment /absolute/path/to/deployment --until-round 10
```

`--until-round` is an absolute stop round (1–10), not a number of extra rounds. Repeat the execution command to resume; completed rounds and reusable stages are retained. Keep code, configuration and inputs unchanged. Use Ctrl+C to interrupt, allow the process to exit, then resume with the same deployment. Do not run concurrent launchers on one deployment.

Every new round reads `checkpoints/CURRENT.json` and binds the selected checkpoint as its parent for search and training. Promotion selects the new candidate; fallback retains the parent. Existing in-progress rounds retain their recorded parent. The entry validates checkpoint hashes and round-to-round parent links, and checks cumulative fragment counts. It retains the original algorithms and ten-window schedule.

The deployment-level `TRAINING_MODE_RESULT.json` records the final selected checkpoint and round links. Per-round state, logs and cumulative manifests remain under the run root specified by `deployment.json`. The older `STATUS.json` belongs to the first-round launcher and is not the continuation summary.

RTX 4090 user-reported validation: continuation from completed round 1 through round 2 passed, with parameter updates, promotion and stopping at round 2. The reported selected checkpoint was `3a07872444d20cdb8f38be921b12a915f8ec8a05a2b33c0356d05a288bc8f8f5`. Rounds 3–10 and a mid-round interruption/restart were not exercised by that transcript. The continuation entry checks checkpoint bytes; it does not add a GPU reload step.
