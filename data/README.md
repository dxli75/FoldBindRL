# PD-L1 resources

`pdl1_inputs/` supplies the structural context, field, mask, target inputs and frozen evaluation settings for one historical generation example. `checkpoints/` includes the initial and trained model files and matching JSON metadata. `pdl1_example.json` identifies the example.

`pdl1_reference_sequences.csv` contains 27 reference binder sequences and displayed evaluation values from Supplementary Table S3. These are reference outputs, not training data.

Cao coordinates, receptor coordinates, authorized rotamer resources and external predictor weights are obtained separately; see `environment/ISOLATED.md`. No private review archive is required. Do not publish generated private database files or packing caches. This bundle does not provide the full original training dataset or all paper targets/seeds.
