# GPU1 Policy + Value, four proposals

Run only top-level start.py. This is inference/evaluation, never training.
The underlying frozen model paths contain gpu0; they are read-only inputs.
Physical execution device is GPU1 (CUDA_VISIBLE_DEVICES=1, logical cuda:0).
No existing task is stopped. If GPU1 lacks free memory, this task fails closed.

37 roots x 3 models x 56 attempts (indices 8 through 63) = 6216.
Same paired seed derivation and frozen evaluators as the pure Policy experiment.
Draw up to four distinct actions without replacement, then test each with local
packing. Score feasible successor states with output['value']; exact ties use
proposal order. All infeasible ends the attempt. No replacement attempts.
Budget-zero successor Value uses the original encoder minus its search-only
early return; budget/features are not fabricated. No MCTS or raw-value ranking.
Full joint packing is not verified.

Default: checks files and frozen inputs only.
--launch: background worker, non-test root smoke for all models, then generation,
ESMFold, monomer gate, Boltz, interface, frozen Reward, grouped statistics.
--resume: same immutable package/manifest; committed stages are verified/skipped.
Do not edit a running package. Uncommitted attempts replay their same seed.

Results: policy_value4_gpu1_v1/statistics under the frozen experiment directory.
Never merge these attempts with the old pure Policy 888 attempts.
All attempts remain denominators; no failed partial sequence salvage.
The four-proposal packing opportunity is a confound for attributing gains solely
to Value. Historical test use remains unknown; only 14 scaffold clusters.
Costs include model-loading time, trajectory time and actual forward/packing
counts; stage logs/receipts accompany prediction work. Setup overhead is not a
GPU FLOP measurement.

Local tests cover controller integrity and selection rules, not real Torch/GPU
execution. The server non-test smoke must pass before formal generation.
