# AlphaFold 3 data: terms, attribution and modifications

The FoldBindRL manuscript deposit includes AlphaFold 3 (AF3) predictions and related or substantially derived information. Their use and further distribution are subject to the [AlphaFold 3 Output Terms of Use](AF3_OUTPUT_TERMS_OF_USE.md) and the accompanying [Legally Binding Terms of Use](Legally_Binding_Terms_of_Use.txt). These third-party terms apply independently of the copyright notice for original FoldBindRL software.

## Data covered and modifications

| Deposited material | Origin and processing |
|---|---|
| `af3/*.cif.gz` (2,917 files) | Historical AF3 complex predictions. The original CIF bytes, embedded AF3 attribution and terms notices are preserved. SHA-256-based filenames and lossless gzip/ZIP packaging were applied for the deposit. |
| `af3_confidence/*.json.gz` (217 files) | Historical AF3 confidence/PAE output. Original JSON bytes are preserved, with SHA-256-based filenames and lossless packaging. |
| `rosetta/*.pdb.gz` (2,823 files) | Historical fixed-backbone PyRosetta-repacked structures derived from AF3 complexes. Side-chain packing/atom representation and the file format differ from the AF3 output; these are modified derivatives, not unmodified AF3 predictions. |
| AF3-derived measurements in manuscript tables | AF3 confidence values and downstream geometry, interface, and Rosetta evaluation measurements linked to the predictions and repacked structures. These are computational results. |

The original/derivative correspondence and file hashes are recorded in `paper_data/results/candidate_structure_links.csv`, `structure_files.csv`, `Figure6_structure_records.json` and `joint_cohort_confidence_links.json`. Historical processing settings are in `paper_data/results/protocols/`. Original and harmonized statistical definitions remain separate in the data guide. Experimental binding measurements are not inferred from these predictions.

This notice update changes no coordinate, confidence, result-table or checkpoint bytes. Each of the three structure ZIPs includes the same three notice documents so that a separately downloaded archive retains the terms and attribution. Scientific payloads remain disjoint between archives.

## Required citation

Abramson, J. et al. Accurate structure prediction of biomolecular interactions with AlphaFold 3. *Nature* (2024). [doi:10.1038/s41586-024-07487-w](https://doi.org/10.1038/s41586-024-07487-w).

## Reuse

Read the complete official terms before reuse or further distribution. They include non-commercial-use and organization-eligibility restrictions, restrictions on training similar biomolecular structure-prediction models, and notice, attribution and modification-disclosure requirements. Public availability does not remove these restrictions. Preserve these notices with redistributed AF3 output or derivatives. The repository does not grant an overriding license for this material.

The deposited eight FoldBindRL checkpoints are distinct from AF3 model parameters. AF3 model parameters and PyRosetta software/database distributions are obtained from their providers and are not included in these structure archives. Other material retains its applicable source terms.

## Official terms copy

- Official source: https://github.com/google-deepmind/alphafold3/blob/main/OUTPUT_TERMS_OF_USE.md
- Official file's Last Modified field: 2024-11-09.
- Download verified on: 2026-12-09.
- Unmodified copied file: `AF3_OUTPUT_TERMS_OF_USE.md`.
- SHA-256: `7ab1c4ef16a8fe88db3ccef813a5e28dec63b1e2d336876e5ae60b6d6b4686b8`.

The official terms specify which version applies to a given output. This document identifies the distributed copy and does not replace the official terms.
