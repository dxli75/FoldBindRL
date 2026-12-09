# Generation Mode

Uses the original four-proposal PV4 selection, physical checks, stopping rules, and terminal evaluation. Weights remain frozen; model state is hashed before and after each executed attempt. Checkpoint JSON metadata must accompany its content-addressed .pt file.

```bash
export FOLDBINDRL_PYTHON=/path/to/main/bin/python
bash start.sh prepare --deployment /path/to/prepared/deployment --checkpoint /path/to/checkpoint.pt --root-id ROOT_ID --attempts 1 --output-parent /path/to/results
bash start.sh resume --run /path/printed/by/prepare
```

For multiple roots, replace --root-id with --roots /path/to/roots.json. That JSON is an array of unique root IDs. Every root requires its matching context, design mask, scaffold, and split in the prepared deployment. The entry accepts the original TIER_B_UNVERIFIED_QUERYABLE root type. It preserves split membership.

--attempts selects attempts per root. --attempt-start defaults to 8. --seed selects a base random seed. Omitting --seed retains the historical seed mapping. Each root/attempt has a separate output folder. Completed attempts and stage receipts are reused on resume; use a new run when changing any input.

Use the packaged public resource builder for the supplied single-root example. A multi-root run requires a deployment with all requested resources. This entry does not materialize additional scaffold/context inputs automatically.

RTX 4090 validation (user-reported): two roots, one attempt each, completed generation, monomer evaluation, screening, complex prediction, interface evaluation and reward calculation. Final status was PASS with end_to_end_evaluation_exercised=true, training_executed=false and mcts_executed=false. The test used the PD-L1 Seed1 Round10 checkpoint 623cb34f8ebf2a8fabfd0b9d27d49cdd11a4b0027f1bc7df0faa8d3df947dcc3. The implementation enforces before/after model-state hashes. Individual trajectory records were not independently collected by the packaging host. Mid-run interruption/restart and all-root evaluation success were not established by the transcript. Global joint packing verification remains false.

Keep the original launcher files for resuming older runs: resume verifies the pinned package manifest. Use this updated launcher for new runs.
