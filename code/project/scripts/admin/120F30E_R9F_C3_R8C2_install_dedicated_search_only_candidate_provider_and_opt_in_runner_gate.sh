#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/$CANDIDATE_SHA.pt"
ACTIVE_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
ACTIVE_PT="$PROJECT/checkpoints/mcts_policy_value/$ACTIVE_SHA.pt"

R7_REPORT="$LOG_ROOT/120F30E_R9F_C3_R7_independent_audit_weighted_geometry_sgd_candidate.json"
R8C0_REPORT="$LOG_ROOT/120F30E_R9F_C3_R8C0_R2_search_checkpoint_adapter_contract.json"
R8C1_REPORT="$LOG_ROOT/120F30E_R9F_C3_R8C1_minimal_dedicated_search_only_candidate_provider_boundary.json"

NEW_MODULE="$PROJECT/src/foldbindrl/model/search_only_candidate_policy_value_provider.py"
RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
EXPECTED_RUNNER_SHA="c56bed318ac2597e213ca8cfb6f0c10b4b74434934d8c12a2f573ba143b3a695"

ACTIVE_PROVIDER="$PROJECT/src/foldbindrl/model/active_policy_value_provider.py"
BOOTSTRAP_PROVIDER="$PROJECT/src/foldbindrl/model/bootstrap_value_provider.py"
MODEL_SOURCE="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
PACKING_EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
RESUMABLE_WAVE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
GPU3_RUNTIME="$PROJECT/src/foldbindrl/mcts/gpu3_wave_runtime.py"

REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/$LEDGER_SHA.json"
WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/$WAVE2_SHA.json"

AUTHORITY_ROOT="$PROJECT/cache/search_only_candidate_authorities"

STAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_ROOT="$LOG_ROOT/120F30E_R9F_C3_R8C2_backup_$STAMP"
WORK_ROOT="$LOG_ROOT/120F30E_R9F_C3_R8C2_work_$STAMP"
REPORT="$LOG_ROOT/120F30E_R9F_C3_R8C2_install_search_only_candidate_provider.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R8C2_install_search_only_candidate_provider.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R8C2_install_search_only_candidate_provider.log"

mkdir -p "$BACKUP_ROOT" "$WORK_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

RUNNER_BACKUP="$BACKUP_ROOT/run_gpu3_packing_puct_search.py.bak"
NEW_MODULE_CREATED=false
AUTHORITY_CREATED=false
AUTHORITY_PATH=""

rollback() {
  set +e
  if [ -f "$RUNNER_BACKUP" ]; then
    cp -f "$RUNNER_BACKUP" "$RUNNER"
  fi
  if [ "$NEW_MODULE_CREATED" = true ]; then
    rm -f "$NEW_MODULE"
  fi
  if [ "$AUTHORITY_CREATED" = true ] && [ -n "$AUTHORITY_PATH" ]; then
    rm -f "$AUTHORITY_PATH"
  fi
  set -e
}

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  rollback
  echo "STAGE_120F30E_R9F_C3_R8C2_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "BACKUP_ROOT=$BACKUP_ROOT"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"
[ ! -e "$NEW_MODULE" ] || fail 120 "SEARCH_ONLY_PROVIDER_MODULE_ALREADY_EXISTS"

sha256sum "$RUNNER" | grep -q "^$EXPECTED_RUNNER_SHA " || fail 120 "SEARCH_RUNNER_SHA_DIFFERS"
sha256sum "$CANDIDATE" | grep -q "^$CANDIDATE_SHA " || fail 120 "CANDIDATE_SHA_DIFFERS"
sha256sum "$ACTIVE_PT" | grep -q "^$ACTIVE_SHA " || fail 120 "ACTIVE_CHECKPOINT_SHA_DIFFERS"
sha256sum "$REGISTRY" | grep -q "^$EXPECTED_REGISTRY_SHA " || fail 120 "REGISTRY_SHA_DIFFERS"
sha256sum "$LEDGER" | grep -q "^$LEDGER_SHA " || fail 120 "LEDGER_SHA_DIFFERS"
sha256sum "$WAVE2" | grep -q "^$WAVE2_SHA " || fail 120 "WAVE2_SHA_DIFFERS"

