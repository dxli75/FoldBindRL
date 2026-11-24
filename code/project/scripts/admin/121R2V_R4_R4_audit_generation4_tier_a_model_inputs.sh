#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
OUT=/tmp/a_x
VERIFIED_SHA=9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89
MANIFEST="$OUT/121R2V_R4_R4_generation4_tier_a_model_inputs.txt"
BUNDLE="$OUT/121R2V_R4_R4_generation4_tier_a_model_inputs.tar.gz"
cd "$PROJECT"

mapfile -t verified < <(find cache -type f -name "$VERIFIED_SHA.json" -print)
[[ ${#verified[@]} -eq 1 ]] || { printf 'GENERATION4_VERIFIED_MATCH_COUNT=%s\n' "${#verified[@]}" >&2; exit 146; }

mapfile -t refs < <(rg -l --fixed-strings "$VERIFIED_SHA" cache runs configs scripts src 2>/dev/null | sort -u)
files=("${verified[0]}")
for p in "${refs[@]}"; do
  [[ -f "$p" ]] || continue
  case "$p" in
    *.json|*.py|*.sh|*.csv) files+=("$p") ;;
  esac
done

# Deduplicate and keep this diagnostic bundle bounded.
mapfile -t unique < <(printf '%s\n' "${files[@]}" | awk '!seen[$0]++')
selected=()
for p in "${unique[@]}"; do
  size=$(stat -c '%s' "$p")
  if (( size <= 25000000 )); then selected+=("$p"); fi
done

{
  printf 'STAGE_121R2V_R4_R4_STATUS=PASS\n'
  printf 'SOURCE_PROCESSING=READ_ONLY_GENERATION4_INPUT_AUDIT\n'
  printf 'GENERATION4_VERIFIED_CONTEXT=%s\n' "${verified[0]}"
  printf 'REFERENCE_FILE_COUNT=%s\n' "${#refs[@]}"
  printf 'BUNDLED_FILE_COUNT=%s\n' "${#selected[@]}"
  printf 'OLD_ACTIVE_MODEL_COMPATIBILITY_BRIDGE_REJECTED=true\n'
  printf 'GPU_REQUIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'NEXT_STAGE=121R2V_R4_R5_BUILD_NATIVE_GENERATION4_MODEL_INPUTS\n'
  printf '\nFILES\n'
  sha256sum "${selected[@]}"
} > "$MANIFEST"

tar -czf "$BUNDLE" "${selected[@]}"
sha256sum "$BUNDLE" > "$BUNDLE.sha256"
cat "$MANIFEST"
printf 'BUNDLE=%s\n' "$BUNDLE"
printf 'BUNDLE_SHA256=%s\n' "$(sha256sum "$BUNDLE" | awk '{print $1}')"
