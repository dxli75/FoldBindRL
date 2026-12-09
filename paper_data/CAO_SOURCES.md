# Cao scaffold provenance and preparation

Source: Cao et al., Design of protein-binding proteins from the target structure alone, Nature 605, 551–560 (2022). https://doi.org/10.1038/s41586-022-04654-9

Official library: https://files.ipd.uw.edu/pub/robust_de_novo_design_minibinders_2021/supplemental_files/scaffolds.tar.gz

`cao_scaffolds.csv` lists 67 distinct scaffold identifiers found in the selected manuscript result records. Paths and hashes were checked against the locally restored Cao release. This is a result-linked scaffold list, not a claim of complete training-library coverage. No original Cao PDB files are bundled here.

Download and unpack the official library, then run from the FoldBindRL repository root in the main environment (Python standard library):

```bash
python code/prepare/extract_paper_cao.py \
  --library /absolute/path/to/scaffolds \
  --manifest paper_data/cao_scaffolds.csv \
  --destination /absolute/path/to/prepared-paper-scaffolds
```

The library directory contains family folders such as HHH_ems. The helper checks every PDB SHA-256, copies the selected structures, and extracts initial sequences to initial_scaffolds.fasta. It does not modify the library or perform prediction. Existing different destination files cause an error.

FoldBindRL-generated sequences and evaluation results retain scaffold, root and attempt provenance. Original scaffold identities are attributed to Cao et al.; generated candidate structures must be distinguished from the original library coordinates.