for path in "$ACTIVE_PROVIDER" "$BOOTSTRAP_PROVIDER" "$MODEL_SOURCE" "$PACKING_EXECUTOR" \
            "$RESUMABLE_WAVE" "$GPU3_RUNTIME" "$R7_REPORT" "$R8C0_REPORT" "$R8C1_REPORT"
do
  [ -f "$path" ] || fail 120 "REQUIRED_FILE_MISSING:$path"
done

cp -p "$RUNNER" "$RUNNER_BACKUP" || fail 120 "RUNNER_BACKUP_FAILED"

IMMUTABLE_BEFORE="$WORK_ROOT/immutable_before.sha256"
sha256sum "$ACTIVE_PROVIDER" "$BOOTSTRAP_PROVIDER" "$MODEL_SOURCE" "$PACKING_EXECUTOR" \
          "$RESUMABLE_WAVE" "$GPU3_RUNTIME" "$ACTIVE_PT" "$REGISTRY" "$LEDGER" "$WAVE2" \
          > "$IMMUTABLE_BEFORE" || fail 120 "IMMUTABLE_SHA_CAPTURE_FAILED"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$CANDIDATE" "$CANDIDATE_SHA" "$ACTIVE_SHA" \
"$R7_REPORT" "$R8C0_REPORT" "$R8C1_REPORT" "$RUNNER" "$EXPECTED_RUNNER_SHA" \
"$WORK_ROOT" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import json
import sys
from pathlib import Path

import torch

project=Path(sys.argv[1]).resolve()
candidate_path=Path(sys.argv[2]).resolve()
candidate_sha=sys.argv[3]
active_sha=sys.argv[4]
r7_path=Path(sys.argv[5]).resolve()
r8c0_path=Path(sys.argv[6]).resolve()
r8c1_path=Path(sys.argv[7]).resolve()
runner_path=Path(sys.argv[8]).resolve()
expected_runner_sha=sys.argv[9]
work=Path(sys.argv[10]).resolve()

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

def canonical_bytes(obj:dict)->bytes:
    return (json.dumps(obj,sort_keys=True,separators=(",",":"),ensure_ascii=False)+"\n").encode("utf-8")

def state_fingerprint(state):
    h=hashlib.sha256()
    for name in sorted(state):
        t=state[name].detach().cpu().contiguous()
        h.update(name.encode()); h.update(b"\0")
        h.update(str(t.dtype).encode()); h.update(b"\0")
        h.update(json.dumps(list(t.shape)).encode()); h.update(b"\0")
        h.update(t.numpy().tobytes(order="C")); h.update(b"\0")
    return h.hexdigest()

if sha(runner_path)!=expected_runner_sha:
    raise SystemExit("RUNNER_SHA_DIFFERS_DURING_BUILD")
if sha(candidate_path)!=candidate_sha:
    raise SystemExit("CANDIDATE_SHA_DIFFERS_DURING_BUILD")

r7=json.loads(r7_path.read_text(encoding="utf-8"))
r8c0=json.loads(r8c0_path.read_text(encoding="utf-8"))
r8c1=json.loads(r8c1_path.read_text(encoding="utf-8"))

if r7.get("status")!="PASS" or r7.get("candidate_sha256")!=candidate_sha:
    raise SystemExit("R7_AUTHORITY_DIFFERS")
if r8c0.get("status")!="PASS":
    raise SystemExit("R8C0_NOT_PASS")
if r8c1.get("classification") != (
    "MINIMAL_DEDICATED_SEARCH_ONLY_CANDIDATE_PROVIDER_BOUNDARY_CONFIRMED_"
    "PRODUCTION_LOADER_CAN_REMAIN_UNCHANGED"
):
    raise SystemExit("R8C1_BOUNDARY_DIFFERS")

candidate=torch.load(candidate_path,map_location="cpu",weights_only=False)
if candidate.get("contract")!="packing-action-geometry-sgd-warmup-candidate-v1":
    raise SystemExit("CANDIDATE_CONTRACT_DIFFERS")
if candidate.get("parent_checkpoint_sha256")!=active_sha:
    raise SystemExit("CANDIDATE_PARENT_DIFFERS")
state=candidate.get("model_state_dict")
if not isinstance(state,dict):
    raise SystemExit("CANDIDATE_MODEL_STATE_MISSING")

state_fp=state_fingerprint(state)
if state_fp!=r8c1.get("candidate",{}).get("model_state_fingerprint"):
    raise SystemExit("CANDIDATE_STATE_FP_DIFFERS")

