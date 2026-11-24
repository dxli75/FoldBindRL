# FoldBindRL: PD-L1 deployment example

FoldBindRL combines a policy/value network, MCTS-assisted training, side-chain feasibility checks, and structural evaluation. Frozen Policy+Value4 generation runs without MCTS.

## Repository layout

- `code/`: core source, scaffold preparation, training, generation, and deployment adapters.
- `data/`: initial/trained checkpoints and metadata, PD-L1 example inputs, and 27 reference sequences.
- `environment/`: environment specifications, resource settings, and deployment instructions.
- `readme_picture/`: framework illustration.
- `LICENSE.md`: copyright reservation and third-party notices.

## Historical example

The example uses Cao scaffold `HHH_ems_03524`, root `ad26bd349ed8047c3e923cc27a2fd517c8bba5837c9ec820a243c4db3cbeef2d`, LOCKED_TEST membership, attempt index 8, and trained checkpoint `623cb34f8ebf2a8fabfd0b9d27d49cdd11a4b0027f1bc7df0faa8d3df947dcc3`.

It runs four mutation steps, ESMFold, monomer filtering, Boltz-2, interface evaluation and reward calculation. It does not run training or MCTS. This is historical replay, not new held-out evidence or a reproduction of all paper results. Global joint side-chain packing is not claimed.

The public-input example passed on the user-operated RTX4090: all six stages executed, with `status=PASS`, `end_to_end_evaluation_exercised=true`, `review_archive_used=false` and `old_deployment_used=false`. The four selected proposal ranks were 1, 0, 1, and 2. Evidence is the user-supplied console transcript, not an independent OS-level file-access trace. See `code/RELEASE_VALIDATION.json`.

## Prepare resources

Use Linux and the three configured environments described in [Deployment](environment/DEPLOYMENT.md). Obtain the Cao scaffold using [these commands](data/CAO_EXAMPLE.md). Prepare the original receptor and authorized rotamer input using [the public example guide](environment/ISOLATED.md).

Copy `environment/isolated.example.json` to a local settings file and fill in explicit paths. `environment/isolated_4090.json` is a convenience preset for the previously tested machine; other users must edit paths. No old FoldBindRL deployment or private review archive is accepted by the example builder.

External inputs are the Cao PDB, normalized PD-L1 receptor, authorized rotamer source or pinned index, ESMFold/Boltz assets, three interpreters, and DSSP resources. Model weights for FoldBindRL itself are included. Structural context, design masks, target configuration, split, and evaluation settings are packaged. Restricted rotamer statistics and cached packing results are not published.

## Run the example

From the repository root, after preparing the environments and settings:

```bash
export FOLDBINDRL_PYTHON=/absolute/path/to/main/environment/bin/python
bash code/prepare/test_public_example.sh /absolute/path/to/settings.json /absolute/path/to/new-test-directory
```

The new test directory must not exist. The script checks the package, builds a new deployment, runs generation and evaluation, and checks recorded input provenance. It writes `build.log`, `prepare.log`, `generation.log`, `run_path.txt`, and `PUBLIC_EXAMPLE_RESULT.json`.

If GPU execution is interrupted, resume the same pinned run:

```bash
run=$(cat /absolute/path/to/new-test-directory/run_path.txt)
bash code/generate/start.sh resume --run "$run"
python code/prepare/check_public_run.py --package "$PWD" --test-root /absolute/path/to/new-test-directory
```

Do not rebuild into an existing deployment or modify a pinned run. A failed preparation has no resumable GPU run; correct the settings and use a new test directory.

## Validation coverage

| Workflow | Reported test result | Scope |
|---|---|---|
| Cao release validation and original audit/index scripts | PASS: 66,808 structures parsed, 25,579 HHH index entries; 17,668 recommended HHH entries | Full-library audit/index on the restored RTX4090 setup; index admission is not receptor-conditioned approval |
| Initial scaffold geometry and receptor-conditioned screening | Single-scaffold geometry test passed; the user also reported completion of the earlier screening test | Earlier restored deployment; no complete receptor-conditioned output report is included in this release |
| Original training transaction | PASS: first 32-root round, parameter update, validation/promotion, and candidate reload | Earlier restored deployment with complete private training inputs; no second round started |
| Packaged frozen-weight generation and evaluation | PASS: generation, monomer prediction, gate, complex prediction, interface, reward | New public-input deployment; no review archive or old deployment used |

