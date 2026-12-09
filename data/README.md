# Data and checkpoints

`pdl1_inputs/` contains the context, field, design mask, target settings and frozen evaluation inputs for the supplied historical PD-L1 generation example. `pdl1_example.json` identifies that example. See [the main README](../README.md) for preparation and execution commands.

`checkpoints/manifest.json` lists eight paper models and their exact file hashes. Each binary is accompanied by its original JSON metadata. See [checkpoint selection](checkpoints/README.md).

`pdl1_reference_sequences.csv` contains the 27 trained PD-L1 sequences and displayed values from Supplementary Table S3. The complete attempt records, other targets/seeds, structure-level metrics and coordinate mappings are in [paper_data](../paper_data/README.md). Use its full-precision source tables for statistical recomputation.

Obtain Cao source structures with the [scaffold extraction instructions](../paper_data/CAO_SOURCES.md). Receptor identifiers, residue mappings and original file hashes are supplied with the paper data. Configure external model assets and the authorized rotamer resource using [the environment guide](../environment/DEPLOYMENT.md).