authority={
    "contract":"validated-search-only-candidate-authority-v1",
    "candidate_checkpoint_sha256":candidate_sha,
    "candidate_model_state_fingerprint":state_fp,
    "parent_active_checkpoint_sha256":active_sha,
    "r7_independent_audit_sha256":sha(r7_path),
    "r8c0_adapter_contract_audit_sha256":sha(r8c0_path),
    "r8c1_boundary_audit_sha256":sha(r8c1_path),
    "search_only":True,
    "production_mcts_eligible":False,
    "production_rl_training_eligible":False,
    "promotion_eligible":False,
}
authority_bytes=canonical_bytes(authority)
authority_sha=hashlib.sha256(authority_bytes).hexdigest()
authority_tmp=work/f"{authority_sha}.authority.json"
authority_tmp.write_bytes(authority_bytes)

provider_code = r'''from __future__ import annotations

from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
from typing import Any

import torch

from .packing_aware_policy_value import PackingAwarePolicyValueNetwork


SEARCH_ONLY_CANDIDATE_PROVIDER_ID = "validated-search-only-candidate-policy-value-provider-v1"
SEARCH_ONLY_CANDIDATE_AUTHORITY_CONTRACT = "validated-search-only-candidate-authority-v1"
PACKING_ACTION_WARMUP_CANDIDATE_CONTRACT = "packing-action-geometry-sgd-warmup-candidate-v1"


class SearchOnlyCandidateProviderError(RuntimeError):
    pass


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _canonical_bytes(value: dict[str, Any]) -> bytes:
    return (
        json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
        + "\n"
    ).encode("utf-8")


def candidate_model_state_fingerprint(state: dict[str, torch.Tensor]) -> str:
    h = hashlib.sha256()
    for name in sorted(state):
        tensor = state[name]
        if not torch.is_tensor(tensor):
            raise SearchOnlyCandidateProviderError(
                f"candidate state entry is not a tensor: {name}"
            )
        tensor = tensor.detach().cpu().contiguous()
        h.update(name.encode("utf-8")); h.update(b"\0")
        h.update(str(tensor.dtype).encode("utf-8")); h.update(b"\0")
        h.update(json.dumps(list(tensor.shape)).encode("utf-8")); h.update(b"\0")
        h.update(tensor.numpy().tobytes(order="C")); h.update(b"\0")
    return h.hexdigest()


def _read_authority(path: Path) -> dict[str, Any]:
    if not path.is_file() or path.suffix != ".json":
        raise SearchOnlyCandidateProviderError(
            "candidate authority must be an existing .json file"
        )
    authority = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(authority, dict):
        raise SearchOnlyCandidateProviderError(
            "candidate authority is not a JSON object"
        )
    observed = hashlib.sha256(_canonical_bytes(authority)).hexdigest()
    if path.stem != observed:
        raise SearchOnlyCandidateProviderError(
            "candidate authority filename and canonical content SHA256 differ"
        )
    return authority


@dataclass(slots=True)
class SearchOnlyCandidatePolicyValueProvider:
    model: PackingAwarePolicyValueNetwork
    authority: dict[str, Any]
    checkpoint_path: Path
    authority_path: Path
    device: torch.device

    provider_id = SEARCH_ONLY_CANDIDATE_PROVIDER_ID

    @classmethod
    def load(
        cls,
        checkpoint: str | Path,
        *,
        authority: str | Path,
        device: str | torch.device = "cpu",
    ) -> "SearchOnlyCandidatePolicyValueProvider":
        checkpoint_path = Path(checkpoint).resolve()
        authority_path = Path(authority).resolve()

        if not checkpoint_path.is_file() or checkpoint_path.suffix != ".pt":
            raise SearchOnlyCandidateProviderError(
                "candidate checkpoint must be an existing .pt file"
            )
        checkpoint_sha = _sha256_file(checkpoint_path)
        if checkpoint_path.stem != checkpoint_sha:
            raise SearchOnlyCandidateProviderError(
                "candidate checkpoint filename and content SHA256 differ"
            )

        authority_object = _read_authority(authority_path)
        if (
            authority_object.get("contract") != SEARCH_ONLY_CANDIDATE_AUTHORITY_CONTRACT
            or authority_object.get("candidate_checkpoint_sha256") != checkpoint_sha
            or authority_object.get("search_only") is not True
            or authority_object.get("production_mcts_eligible") is not False
            or authority_object.get("production_rl_training_eligible") is not False
            or authority_object.get("promotion_eligible") is not False
        ):
            raise SearchOnlyCandidateProviderError(
                "candidate search-only authority semantics differ"
            )

        payload = torch.load(checkpoint_path, map_location="cpu", weights_only=False)
        if not isinstance(payload, dict):
            raise SearchOnlyCandidateProviderError(
                "candidate checkpoint payload is not a dictionary"
            )
        if payload.get("contract") != PACKING_ACTION_WARMUP_CANDIDATE_CONTRACT:
            raise SearchOnlyCandidateProviderError(
                "candidate checkpoint contract differs"
            )
        if (
            payload.get("parent_checkpoint_sha256")
            != authority_object.get("parent_active_checkpoint_sha256")
        ):
            raise SearchOnlyCandidateProviderError(
                "candidate parent checkpoint and authority differ"
            )

        state = payload.get("model_state_dict")
        if not isinstance(state, dict):
            raise SearchOnlyCandidateProviderError("candidate model state is missing")
        observed_fp = candidate_model_state_fingerprint(state)
        if observed_fp != authority_object.get("candidate_model_state_fingerprint"):
            raise SearchOnlyCandidateProviderError(
                "candidate model-state fingerprint and authority differ"
            )

        model = PackingAwarePolicyValueNetwork()
        model.load_state_dict(state, strict=True)
        loaded_fp = candidate_model_state_fingerprint(model.state_dict())
        if loaded_fp != observed_fp:
            raise SearchOnlyCandidateProviderError(
                "loaded candidate model-state fingerprint differs"
            )

        resolved_device = torch.device(device)
        model.to(resolved_device).eval()
        return cls(
            model=model,
            authority=authority_object,
            checkpoint_path=checkpoint_path,
            authority_path=authority_path,
            device=resolved_device,
        )

    @property
    def readiness(self) -> dict[str, Any]:
        return {
            "provider_id": self.provider_id,
            "learned_policy_ready": True,
            "search_only_candidate": True,
            "search_only_mcts_closure_eligible": True,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "promotion_eligible": False,
        }

    def predict(self, batch: Any) -> dict[str, torch.Tensor]:
        with torch.inference_mode():
            return self.model(batch.to(self.device))


def load_search_only_candidate_policy_value_provider(
    checkpoint: str | Path,
    *,
    authority: str | Path,
    device: str | torch.device = "cpu",
) -> SearchOnlyCandidatePolicyValueProvider:
    return SearchOnlyCandidatePolicyValueProvider.load(
        checkpoint,
        authority=authority,
        device=device,
    )
'''

