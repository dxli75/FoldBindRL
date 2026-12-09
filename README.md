# FoldBindRL

FoldBindRL combines a policy/value network with Monte Carlo tree search (MCTS), side-chain feasibility checks, and structure-based evaluation for protein binder design. The workflow consists of scaffold preparation, MCTS-assisted training, and frozen-weight candidate generation followed by ESMFold and Boltz-2 evaluation.

This repository provides the FoldBindRL implementation, eight paper checkpoints, manuscript data, and a PD-L1 generation example using the Cao scaffold `HHH_ems_03524`.

![FoldBindRL framework](readme_picture/figure1.png)

## Repository structure

```text
FoldBindRL/
├── code/
│   ├── project/              # Core implementation and configurations
│   ├── prepare/              # Resource and scaffold preparation
│   ├── train/                # Training launcher
│   ├── generate/             # Generation and evaluation launcher
│   ├── runtime_adapters/     # External model adapters
│   └── path_patch/           # Deployment path compatibility
├── data/
│   ├── checkpoints/          # Initial and trained model weights
│   └── pdl1_inputs/          # PD-L1 example inputs
├── paper_data/               # Manuscript results and structure correspondence
├── environment/              # Environment and resource configuration
├── readme_picture/           # README illustrations
├── LICENSE.md
└── README.md
```

Main directories and entry points are shown above.

## 1. Set up the environments

Use Linux with an NVIDIA GPU. Configure separate Python environments for FoldBindRL, ESMFold, and Boltz-2. Environment specifications and setup details are in [the deployment guide](environment/DEPLOYMENT.md).

Activate the FoldBindRL environment and run these commands from the repository root:

```bash
python -m pip install --no-deps -e code/project
python -m pip check
python -c 'import torch; print(torch.__version__, torch.cuda.is_available())'
export FOLDBINDRL_PYTHON="$(command -v python)"
```

The examples below use `python` from this main environment. Replace `/absolute/path/to/...` with your local paths.

## 2. Prepare external resources

| Resource | Preparation |
|---|---|
| Cao scaffold library | Follow [Cao example preparation](data/CAO_EXAMPLE.md) to download or extract the example scaffold |
| PD-L1 receptor | Prepare the 4ZQK source structure using the command below |
| Rotamer library | Obtain the authorized BBDep2010 resource and configure its source or matching index as described in [resource preparation](environment/ISOLATED.md) |
| ESMFold | Prepare its Python environment and the three model files listed in the deployment guide |
| Boltz-2 | Prepare its Python environment, `boltz2_conf.ckpt`, `boltz2_aff.ckpt`, and molecular resources |
| DSSP | Prepare `mkdssp`, `mmcif_pdbx.dic`, and `components.cif` |

Extract the example from an existing Cao library:

```bash
python code/prepare/prepare_cao_example.py \
  --library /absolute/path/to/Cao/scaffolds \
  --destination /absolute/path/to/prepared/scaffolds
```

Prepare the receptor in a new directory:

```bash
python code/prepare/prepare_receptor_example.py \
  --source /absolute/path/to/4ZQK.pdb \
  --destination /absolute/path/to/new/receptor-preparation
```

Copy the resource settings template and edit its paths:

```bash
cp environment/isolated.example.json /absolute/path/to/settings.json
```

Set `scaffold_root` to the directory containing `HHH_ems/HHH_ems_03524.pdb`, and `receptor` to the normalized PDB printed by the receptor preparation script. Fill in the interpreter, model-cache, rotamer, and DSSP paths. For an authorized raw rotamer library, replace the `rotamer_database` entry with `rotamer_source`; the preparation script builds its local index.

## 3. Prepare and screen initial scaffolds

For full-library preparation, audit the Cao library and build its HHH index:

```bash
export PYTHONPATH="$PWD/code/project/src"
scaffolds=/absolute/path/to/Cao/scaffolds
audit_root=$(mktemp -d)

python code/project/scripts/data/audit_scaffold_library.py \
  --project-root "$audit_root" --raw-root "$scaffolds" \
  --manifest "$audit_root/scaffold_audit.json" --require-nonempty --write

python code/project/scripts/data/build_hhh_scaffold_index.py \
  --project-root "$audit_root" --manifest "$audit_root/scaffold_audit.json" \
  --scaffold-root "$scaffolds" --write
```

