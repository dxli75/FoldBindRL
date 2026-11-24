# Deployment and Execution Guide

## Environments

Use Linux and a compatible NVIDIA GPU. Keep main, ESMFold, and Boltz-2 dependencies in separate environments. Reported RTX4090 versions:

| Environment | Versions |
|---|---|
| main | Python 3.10.19; torch 2.9.1; NumPy 2.2.6; Biopython 1.86 |
| ESMFold | Python 3.10.19; torch 2.2.2 / CUDA 12.1; NumPy 1.24.4; fair-esm 2.0.0 |
| Boltz-2 | Python 3.11.15; torch 2.11.0+cu128; NumPy 1.26.4; boltz 2.2.1 |

Historical specifications are under each environment's `historical/` directory. They may contain obsolete editable-install paths and are not verified fresh-machine lockfiles. Do not blindly install entries pointing to the old server.

```bash
python -m pip install --no-deps -e code/project
python -m pip check
python -c 'import torch; print(torch.__version__, torch.cuda.is_available())'
```

A complete clean-install dependency recipe remains unfinished. Record actual environment versions and GPU drivers when testing.

## External resources

- ESMFold: https://github.com/facebookresearch/esm
- OpenFold: https://github.com/aqlaboratory/openfold ; tested commit 4b41059694619831a7db195b7e0988fc4ff3a307. The restored build used C++17 with compatible CUDA compilation tools.
- Boltz: https://github.com/jwohlwend/boltz
- Boltz assets: https://huggingface.co/boltz-community/boltz-2
- DSSP: https://github.com/PDB-REDO/dssp
- Cao scaffold archive: https://files.ipd.uw.edu/pub/robust_de_novo_design_minibinders_2021/supplemental_files/scaffolds.tar.gz

ESMFold requires esmfold_3B_v1.pt, esm2_t36_3B_UR50D.pt, and esm2_t36_3B_UR50D-contact-regression.pt. The tested Boltz setup uses boltz2_conf.ckpt, boltz2_aff.ckpt, and mols resources. These are not an MSA database.

Acquire rotamer resources under the provider's authorization; do not redistribute them in this repository. Verify downloaded assets against their provenance. Links above identify sources, not a guarantee of current network availability.

Extract mols on a Linux-native filesystem: NUL.pkl may be unsupported on Windows/shared filesystems. Preserve it rather than deleting it.

The tested DSSP 4.4.11 setup requires mmcif_pdbx.dic and components.cif. Its wrapper changes to the components resource directory and supplies --mmcif-dictionary. This version does not support --components. Inspect interpreter and resource paths in historical wrappers before reuse.

## Runtime inputs

Training requires a restored project containing source, scripts, configurations, resources, deployment_tools, configured cache artifacts, and the initial checkpoint/JSON pair.

For the historical generation example, the public builder creates deployment/runtime_config.json and deployment/project from packaged inputs and explicit resources. Follow ISOLATED.md and the root README; no restored project or review archive is needed for that example.

The complete raw-input-to-training-dataset chain remains separate from the packaged generation example. The 27 reference sequences cannot replace training inputs.

## Scaffold auditing and indexing

In the main environment, from the repository root:

```bash
export PYTHONPATH="$PWD/code/project/src"
scaffolds=/path/to/scaffolds
test_root=$(mktemp -d)
python code/project/scripts/data/audit_scaffold_library.py \
 --project-root "$test_root" --raw-root "$scaffolds" \
 --manifest "$test_root/scaffold_audit.json" --require-nonempty --write
python code/project/scripts/data/build_hhh_scaffold_index.py \
 --project-root "$test_root" --manifest "$test_root/scaffold_audit.json" \
 --scaffold-root "$scaffolds" --write
```

Outputs include an audit, index manifest, JSONL, and SQLite index. These two steps alone do not create receptor-conditioned training inputs. Further original preparation scripts remain under code/project/scripts/data; their complete fresh-install orchestration is unfinished.

## Receptor-conditioned query

After the audit/index step, use a complete prepared target project. `target_project` must contain the source receptor required by the original specification as well as the normalized receptor, target manifest, patch and DSSP wrapper. The minimal generated example may not contain the original source PDB; prepare that explicitly before this query. `--write` creates query artifacts, so use a dedicated test project.

```bash
target_project=/absolute/path/to/prepared/target-test-project
python code/project/scripts/data/query_target_conditioned_hhh.py \
 --project-root "$target_project" \
 --spec "$PWD/code/project/configs/targets/pdl1_generic_v1.yaml" \
 --manifest "$target_project/resources/targets/pdl1_generic_v1/manifests/target_manifest.json" \
 --patch "$target_project/resources/target_patches/pdl1_generic_v1/design_patch.yaml" \
 --index-manifest "$audit_root/resources/scaffold_library/index/hhh_scaffold_index_manifest.json" \
 --scaffold-root "$scaffolds" \
 --mkdssp "$target_project/deployment_tools/mkdssp" --write
```

Use the original selection settings in the specification. Audit/index PASS alone does not mean this query passed, nor does a query output alone establish that all training-start dependencies have been materialized. The README distinguishes earlier reported tests from this release's public generation validation.

## Training

```bash
export FOLDBINDRL_PYTHON="$(command -v python)"
bash code/train/start.sh start \
 --source-project /path/to/restored/project \
 --config /path/to/runtime_config.json \
 --output-parent /path/to/training_runs --prepare-only
bash code/train/start.sh resume --deployment /path/to/printed/deployment
```

Preparation does not train. Resume executes the original first 32-root round, not all ten paper rounds. Preserve the training/validation split. Outputs include transaction reports, candidate weights, metadata, and reload checks.

## Generation and resumption

See the root README for generation commands. `prepare` can replace `start` to validate inputs without inference, followed by `resume --run`. Internal stage scripts depend on the run manifest and previous outputs; do not launch them out of order.

PASS with end_to_end_evaluation_exercised=true indicates the chain completed, not experimentally validated binding. COMPLETE_NO_ELIGIBLE_CANDIDATES and COMPLETE_MONOMER_FILTERED are normal filtering outcomes. FAILED requires inspecting the stage log.

Resume verifies code, input, and checkpoint fingerprints. Do not move or modify an active run; use a new output directory for changed settings. Clean-machine deployment, all paper targets/seeds, and global joint packing remain outside the verified scope.