provider_tmp=work/"search_only_candidate_policy_value_provider.py"
provider_tmp.write_text(provider_code,encoding="utf-8")
ast.parse(provider_code,filename=str(provider_tmp))

runner_text=runner_path.read_text(encoding="utf-8")
lines=runner_text.splitlines(keepends=True)
anchors=[i for i,line in enumerate(lines) if '.add_argument("--checkpoint"' in line]
if len(anchors)!=1:
    raise SystemExit(f"CHECKPOINT_ARG_ANCHOR_COUNT_DIFFERS:{len(anchors)}")
idx=anchors[0]
line=lines[idx]
prefix=line.split(".add_argument",1)[0]
lines.insert(idx+1, prefix + '.add_argument("--search-only-candidate-authority", type=Path)\n')
runner_text="".join(lines)

loader_anchor='        provider = load_production_policy_value_provider(args.checkpoint, device="cuda:0")'
if runner_text.count(loader_anchor)!=1:
    raise SystemExit(f"PRODUCTION_LOADER_ANCHOR_COUNT_DIFFERS:{runner_text.count(loader_anchor)}")

replacement='''        if args.search_only_candidate_authority is not None:
            from foldbindrl.model.search_only_candidate_policy_value_provider import (
                load_search_only_candidate_policy_value_provider,
            )
            provider = load_search_only_candidate_policy_value_provider(
                args.checkpoint,
                authority=args.search_only_candidate_authority,
                device="cuda:0",
            )
        else:
            provider = load_production_policy_value_provider(
                args.checkpoint,
                device="cuda:0",
            )'''
