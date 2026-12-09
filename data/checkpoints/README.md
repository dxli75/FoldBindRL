# FoldBindRL paper checkpoints

The manifest identifies eight model files used by the manuscript. Each `.pt` has a matching JSON sidecar with `checkpoint_sha256`; keep both files together and retain their filenames.

| Model | File relative to this directory | Selected generation |
|---|---|---|
| Initial | `initial/0792b7b44a31fb990ba470725a57382dd8f91b2a7bc0dcbd26d9484664760f91.pt` | 0 |
| PDL1 Seed1 Round10 | `trained/623cb34f8ebf2a8fabfd0b9d27d49cdd11a4b0027f1bc7df0faa8d3df947dcc3.pt` | 10 |
| PDL1 CF-off Round10 | `paper/a4ae11d85195f0c628d1a41c75b9aa84831f0a7c797c9eedbb73ec147933321d.pt` | 10 |
| PDL1 packing-train-off Round10 | `paper/8cb580c1fad357b46aa608abcf41f28cedbc72a55d010c5d2258406b931435c5.pt` | 10 |
| PDL1 Seed2 Round10 | `paper/861edffd4a40a6bac02575b20dae766f971de4c2621e4fbed37625f4a1ced065.pt` | 10 |
| PDL1 Seed3 Round10 | `paper/fb3ee3d25d701916397138ffaf63869a6fe8a36d9c2029fc7fcd7e346106a522.pt` | 10 |
| IL7RA Round10 | `paper/493877b114b6ddbd74a0e5d1a58933f1cdb76ab34e45e234cbd94f5f88cebeb1.pt` | 10 |
| HER2 accepted Round02 | `paper/b4cf75267cac96c5266658ef51295cdd1b200657f657aff1931e38f58f854a71.pt` | 2 |

Initial and PD-L1 Seed1 Round10 are the existing example weights. The six other checkpoints cover the independent seeds, training ablations and additional targets. HER2 uses the accepted Round02 checkpoint; subsequent fallback rounds did not replace it. Packing ON/OFF at inference is a generation setting, not a separate trained checkpoint.

Use a selected checkpoint with a deployment for the matching target and roots. From repository root:

```bash
bash code/generate/start.sh start \
  --deployment /absolute/path/to/prepared/deployment \
  --checkpoint "$PWD/data/checkpoints/trained/623cb34f8ebf2a8fabfd0b9d27d49cdd11a4b0027f1bc7df0faa8d3df947dcc3.pt" \
  --roots /absolute/path/to/roots.json \
  --attempt-start 8 --attempts 1 \
  --output-parent /absolute/path/to/results
```

Initial and Seed1 weights were loaded on RTX 4090 in the recorded deployment tests. The additional six files are matched to the historical run records and verified by SHA-256 and sidecar identity. Packaging does not execute new GPU inference. External ESMFold, Boltz-2 and baseline model weights are separate resources, described in `environment/DEPLOYMENT.md` and `paper_data/external_resources.json`.
