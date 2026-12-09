# FoldBindRL paper data

Historical data for *FoldBindRL: Scaffold–Pose-Conditioned Reinforcement Learning for Target-Directed Protein Binder Design*. The deposit covers Figures 1–6, Tables 1–6 and Supplementary Tables S1–S3. Figure 1 is a method schematic; its image and implementation are in the code repository. [The figure/table map](results/figure_table_map.csv) locates the experimental records for each other item.

## Get the data

The result tables, provenance, analysis helpers, checkpoints and [three structure archives](structures/README.md) are tracked in this repository. Clone the repository, or download all three ZIP files from `paper_data/structures/`. From repository root, verify the ZIP checksums and extract all three:

```bash
(cd paper_data/structures && sha256sum -c SHA256SUMS.txt)
for part in paper_data/structures/FoldBindRL_structures_part{01,02,03}.zip; do
  unzip -n "$part" -d .
done
python code/prepare/verify_paper_data.py --repository "$PWD" \
  --output /absolute/path/to/checks/file_verification.json
```

The three archives are independent ZIPs with distinct scientific payloads; extract each one rather than concatenating them. Together they supply all 5,957 coordinate/confidence files. Each archive also includes the same three AF3 terms, use-notice and attribution documents. The directory layout and data correspondence tables are unchanged. Archive sizes and individual download links are listed in `structures/README.md`.

## Files and cohorts

| Location | Contents |
|---|---|
| `results/sources/` | Historical seed, method, ablation, multi-target and source-environment records, including failures |
| `results/supplementary/` | Machine-readable supplementary tables, attempt evidence and statistical definitions |
| `results/published_tables.json` | Numerical manuscript tables used for the offline comparison |
| `results/candidate_structure_links.csv` | 3,086 method–sequence identities linked to AF3 and repacked complexes |
| `results/Figure6_structure_records.json` | 73 parent and 58 high-confidence generated-attempt records, linked to 125 distinct complexes |
| `results/joint_cohort_confidence_links.json` | 237 joint-pass rows linked to their confidence/PAE files |
| `results/figure5/` | Selected polar contacts and historical interaction audit for the Figure 5 candidate |
| `results/protocols/` | Generation/run settings, training windows, per-round training reports, splits and Rosetta metric bindings |
| `results/inputs/` | Restored derived geometric contexts, target descriptions, fields and available PD-L1 masks/root portfolio; manifest maps each original artifact to a local file |
| `results/original_evaluations/` | Recovered original reward reports and attempt records supporting historical-version distinctions |
| `structures/af3/` | 2,917 distinct predicted complexes used by the retained analyses |
| `structures/rosetta/` | 2,823 distinct historical fixed-backbone repacked complexes for the Table 5 cohort |
| `structures/af3_confidence/` | 217 distinct confidence files for the joint-pass PAE analysis |
| `cao_scaffolds.csv` | 67 result-linked Cao scaffold IDs, relative paths and SHA-256 values |
| `external_resources.json` | Receptor PDB and external baseline model download locations and historical hashes |

The Table 5 cohort contains 3,086 within-method unique sequences and 2,823 distinct AF3 complexes across methods. Additional Figure 6 complexes account for the larger total coordinate count. Failed attempts remain in the attempt-level records; they are not assigned fabricated coordinates.

## Recompute the reported statistics

Python 3.10 or later is sufficient for the file verification and table calculations. Run from repository root and write reports outside `paper_data`:

```bash
python code/prepare/recompute_paper_tables.py \
  --paper-data paper_data --output /absolute/path/to/checks/statistics
```

The script recomputes Tables 2–6, checks the supplementary table values, reconciles Figure 6 chart counts, and enumerates the S1 equal-scaffold bootstrap. It writes CSV summaries and `numeric_reconciliation_summary.json`. The release check matched all 977 comparisons, including 3,499 terminal-attempt metric joins.

For coordinate-based contact, sequence, pLDDT and PAE checks, install NumPy and run:

```bash
python -m pip install numpy
python code/prepare/recheck_paper_geometry.py \
  --paper-data paper_data --output /absolute/path/to/checks/geometry.json
```

This independently checks 1,946 coordinate-derived values for Figure 6 and the joint-pass cohort against the deposited records. It reads the predictions; it does not run a predictor or recompute Rosetta energies. Energy and surface-area values remain bound to the original repacked structure and evaluation records.

## Statistical definitions