runner_text=runner_text.replace(loader_anchor,replacement,1)

runner_tmp=work/"run_gpu3_packing_puct_search.py"
runner_tmp.write_text(runner_text,encoding="utf-8")
ast.parse(runner_text,filename=str(runner_tmp))

manifest={
    "candidate_state_fingerprint":state_fp,
    "authority_sha256":authority_sha,
    "authority_tmp":str(authority_tmp),
    "provider_tmp":str(provider_tmp),
    "provider_sha256":sha(provider_tmp),
    "runner_tmp":str(runner_tmp),
    "runner_sha256":sha(runner_tmp),
}
(work/"build_manifest.json").write_text(
    json.dumps(manifest,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)
print(json.dumps(manifest,sort_keys=True))
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "R8C2_BUILD_OR_PATCH_PREFLIGHT_FAILED"
fi

MANIFEST="$WORK_ROOT/build_manifest.json"
[ -f "$MANIFEST" ] || fail 120 "BUILD_MANIFEST_MISSING"

PROVIDER_TMP="$WORK_ROOT/search_only_candidate_policy_value_provider.py"
RUNNER_TMP="$WORK_ROOT/run_gpu3_packing_puct_search.py"
AUTHORITY_SHA="$("$PYTHON" - "$MANIFEST" <<'PY'
import json,sys
print(json.load(open(sys.argv[1],encoding="utf-8"))["authority_sha256"])
PY
)"
AUTHORITY_TMP="$WORK_ROOT/$AUTHORITY_SHA.authority.json"
AUTHORITY_PATH="$AUTHORITY_ROOT/$AUTHORITY_SHA.json"

"$PYTHON" -m py_compile "$PROVIDER_TMP" "$RUNNER_TMP" >>"$LOG" 2>&1 \
  || fail 120 "GENERATED_PYTHON_COMPILE_FAILED"

mkdir -p "$(dirname "$NEW_MODULE")" "$AUTHORITY_ROOT" \
  || fail 120 "INSTALL_DIRECTORY_CREATE_FAILED"

cp -p "$PROVIDER_TMP" "$NEW_MODULE" || fail 120 "SEARCH_ONLY_PROVIDER_INSTALL_FAILED"
NEW_MODULE_CREATED=true

cp -p "$RUNNER_TMP" "$RUNNER" || fail 120 "SEARCH_RUNNER_PATCH_INSTALL_FAILED"

if [ -e "$AUTHORITY_PATH" ]; then
  cmp -s "$AUTHORITY_TMP" "$AUTHORITY_PATH" || fail 120 "AUTHORITY_CONTENT_ADDRESS_COLLISION"
else
  cp -p "$AUTHORITY_TMP" "$AUTHORITY_PATH" || fail 120 "AUTHORITY_INSTALL_FAILED"
  AUTHORITY_CREATED=true
fi

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$CANDIDATE" "$CANDIDATE_SHA" "$AUTHORITY_PATH" "$R8C1_REPORT" \
"$NEW_MODULE" "$RUNNER" "$RUNNER_BACKUP" "$REPORT" "$DETAILS" \
>>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import inspect
import json
import sys
from pathlib import Path
import torch

project=Path(sys.argv[1]).resolve()
candidate_path=Path(sys.argv[2]).resolve()
candidate_sha=sys.argv[3]
authority_path=Path(sys.argv[4]).resolve()
r8c1_path=Path(sys.argv[5]).resolve()
module_path=Path(sys.argv[6]).resolve()
runner_path=Path(sys.argv[7]).resolve()
runner_backup=Path(sys.argv[8]).resolve()
report_path=Path(sys.argv[9]).resolve()
details_path=Path(sys.argv[10]).resolve()

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

from foldbindrl.model.search_only_candidate_policy_value_provider import (
    SEARCH_ONLY_CANDIDATE_PROVIDER_ID,
    SearchOnlyCandidatePolicyValueProvider,
    candidate_model_state_fingerprint,
)

r8c1=json.loads(r8c1_path.read_text(encoding="utf-8"))
expected_fp=r8c1["candidate"]["model_state_fingerprint"]

provider=SearchOnlyCandidatePolicyValueProvider.load(
    candidate_path,
    authority=authority_path,
    device="cpu",
)

