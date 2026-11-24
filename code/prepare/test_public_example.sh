#!/usr/bin/env bash
# Existing configured environments are used; no old deployment or review input is accepted.
set -euo pipefail
package=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
python=${FOLDBINDRL_PYTHON:?Set FOLDBINDRL_PYTHON to the main environment Python}
settings=${1:?Usage: test_public_example.sh settings.json new-test-directory}
test_root=${2:?Specify a new test directory}
test ! -e "$test_root"
mkdir -p "$test_root"
test_root=$(cd "$test_root" && pwd)
cd "$package"
sha256sum --quiet -c code/SHA256SUMS.txt
export PYTHONDONTWRITEBYTECODE=1
export CUDA_VISIBLE_DEVICES=0
unset PYTHONPATH
"$python" code/prepare/build_isolated.py --settings "$settings" \
  --destination "$test_root/deployment" 2>&1 | tee "$test_root/build.log"
env FOLDBINDRL_PYTHON="$python" bash code/generate/start.sh prepare \
  --deployment "$test_root/deployment" \
  --checkpoint "$package/data/checkpoints/trained/623cb34f8ebf2a8fabfd0b9d27d49cdd11a4b0027f1bc7df0faa8d3df947dcc3.pt" \
  --attempts 1 --output-parent "$test_root/results" 2>&1 | tee "$test_root/prepare.log"
run=$("$python" - "$test_root/results" <<'PY'
from pathlib import Path
import sys
paths=list(Path(sys.argv[1]).glob('policy_value4_*'))
assert len(paths)==1, paths
print(paths[0])
PY
)
printf '%s\n' "$run" > "$test_root/run_path.txt"
env FOLDBINDRL_PYTHON="$python" bash code/generate/start.sh resume \
  --run "$run" 2>&1 | tee "$test_root/generation.log"
"$python" code/prepare/check_public_run.py --package "$package" --test-root "$test_root"