The index manifest is saved to `$audit_root/resources/scaffold_library/index/hhh_scaffold_index_manifest.json`. Continue with the [receptor-conditioned query](environment/DEPLOYMENT.md#receptor-conditioned-query), using the target specification, normalized receptor, design patch, scaffold index, and DSSP entry point. The target specification defines the length, topology, pose-search, and selection settings.

To check an individual scaffold against a prepared target deployment:

```bash
python code/prepare/test_scaffold.py \
  --project /absolute/path/to/prepared/project \
  --scaffold-id HHH_ems_00334
```

Use a scaffold present in that project's library. The command prints the report location under `entry_tests/scaffold_*`.

## 4. Run training

Prepare a training project containing the complete matching training inputs and runtime configuration. The training launcher reads:

- Source, scripts, configurations, resources, and predictor wrappers.
- Training roots, scaffold/pose contexts, design masks, interaction fields, and the training/validation split.
- Rotamer index, geometry audit, and configured packing artifacts.
- The initial checkpoint and its JSON metadata under `checkpoints/mcts_policy_value/`.

The initial checkpoint supplied in `data/checkpoints/initial/` is:

```text
0792b7b44a31fb990ba470725a57382dd8f91b2a7bc0dcbd26d9484664760f91.pt
```

The generation example inputs and the complete training inputs are prepared separately. See [training setup](environment/DEPLOYMENT.md#training) for the expected project configuration.

Prepare the training run:

```bash
bash code/train/start.sh start \
  --source-project /absolute/path/to/prepared/training/project \
  --config /absolute/path/to/training/runtime_config.json \
  --output-parent /absolute/path/to/training-runs \
  --prepare-only
```

The command prints `DEPLOYMENT: ...`. Use that directory to execute the first training round:

```bash
bash code/train/start.sh resume \
  --deployment /absolute/path/to/printed/deployment
```

Use the same `resume` command after interruption. View the current result with:

```bash
bash code/train/start.sh status \
  --deployment /absolute/path/to/printed/deployment
```

The launcher executes the original first-round transaction, including search, evaluation, training-data compilation, parameter updates, validation, checkpoint selection, and GPU reload. It saves the summary in `STATUS.json` and the reload result in `reload.json`. The reports identify the selected checkpoint and stage outputs.

### Execute successive rounds and resume

Use the prepared deployment with the original ten-round plan:

```bash
python code/train/train.py --deployment /absolute/path/to/printed/deployment --until-round 2 --check-only
python -u code/train/train.py --deployment /absolute/path/to/printed/deployment --until-round 2
# Continue through round 10:
python -u code/train/train.py --deployment /absolute/path/to/printed/deployment --until-round 10
```

Repeat the execution command to resume. `--until-round` specifies the absolute final round, from 1 to 10. Each new round uses the preceding round's selected checkpoint: the promoted candidate or the retained parent after fallback. The original training and cumulative-data rules are unchanged. Read `TRAINING_MODE_RESULT.json` in the deployment directory for continuation results; `STATUS.json` above reports the first-round launcher only. See [the continuation guide](code/train/README.md) for inputs, interruption and validation details.

## 5. Run frozen-weight generation and evaluation

The supplied generation example uses scaffold `HHH_ems_03524`, historical LOCKED_TEST root `ad26bd349ed8047c3e923cc27a2fd517c8bba5837c9ec820a243c4db3cbeef2d`, attempt index 8, and this trained checkpoint:

```text
data/checkpoints/trained/623cb34f8ebf2a8fabfd0b9d27d49cdd11a4b0027f1bc7df0faa8d3df947dcc3.pt
```

Its matching JSON metadata and structural inputs are included. The example executes policy/value-guided generation with live side-chain checks, then evaluates eligible candidates with ESMFold, monomer screening, Boltz-2, interface metrics, and reward calculation.

Run the complete example with your resource settings and a new output directory:

```bash
bash code/prepare/test_public_example.sh \
  /absolute/path/to/settings.json \
  /absolute/path/to/new-generation-run
```

The script creates the deployment, prepares a pinned run, and executes the stages in order. The output directory must be new.

To resume after interruption:

```bash
run=$(cat /absolute/path/to/new-generation-run/run_path.txt)
bash code/generate/start.sh resume --run "$run"
python code/prepare/check_public_run.py \
  --package "$PWD" \
  --test-root /absolute/path/to/new-generation-run
```

Keep the run's code, configuration, and inputs unchanged when resuming. Use a new output directory when changing settings.

### Configure single-root or multi-root PV4 generation

Use a prepared deployment containing the requested scaffolds, contexts, design masks and split records. The public example builder prepares the supplied example; additional roots require their corresponding resources. Choose a checkpoint with its matching JSON sidecar.

```bash
# Single root:
bash code/generate/start.sh start \
  --deployment /absolute/path/to/deployment \
  --checkpoint /absolute/path/to/checkpoint.pt \
  --root-id ad26bd349ed8047c3e923cc27a2fd517c8bba5837c9ec820a243c4db3cbeef2d \
  --attempt-start 8 --attempts 1 \
  --output-parent /absolute/path/to/results

# Multiple roots: roots.json is a JSON array of distinct, existing root IDs.
bash code/generate/start.sh start \
  --deployment /absolute/path/to/deployment \
  --checkpoint /absolute/path/to/checkpoint.pt \
  --roots /absolute/path/to/roots.json \
  --attempt-start 8 --attempts 1 \
  --output-parent /absolute/path/to/results

# Resume the RUN path printed by the launcher:
bash code/generate/start.sh resume --run /absolute/path/to/printed/run
```

`--attempts` applies to each root. Use `--seed INTEGER` to set a base seed, or omit it to retain historical seed mapping. Replace `start` with `prepare` for input preparation without GPU execution. PV4 retains its four-proposal selection and physical constraints, freezes the network and runs terminal evaluation for eligible candidates. Results include `RUN.json`, `generation/attempts.json`, per-attempt trajectories, `reward/report.json` and `STATUS.json`. See [Generation Mode](code/generate/GENERATION_MODE.md).

Two-root execution with the paper PD-L1 Seed1 Round10 checkpoint passed on RTX 4090 according to the supplied terminal log. No training or MCTS was executed. Keep the previous launcher for older pinned runs; use the updated package to create new runs.

### Generation outputs

| File or directory | Contents |
|---|---|
| `build.log` | Resource preparation and input checks |
| `prepare.log` | Generation setup and run location |
| `generation.log` | Stage execution log |
| `run_path.txt` | Path to the generation run |
| `PUBLIC_EXAMPLE_RESULT.json` | Overall example result |
| Run directory | Mutation trajectories, structural predictions, screening results, interface metrics, and rewards |
| Run `reward/report.json` | Reward summary |

A completed evaluation reports `status=PASS` and `end_to_end_evaluation_exercised=true`. If screening removes all candidates, inspect the trajectory and gate reports to see the rejection reasons. For execution errors, inspect the corresponding stage logs.

## Tested workflows

The following results were reported on the RTX4090 deployment:

| Workflow | Result |
|---|---|
| Cao library audit and indexing | 66,808 structures parsed; 25,579 HHH index entries |
| Initial scaffold screening | Single-scaffold geometry test passed; receptor-conditioned screening completion reported |
| Training | First 32-root round and GPU reload passed; continuation through round 2 passed with parameter updates, promotion, parent-link checks and stopping at the requested round. |
| Public generation example | Generation, ESMFold, monomer screening, Boltz-2, interface evaluation, and reward calculation passed |

Training and scaffold-screening tests used the prepared training deployment. The generation test used the packaged example inputs and configured external resources. Detailed test coverage is recorded in `code/RELEASE_VALIDATION.json`.

## Paper data and model weights

The [paper data guide](paper_data/README.md) maps Figures 1–6, Tables 1–6 and Tables S1–S3 to the historical attempt records, structure-level measurements and molecular structures. It includes independent PD-L1 seeds, method comparisons, ablations, IL7RA/HER2 experiments, and AF3/PyRosetta analyses. Failed attempts and repeated-sequence counts are retained with their original statistical definitions.

[Eight FoldBindRL checkpoints](data/checkpoints/README.md) are identified in `data/checkpoints/manifest.json`: Initial; PD-L1 Seeds 1–3 Round10; CF-off Round10; Packing-train-off Round10; IL7RA Round10; and the accepted HER2 Round02 model. Select a weight with its JSON sidecar and a matching target/root deployment using the Generation Mode commands above.

The three [structure archives](paper_data/structures/README.md) are stored in this repository. Clone the repository or download all three archives, then run from the repository root:

```bash
for part in paper_data/structures/FoldBindRL_structures_part{01,02,03}.zip; do
  unzip -n "$part" -d .
done
python code/prepare/verify_paper_data.py --repository "$PWD" \
  --output /absolute/path/to/checks/files.json
python code/prepare/recompute_paper_tables.py \
  --paper-data paper_data --output /absolute/path/to/checks/statistics
python code/prepare/recheck_paper_geometry.py \
  --paper-data paper_data --output /absolute/path/to/checks/geometry.json
```

The geometry check uses NumPy. File and statistics checks use the Python standard library. Original Cao inputs are acquired using the [scaffold manifest and extraction commands](paper_data/CAO_SOURCES.md). Receptor and external baseline model identifiers are in `paper_data/external_resources.json`. The tables, eight checkpoints and all three structure archives are available in the repository; extracting the three archives prepares the coordinate files used by the analysis scripts.

## Data and licensing

`data/pdl1_reference_sequences.csv` contains 27 reference PD-L1 binder sequences and evaluation values from Supplementary Table S3. See [the data guide](data/README.md) for the input and output files.

Consult `LICENSE.md` for code terms and the original providers for third-party resource licenses. Keep authorized rotamer resources and locally generated database files in your local resource directories.

AF3 predictions, confidence outputs and substantially derived structures/measurements are distributed under the [AlphaFold 3 Output Terms of Use](paper_data/structures/AF3_OUTPUT_TERMS_OF_USE.md). See [AF3 attribution and modifications](paper_data/structures/AF3_DATA_NOTICE.md) for the required citation and the distinction between original AF3 predictions and PyRosetta-repacked derivatives. Each structure ZIP includes the applicable notices; retain them when sharing these outputs. Public access does not grant unrestricted reuse.
