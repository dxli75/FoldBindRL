#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
OUT=/tmp/a_x
BUNDLE="$OUT/121R2V_R1_mixed_tier_wave_data_bindings.tar.gz"
MANIFEST="$OUT/121R2V_R1_mixed_tier_wave_data_bindings.txt"

cd "$PROJECT"

required=(
  cache/generation4_mixed_tier_wave_schedules/650f263759fef4a09df7d86afb9235f20795d6d49adf6abd21d381b0be395aae.json
  cache/generation4_mixed_tier_wave_activations/8c099ee217fbe42395b70c801c9a39c48a16651250fcdddb826b33f30d277ca5.json
  cache/generation4_mixed_tier_wave_activations/4ede5d2fe31e5db28172886cfde92e37aaa687c2bb9e58ba7cfa500c6b414966.json
  cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json
  cache/generation4_queryable_mcts_contexts/06205b99e897761b740ddd33160d049b696bc3346929bf69ab5cece02058ef6c.json
  scripts/diagnostics/run_generation4_mixed_tier_gpu_canary.py
  scripts/admin/121R2S_patch_queryable_provider_and_launch_mixed_tier_gpu_canary.sh
  scripts/admin/121R2S_R4_repair_normalized_view_binding_and_resume.sh
  configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json
)

for path in "${required[@]}"; do
  [[ -f "$path" ]] || { printf 'MISSING=%s\n' "$PROJECT/$path" >&2; exit 143; }
done

{
  printf 'STAGE_121R2V_R1_STATUS=PASS\n'
  printf 'SOURCE_PROCESSING=READ_ONLY_BINDING_AUDIT\n'
  printf 'GPU_REQUIRED=false\n'
  printf 'SEARCH_EXECUTED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'NEXT_STAGE=121R2V_EXECUTE_RESUMABLE_MIXED_TIER_GPU_WAVE_CANARY\n'
  printf '\nSHA256\n'
  sha256sum "${required[@]}"
} > "$MANIFEST"

tar -czf "$BUNDLE" "${required[@]}"
sha256sum "$BUNDLE" > "$BUNDLE.sha256"

cat "$MANIFEST"
printf 'BUNDLE=%s\n' "$BUNDLE"
printf 'BUNDLE_SHA256=%s\n' "$(sha256sum "$BUNDLE" | awk '{print $1}')"