- An allocated attempt remains in the yield denominator even if generation or a structural gate failed. Conditional mean reward uses `PASS_REWARD_READY` records; yield-weighted reward divides their reward sum by all allocated attempts.
- Seed and multi-target experiments keep their original reward authority. The matched method benchmark and harmonized snapshots remain separately identified; [historical differences](results/supplementary/Historical_reward_version_differences.csv) must not be silently pooled.
- Independent training comparisons use Initial and Seeds 1–3, each with 530 matched attempts. These are three independently trained models sharing the initial model.
- Table 5 deduplicates exact sequences within each method, preserving attempt multiplicities and all strict-screen failures. Joint pass is AF3 ipTM >0.80, binder mean C-alpha pLDDT >90 and Rosetta global separation energy <-8 REU.
- Table 6 further requires at least 14 of 18 PD-L1 patch residues contacted. Interchain heavy-atom distance <=5 angstrom defines contact. Its 131 rows are method–sequence identities; the full joint-pass set has 237 rows. The Trained subset is 27 rows (Table S3), with 21 high-patch rows.
- Figure 6 retains repeated terminal-attempt occurrences. It uses 10 PD-L1, 53 IL7RA and 10 HER2 AF3-repredicted parent complexes. These predictions differ from the original rigid scaffold placements.
- Patch symmetric iPAE is averaged across the two directions for each contacting patch–binder residue pair, then summarized by the linear 95th percentile. Signed area-normalized energy is `100 * deltaG_sep / deltaSASA` per structure; Table 6 reports the median of those per-structure values.
- S1 uses root-paired differences averaged within each of six scaffolds, with equal scaffold weights and all 6^6 ordered bootstrap samples. S2 uses within-root component medians and then equal-root means. See [statistical methods](results/supplementary/STATISTICAL_METHODS.md).

## Structure and source identities

The filenames of compressed structures and confidence files are SHA-256 values of their **uncompressed** contents. [structure_files.csv](results/structure_files.csv) records both sizes; `SHA256SUMS.txt` verifies the deposited file bytes. `candidate_structure_links.csv`, `Figure6_structure_records.json` and `joint_cohort_confidence_links.json` use paths relative to this directory.

Original records retain historical absolute paths as provenance. Use the relative-path correspondence files to find the deposited assets. `results/source_files.json` identifies the unchanged source files. `results/duplicate_aliases.json` records byte-identical result aliases.

```bash
gzip -dk paper_data/structures/af3/STRUCTURE_SHA256.cif.gz
```

The Figure 5 example is scaffold `HHH_ems_03958`, root `a97fbdb1d6e4175ade47a26de322c72bcf8b94c2f42424a2f352eef4c6aef96c`, attempt 10. Exact sequence, predicted/repacked hashes and properties are in its [provenance record](results/sources/outputs/manuscript/supplementary_tables_audit_20261025/Figure5_candidate_provenance.json).

## Initial inputs and weights

Use [CAO_SOURCES.md](CAO_SOURCES.md) to obtain the exact source scaffolds and extract their initial sequences. The helper was tested on all 67 listed structures and checks each hash before writing. Original Cao library PDB files are obtained from the upstream release. Receptor IDs 4ZQK, 3DI2 and 3MZW, exact hashes, selected chains, residue mappings and patch settings are recorded in `external_resources.json` and the Table 1 environment evidence. A newer upstream byte representation must be checked rather than relabeled with the historical hash.

The restored Context files and historical configurations describe original geometry and experiment settings. Their historical paths identify dependencies; configure a runtime deployment with the preparation tools in the [main README](../README.md). Authorized rotamer data and external model assets are obtained from their providers.

The [checkpoint guide](../data/checkpoints/README.md) maps all eight FoldBindRL weights to their experiments. Initial and Seed1 are the existing example models; six additional binaries supply the other paper models. Every checkpoint and matching original JSON was verified by SHA-256. HER2 uses the accepted Round02 model.

## Sources and reuse

Cao et al., *Design of protein-binding proteins from the target structure alone*, Nature 605, 551–560 (2022), [doi:10.1038/s41586-022-04654-9](https://doi.org/10.1038/s41586-022-04654-9). Receptor structures come from the [Protein Data Bank](https://www.rcsb.org/). Generated sequences, model predictions and evaluation values are study results with their original scaffold and model provenance retained.

Original Cao coordinates, rotamer database contents, AF3 model parameters, PyRosetta binaries and external baseline weights are not redistributed in this deposit. Their providers' terms apply to obtaining and using those resources. AF3 outputs and substantially derived material, including PyRosetta-repacked AF3 complexes, remain subject to the [AlphaFold 3 Output Terms of Use](structures/AF3_OUTPUT_TERMS_OF_USE.md). The [data notice](structures/AF3_DATA_NOTICE.md) describes the files, modifications and required attribution; retain the accompanying [Legally Binding Terms of Use](structures/Legally_Binding_Terms_of_Use.txt) when sharing these outputs. Their public availability does not grant unrestricted reuse. Repository software copyright notices are in [LICENSE.md](../LICENSE.md) and do not override these third-party terms.

AF3 citation: Abramson, J. et al. Accurate structure prediction of biomolecular interactions with AlphaFold 3. *Nature* (2024). [doi:10.1038/s41586-024-07487-w](https://doi.org/10.1038/s41586-024-07487-w).