readiness=provider.readiness
expected_readiness={
    "provider_id":SEARCH_ONLY_CANDIDATE_PROVIDER_ID,
    "learned_policy_ready":True,
    "search_only_candidate":True,
    "search_only_mcts_closure_eligible":True,
    "production_mcts_eligible":False,
    "production_rl_training_eligible":False,
    "promotion_eligible":False,
}
if readiness!=expected_readiness:
    raise SystemExit("PROVIDER_READINESS_DIFFERS")

loaded_fp=candidate_model_state_fingerprint(provider.model.state_dict())
if loaded_fp!=expected_fp:
    raise SystemExit("LOADED_MODEL_STATE_FP_DIFFERS")

payload=torch.load(candidate_path,map_location="cpu",weights_only=False)
for name,tensor in payload["model_state_dict"].items():
    if not torch.equal(tensor.detach().cpu(),provider.model.state_dict()[name].detach().cpu()):
        raise SystemExit(f"LOADED_MODEL_STATE_TENSOR_DIFFERS:{name}")

predict_source=inspect.getsource(SearchOnlyCandidatePolicyValueProvider.predict)
if "torch.inference_mode" not in predict_source:
    raise SystemExit("PROVIDER_PREDICT_NOT_INFERENCE_MODE")

runner_text=runner_path.read_text(encoding="utf-8")
backup_text=runner_backup.read_text(encoding="utf-8")
ast.parse(runner_text,filename=str(runner_path))
if '--search-only-candidate-authority' not in runner_text:
    raise SystemExit("RUNNER_OPT_IN_CLI_MISSING")
if "load_search_only_candidate_policy_value_provider" not in runner_text:
    raise SystemExit("RUNNER_CANDIDATE_LOADER_WIRING_MISSING")
if "else:\n            provider = load_production_policy_value_provider(" not in runner_text:
    raise SystemExit("RUNNER_DEFAULT_PRODUCTION_LOADER_PATH_MISSING")
if "--search-only-candidate-authority" in backup_text:
    raise SystemExit("RUNNER_BACKUP_ALREADY_CONTAINED_CANDIDATE_GATE")

authority=json.loads(authority_path.read_text(encoding="utf-8"))
if authority.get("candidate_checkpoint_sha256")!=candidate_sha:
    raise SystemExit("AUTHORITY_CANDIDATE_SHA_DIFFERS")
if authority.get("candidate_model_state_fingerprint")!=expected_fp:
    raise SystemExit("AUTHORITY_STATE_FP_DIFFERS")

