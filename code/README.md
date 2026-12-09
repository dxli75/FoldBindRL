# Source and deployment interfaces

`project/` preserves the backed-up implementation and internal directory layout. Use the documented training and generation entry points for deployment.

`train/start.sh` prepares a deployment and executes the first round. `train/train.py` executes the original ten-round plan through a selected absolute round and supports continuation. Each new round uses the previous selected checkpoint; promotion and parent fallback retain their original rules. See `train/README.md`.

`generate/start.sh` exposes frozen Policy+Value4 generation without MCTS, with explicit checkpoint, root list, attempt count and seed options. It preserves packing checks, stopping rules and terminal evaluation. See `generate/GENERATION_MODE.md`. The public example uses its historical LOCKED_TEST root.

`public_path_changes.json` records earlier path adaptations. `source_manifest.json` records earlier source assembly; use `SHA256SUMS.txt` for current file checksums. Historical nested documentation describes its original deployment; the root README contains current commands.

Prepare the documented external resources and matching training or generation inputs before execution. Runtime validation includes the first round and continuation through round 2, and the reported single-root and two-root generation evaluations on RTX 4090.
