# Public-input historical replay

## Inputs and provenance

`build_isolated.py` reads only packaged source/input files and explicit external paths. It does not read a private review archive or an old deployment. Historical paths retained inside immutable source documents are provenance, not runtime lookup paths.

The original selected source context is absent from the historical verified-context alias map. The original provider already handles it using its source-context fallback and live side-chain queries. The builder creates an empty alias inventory, explicitly declaring zero precomputed verified contexts. It does not invent feasible actions or bypass packing. Original sampling, stopping, physical thresholds and evaluation settings remain unchanged. Provider/artifact fingerprints can change because local metadata changes.

## Cao scaffold

Use `code/prepare/prepare_cao_example.py` as described in `data/CAO_EXAMPLE.md`. Set `scaffold_root` to the directory containing `HHH_ems/HHH_ems_03524.pdb`.

## Receptor

Acquire the original 4ZQK PDB from the RCSB entry https://www.rcsb.org/structure/4ZQK (download endpoint https://files.rcsb.org/download/4ZQK.pdb), or use your verified existing copy. This historical example checks source SHA256 `e0514bc4c74cd1a2fbcb22e023893bf0d69e7b3bab796dbb7fa0acb7b96fa8ad` and normalized SHA256 `c4d98de0a99f010e60e0330fec9695dc8c7076a822266f5a47b4ec6a81dc2e30`.

```bash
python code/prepare/prepare_receptor_example.py --source /path/to/4ZQK.pdb --destination /new/path/receptor-preparation
```

Set `receptor` to the printed normalized PDB. The helper calls the original receptor normalization code and checks its result. It does not replace the packaged target manifest or patch. If upstream bytes change, stop and investigate the mismatch.

## Authorized rotamer resource

Obtain BBDep2010 Simple-18 default-5% resources under the provider's authorization: https://dunbrack.fccc.edu/lab/bbdep2010 . No restricted library is bundled.

Choose exactly one setting:

- `rotamer_database`: an existing historical SQLite index with SHA256 `0244282c05ecab9f232a359571e5bc1b27e6fd02f2af09efb98eb28b03e8c3cb`.
- `rotamer_source`: an authorized `ALL.bbdep.rotamers.lib` file or a supported archive containing it. Remove `rotamer_database` when using this option.

For the source option the builder invokes the original parser and `BBDepIndexBuilder`, requires normalized statistics SHA256 `bb15209e2e5f7974667434d461f1a01e23c96478f1c96751a26637b61bc8ba3e`, then generates local index metadata. It accepts a different SQLite byte hash only when built locally from these verified statistics. Generated restricted files remain under the new deployment's `private_generated/`; never upload that directory or the generated run caches.

The builder also generates a local Biopython geometry audit and queries the index through the original provider. Old probability summaries and packing caches are unnecessary for this source-context replay.

## External predictors

Set `esmfold_python`, `esmfold_hub`, `boltz_python`, `boltz_entry`, `boltz_cache`, `dssp_binary`, `dssp_dictionary`, and `dssp_resources` to existing installations. `dssp_resources` contains `components.cif`; `dssp_dictionary` points to the actual `mmcif_pdbx.dic` file. The builder creates wrappers in the new project. External model assets are not downloaded during this test.

## Verification

Run `code/prepare/test_public_example.sh` as shown in the root README. Preparation verifies hashes, real rotamer queries and source-context geometry. GPU stages verify actual generation and downstream evaluation. `check_public_run.py` checks pinned paths against package, new deployment and declared external resources. This is a recorded-provenance check, not an operating-system file-access trace.

The public-input revision passed on the user-operated RTX4090 with all stages executed and no review archive or old deployment reported by the input-provenance check. It used the existing verified database and receptor. The raw-library rebuild option, receptor helper, fresh environment installation and full training remain separate validation tasks.