report={
    "stage":"120F30E_R9F_C3_R8C2",
    "status":"PASS",
    "classification":"DEDICATED_SEARCH_ONLY_CANDIDATE_PROVIDER_AND_OPT_IN_RUNNER_GATE_INSTALLED_CPU_PREFLIGHT_PASSED",
    "provider":{
        "path":str(module_path.relative_to(project)),
        "sha256":sha(module_path),
        "provider_id":SEARCH_ONLY_CANDIDATE_PROVIDER_ID,
        "readiness":readiness,
        "predict_inference_mode":True,
        "provider_inference_executed":False,
    },
    "runner":{
        "path":str(runner_path.relative_to(project)),
        "sha256":sha(runner_path),
        "predecessor_sha256":sha(runner_backup),
        "opt_in_argument":"--search-only-candidate-authority",
        "default_production_loader_preserved":True,
    },
    "authority":{
        "path":str(authority_path.relative_to(project)),
        "sha256":sha(authority_path),
        "candidate_checkpoint_sha256":candidate_sha,
        "candidate_model_state_fingerprint":expected_fp,
        "search_only":True,
        "production_mcts_eligible":False,
        "production_rl_training_eligible":False,
        "promotion_eligible":False,
    },
    "candidate_model_state_byte_identical_after_load":True,
    "active_policy_value_provider_modified":False,
    "bootstrap_value_provider_modified":False,
    "packing_aware_model_modified":False,
    "mcts_core_modified":False,
    "active_checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "gpu_used":False,
    "provider_inference_called":False,
    "mcts_used":False,
    "native_backup_started":False,
    "training_started":False,
    "promotion_started":False,
    "fresh_mcts_closure_constraints":{
        "maximum_branching":4,
        "maximum_on_demand_proposals":8,
        "on_demand_candidate_limit":8,
        "on_demand_cumulative_probability":0.95,
        "on_demand_proposal_multiplier":2,
        "online_sidechain_packing_required":True,
        "fresh_tree_only":True,
        "resume_old_wave2_allowed":False,
        "terminal_evaluation_enabled":False,
        "native_backup_enabled":False,
        "training_enabled":False,
        "promotion_enabled":False,
    },
    "model_status":{
        "search_only_candidate_provider_installed":True,
        "fresh_mcts_behavioral_closure_complete":False,
        "model_problem_closed":False,
        "multi_round_native_backup_allowed_yet":False,
    },
    "next_stage":"120F30E_R9F_C3_R8C3_BUILD_FRESH_CANDIDATE_MCTS_WORKPLAN_AND_CPU_PREFLIGHT",
}
report_path.write_text(json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",encoding="utf-8")
details_path.write_text(
    "\n".join([
        "F30E_R9F_C3_R8C2 SEARCH-ONLY CANDIDATE PROVIDER INSTALL",
        "="*118,
        "CLASSIFICATION="+report["classification"],
        "PROVIDER="+json.dumps(report["provider"],sort_keys=True),
        "RUNNER="+json.dumps(report["runner"],sort_keys=True),
        "AUTHORITY="+json.dumps(report["authority"],sort_keys=True),
    ])+"\n",
    encoding="utf-8",
)

print("CLASSIFICATION="+report["classification"])
print("PROVIDER="+json.dumps(report["provider"],sort_keys=True))
print("RUNNER="+json.dumps(report["runner"],sort_keys=True))
print("AUTHORITY="+json.dumps(report["authority"],sort_keys=True))
print("CANDIDATE_MODEL_STATE_BYTE_IDENTICAL_AFTER_LOAD=true")
print("MODEL_STATUS="+json.dumps(report["model_status"],sort_keys=True))
print("NEXT_STAGE="+report["next_stage"])
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "R8C2_POST_INSTALL_CPU_PREFLIGHT_FAILED"
fi

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" "$RUNNER" --help > "$WORK_ROOT/runner.help.txt" 2>>"$LOG" \
  || fail 120 "PATCHED_RUNNER_HELP_FAILED"

grep -q -- "--search-only-candidate-authority" "$WORK_ROOT/runner.help.txt" \
  || fail 120 "PATCHED_RUNNER_HELP_MISSING_OPT_IN_ARGUMENT"

IMMUTABLE_AFTER="$WORK_ROOT/immutable_after.sha256"
sha256sum "$ACTIVE_PROVIDER" "$BOOTSTRAP_PROVIDER" "$MODEL_SOURCE" "$PACKING_EXECUTOR" \
          "$RESUMABLE_WAVE" "$GPU3_RUNTIME" "$ACTIVE_PT" "$REGISTRY" "$LEDGER" "$WAVE2" \
          > "$IMMUTABLE_AFTER" || fail 120 "IMMUTABLE_SHA_RECHECK_FAILED"

cmp -s "$IMMUTABLE_BEFORE" "$IMMUTABLE_AFTER" || fail 120 "FROZEN_SOURCE_OR_STATE_CHANGED"

NEW_MODULE_CREATED=false
AUTHORITY_CREATED=false

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding="utf-8"))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R8C2_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "PROVIDER=$(getf provider)"
echo "RUNNER=$(getf runner)"
echo "AUTHORITY=$(getf authority)"
echo 'CANDIDATE_MODEL_STATE_BYTE_IDENTICAL_AFTER_LOAD=true'
echo 'ACTIVE_POLICY_VALUE_PROVIDER_MODIFIED=false'
echo 'BOOTSTRAP_VALUE_PROVIDER_MODIFIED=false'
echo 'PACKING_AWARE_MODEL_MODIFIED=false'
echo 'MCTS_CORE_MODIFIED=false'
echo 'ACTIVE_CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_INFERENCE_CALLED=false'
echo 'MCTS_USED=false'
echo 'NATIVE_BACKUP_STARTED=false'
echo 'TRAINING_STARTED=false'
echo "FRESH_MCTS_CLOSURE_CONSTRAINTS=$(getf fresh_mcts_closure_constraints)"
echo "MODEL_STATUS=$(getf model_status)"
echo "BACKUP_ROOT=$BACKUP_ROOT"
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