These tests cover different entry points and datasets. The successful public generation test does not certify a fresh installation, the complete training dataset, all paper results, or global joint packing. The local database-rebuild option and new receptor-preparation helper were not exercised in this latest GPU test: it used the existing verified index and receptor.

## Test initial scaffold preparation

The original scripts select existing Cao scaffolds; they do not generate a new de novo scaffold library. In the main environment, audit the complete external library and build its HHH index in a separate output directory:

```bash
export PYTHONPATH="$PWD/code/project/src"
scaffolds=/absolute/path/to/scaffolds
audit_root=$(mktemp -d)
python code/project/scripts/data/audit_scaffold_library.py \
  --project-root "$audit_root" --raw-root "$scaffolds" \
  --manifest "$audit_root/scaffold_audit.json" --require-nonempty --write
python code/project/scripts/data/build_hhh_scaffold_index.py \
  --project-root "$audit_root" --manifest "$audit_root/scaffold_audit.json" \
  --scaffold-root "$scaffolds" --write
```

The index manifest is written under `$audit_root/resources/scaffold_library/index/`. Index entries are candidates, not final PD-L1 training starts. Receptor-conditioned querying additionally requires the original target specification, original source receptor, normalized receptor/manifest, patch and working DSSP wrapper. Its full command is in [Deployment instructions](environment/DEPLOYMENT.md#receptor-conditioned-query).

For a small geometry/interface test using a prepared example deployment:

```bash
python code/prepare/test_scaffold.py \
  --project /absolute/path/to/new-test-directory/deployment/project \
  --scaffold-id HHH_ems_03524
```

This runs the original geometry smoke script and writes a separate `entry_tests/scaffold_*` report. It does not certify the full-library screening pipeline or start training. The earlier successful geometry smoke used HHH_ems_00334; the command above uses the scaffold present in the public example and has not been separately rerun for this documentation update.

## Test the training entry point

The training entry follows the original first-round transaction. It requires the complete matching training inputs, initial checkpoint/JSON, split and runtime configuration. **The single LOCKED_TEST generation example is not a training dataset.** Do not relabel it or pass its minimal deployment as the full training source.

With a fully prepared training project, first validate and prepare, then execute or resume:

```bash
export FOLDBINDRL_PYTHON=/absolute/path/to/main/environment/bin/python
bash code/train/start.sh start \
  --source-project /absolute/path/to/complete/training/project \
  --config /absolute/path/to/training/runtime_config.json \
  --output-parent /absolute/path/to/training-tests --prepare-only
# Use the deployment directory printed by preparation:
bash code/train/start.sh resume --deployment /absolute/path/to/printed/deployment
bash code/train/start.sh status --deployment /absolute/path/to/printed/deployment
```

The earlier restored-project test reported `parameter_update_executed=true`, `promotion_executed=true`, `parent_checkpoint_fallback_executed=false`, `next_iteration_eligible=true`, and successful candidate reload. Legacy and production-v2 pointers were not mutated. That test validates the original transaction in its restored setting; this documentation update does not claim the packaged training launcher was newly tested from public inputs alone.

## Scope and outputs

`PASS` with `end_to_end_evaluation_exercised=true` verifies the software chain. It does not establish experimental binding. Normal filtering may produce no terminal candidate; report that outcome rather than changing thresholds. Outputs include trajectories, generated structures, gate decisions, interface metrics and rewards.

The included training source and earlier restored-project training validation are separate from this single historical generation example. This input bundle is not the complete 32-root training dataset. See the deployment guide for training scope. Reference CSV rows are paper reference outputs, not training inputs. Copyright remains reserved.

![Framework](readme_picture/figure1.png)
