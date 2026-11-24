# Source and deployment interfaces

`project/` preserves the backed-up implementation and internal directory layout. Historical scripts may contain original server paths; do not run arbitrary historical launchers as public defaults.
`train/` and `generate/` expose explicit deployment arguments; `public_path_changes.json` records path-only changes. `source_manifest.json` describes the earlier source assembly, not the current package checksums. Use `SHA256SUMS.txt` for current bytes.
The original training launcher executes one 32-root round, not the entire paper training schedule. The generation launcher preserves Policy+Value4 without MCTS, original packing gates and stopping rules. It uses a TRAIN root for deployment testing, not a held-out benchmark.
Nested historical READMEs document the original 4090 machine. The top-level README is authoritative for release invocation. Private data and matching checkpoints are external prerequisites.
