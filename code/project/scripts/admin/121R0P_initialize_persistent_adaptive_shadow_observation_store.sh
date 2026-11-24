#!/usr/bin/env bash
set -uo pipefail

# Stage 121R0P -- persistent content-addressed shadow observations plus an
# optional wrapper sink. Backfills R0O without re-running BBDep.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
R0O_RESULT="${R0O_RESULT:-$OUT_ROOT/121R0O_real_bbdep_adaptive_shadow_canary.json}"
STORE_ROOT="${STORE_ROOT:-$PROJECT/cache/adaptive_shadow_observations}"
PROVIDER_MODULE="$PROJECT/src/foldbindrl/mcts/adaptive_on_demand_provider.py"
STORE_MODULE="$PROJECT/src/foldbindrl/mcts/adaptive_shadow_observation_store.py"
TEST="$PROJECT/tests/unit/mcts/test_adaptive_shadow_observation_store.py"
DOC="$PROJECT/docs/architecture/persistent_adaptive_shadow_observation_store.md"
DIAGNOSTIC="$PROJECT/scripts/diagnostics/backfill_adaptive_shadow_observation_store.py"
RESULT="$OUT_ROOT/121R0P_persistent_adaptive_shadow_observation_store.json"
STDERR="$OUT_ROOT/121R0P_persistent_adaptive_shadow_observation_store.stderr"
SUMMARY="$OUT_ROOT/121R0P_SUMMARY.txt"
LOG="$OUT_ROOT/121R0P_initialize_persistent_adaptive_shadow_observation_store.log"

mkdir -p "$OUT_ROOT"
report="$OUT_ROOT/foldbindrl_stage121r0p_$(date -u +%Y%m%dT%H%M%SZ)_$$"
staged="$report/staged"
backup="$report/backup"
mkdir -p \
  "$staged/src/foldbindrl/mcts" "$staged/tests/unit/mcts" \
  "$staged/docs/architecture" "$staged/scripts/diagnostics" "$backup"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R0P_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "PERSISTENT_STORE_READY=false"
    echo "PRODUCTION_MCTS_WIRED=false"
    echo "MODEL_INPUT_WIRED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "ROLLBACK_APPLIED=${ROLLBACK_APPLIED:-false}"
    echo "REPORT=$report"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -x "$PYTHON" || fail 121 "PYTHON_NOT_EXECUTABLE"
test -f "$R0O_RESULT" || fail 121 "R0O_RESULT_MISSING"
test -f "$PROVIDER_MODULE" || fail 121 "R0N_PROVIDER_MODULE_MISSING"

"$PYTHON" - "$R0O_RESULT" <<'PY' >>"$LOG" 2>&1
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
if value.get("status") != "PASS" or value.get("canary_case_count") != 4:
    raise RuntimeError("R0O real-canary result differs")
if value.get("effective_decision_change_count") != 0:
    raise RuntimeError("R0O shadow non-interference differs")
if value.get("persistent_cache_written") is not False:
    raise RuntimeError("R0O persistent-store boundary differs")
print("R0O_PERSISTENT_STORE_PREFLIGHT=PASS")
PY
PREFLIGHT_RC=$?
test "$PREFLIGHT_RC" -eq 0 || fail 121 "R0O_PERSISTENT_STORE_PREFLIGHT_FAILED"

for pair in \
  "$PROVIDER_MODULE:adaptive_on_demand_provider.py" \
  "$STORE_MODULE:adaptive_shadow_observation_store.py" \
  "$TEST:test_adaptive_shadow_observation_store.py" \
  "$DOC:persistent_adaptive_shadow_observation_store.md" \
  "$DIAGNOSTIC:backfill_adaptive_shadow_observation_store.py"; do
  destination="${pair%%:*}"
  name="${pair#*:}"
  if test -f "$destination"; then
    cp -p "$destination" "$backup/$name"
  fi
done

rollback() {
  local destination name
  for pair in \
    "$PROVIDER_MODULE:adaptive_on_demand_provider.py" \
    "$STORE_MODULE:adaptive_shadow_observation_store.py" \
    "$TEST:test_adaptive_shadow_observation_store.py" \
    "$DOC:persistent_adaptive_shadow_observation_store.md" \
    "$DIAGNOSTIC:backfill_adaptive_shadow_observation_store.py"; do
    destination="${pair%%:*}"
    name="${pair#*:}"
    if test -f "$backup/$name"; then
      install -m 750 "$backup/$name" "$destination"
    else
      rm -f "$destination"
    fi
  done
}

cat >"$staged/src/foldbindrl/mcts/adaptive_shadow_observation_store.py" <<'PY'
"""Atomic content-addressed storage for adaptive shadow observations."""
from __future__ import annotations

import hashlib
import json
import os
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

from .adaptive_on_demand_provider import (
    AdaptiveShadowObservation,
    SHADOW_OBSERVATION_CONTRACT,
)
from .adaptive_on_demand_query import AdaptiveQueryContractError


STORE_CONTRACT = "adaptive-shadow-observation-content-store-v1"


def _canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
    ).encode("utf-8") + b"\n"


def _sha256_bytes(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


@dataclass(frozen=True, slots=True)
class ObservationStoreReceipt:
    contract: str
    adaptive_provider_id: str
    observation_fingerprint: str
    document_sha256: str
    path: str
    created: bool
    cache_hit: bool


class AdaptiveShadowObservationStore:
    contract = STORE_CONTRACT

    def __init__(self, root: str | Path) -> None:
        self.root = Path(root).expanduser().resolve()
        self.root.mkdir(parents=True, exist_ok=True)

    @staticmethod
    def validate_document(document: Mapping[str, Any]) -> AdaptiveShadowObservation:
        value = dict(document)
        if value.get("contract") != SHADOW_OBSERVATION_CONTRACT:
            raise AdaptiveQueryContractError("shadow observation contract differs")
        expected = str(value.pop("observation_fingerprint", ""))
        value.pop("contract", None)
        observation = AdaptiveShadowObservation.create(**value)
        if observation.observation_fingerprint != expected:
            raise AdaptiveQueryContractError("shadow observation fingerprint differs")
        return observation

    @staticmethod
    def _provider_fingerprint(provider_id: str) -> str:
        suffix = str(provider_id).rsplit(":", 1)[-1]
        if len(suffix) != 64 or any(item not in "0123456789abcdef" for item in suffix):
            raise AdaptiveQueryContractError("adaptive provider identity lacks SHA256 suffix")
        return suffix

    def path_for(self, observation: AdaptiveShadowObservation) -> Path:
        provider = self._provider_fingerprint(observation.adaptive_provider_id)
        return self.root / provider / f"{observation.observation_fingerprint}.json"

    def put(self, observation: AdaptiveShadowObservation) -> ObservationStoreReceipt:
        return self.put_document(observation.to_document())

    def put_document(self, document: Mapping[str, Any]) -> ObservationStoreReceipt:
        observation = self.validate_document(document)
        payload = _canonical(observation.to_document())
        document_sha = _sha256_bytes(payload)
        destination = self.path_for(observation)
        destination.parent.mkdir(parents=True, exist_ok=True)
        if destination.exists():
            existing = destination.read_bytes()
            if existing != payload:
                raise AdaptiveQueryContractError(
                    "content-addressed observation path contains conflicting bytes"
                )
            return ObservationStoreReceipt(
                STORE_CONTRACT, observation.adaptive_provider_id,
                observation.observation_fingerprint, document_sha,
                str(destination), False, True,
            )
        temporary_name = None
        try:
            with tempfile.NamedTemporaryFile(
                mode="wb", dir=destination.parent, prefix=".adaptive-shadow-",
                suffix=".tmp", delete=False,
            ) as handle:
                temporary_name = handle.name
                handle.write(payload)
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(temporary_name, destination)
            temporary_name = None
        finally:
            if temporary_name is not None:
                Path(temporary_name).unlink(missing_ok=True)
        return ObservationStoreReceipt(
            STORE_CONTRACT, observation.adaptive_provider_id,
            observation.observation_fingerprint, document_sha,
            str(destination), True, False,
        )

    def load(
        self, *, adaptive_provider_id: str, observation_fingerprint: str,
    ) -> AdaptiveShadowObservation:
        provider = self._provider_fingerprint(adaptive_provider_id)
        path = self.root / provider / f"{observation_fingerprint}.json"
        if not path.is_file():
            raise FileNotFoundError(path)
        value = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(value, dict):
            raise AdaptiveQueryContractError("stored observation is not an object")
        observation = self.validate_document(value)
        if observation.adaptive_provider_id != adaptive_provider_id \
                or observation.observation_fingerprint != observation_fingerprint:
            raise AdaptiveQueryContractError("stored observation path identity differs")
        return observation

    def inventory(self) -> tuple[Path, ...]:
        return tuple(sorted(self.root.glob("*/*.json")))
PY

cat >"$staged/tests/unit/mcts/test_adaptive_shadow_observation_store.py" <<'PY'
from foldbindrl.mcts.adaptive_on_demand_provider import AdaptiveShadowObservation
from foldbindrl.mcts.adaptive_shadow_observation_store import AdaptiveShadowObservationStore


def observation():
    return AdaptiveShadowObservation.create(
        request_fingerprint="a" * 64, geometry_fingerprint="b" * 64,
        adaptive_provider_id="adaptive-on-demand-v1:" + "c" * 64,
        escalation_class="TIER_A_NEAR_ANCHOR",
        escalation_requested=True, second_tier_called=True,
        initial_decision_fingerprint="d" * 64,
        second_tier_decision_fingerprint="e" * 64,
        effective_decision_fingerprint="d" * 64,
        rescued_feasible_in_shadow=True, cache_key="f" * 64,
        trace_fingerprint="1" * 64,
    )


def test_store_is_atomic_content_addressed_and_idempotent(tmp_path) -> None:
    store = AdaptiveShadowObservationStore(tmp_path)
    item = observation()
    first = store.put(item)
    second = store.put(item)
    assert first.created is True and first.cache_hit is False
    assert second.created is False and second.cache_hit is True
    loaded = store.load(
        adaptive_provider_id=item.adaptive_provider_id,
        observation_fingerprint=item.observation_fingerprint,
    )
    assert loaded == item
    assert len(store.inventory()) == 1
PY

cat >"$staged/docs/architecture/persistent_adaptive_shadow_observation_store.md" <<'MD'
# Persistent Adaptive Shadow Observation Store

Stage 121R0P stores validated adaptive shadow observations under a provider-identity directory and an observation
fingerprint filename. Documents are canonical JSON, written through fsync plus atomic replace, and rejected if the
same content-addressed path contains different bytes. Repeated writes are idempotent cache hits.

The shadow wrapper accepts an optional structural sink. When configured, it writes an observation after updating its
in-memory ledger. The effective decision remains the first-tier decision. This storage does not authorize model
features, action masks, replay records, terminal backups, or production adaptive behavior.
MD

cat >"$staged/scripts/diagnostics/backfill_adaptive_shadow_observation_store.py" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import inspect
import json
from pathlib import Path

from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider
from foldbindrl.mcts.adaptive_shadow_observation_store import AdaptiveShadowObservationStore


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0o-result", required=True, type=Path)
    parser.add_argument("--store-root", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    raw = args.r0o_result.resolve().read_bytes()
    source = json.loads(raw)
    records = source.get("records")
    if source.get("status") != "PASS" or not isinstance(records, list) or len(records) != 4:
        raise RuntimeError("R0O observation inventory differs")
    signature = inspect.signature(ShadowAdaptiveOnDemandProvider.__init__)
    if "observation_sink" not in signature.parameters:
        raise RuntimeError("shadow wrapper persistent sink is absent")
    store = AdaptiveShadowObservationStore(args.store_root)
    receipts = []
    roundtrip = 0
    for record in records:
        document = record.get("observation")
        if not isinstance(document, dict):
            raise RuntimeError("R0O shadow observation document is absent")
        receipt = store.put_document(document)
        loaded = store.load(
            adaptive_provider_id=document["adaptive_provider_id"],
            observation_fingerprint=document["observation_fingerprint"],
        )
        if loaded.to_document() != document:
            raise RuntimeError("persistent observation roundtrip differs")
        roundtrip += 1
        receipts.append({
            "observation_fingerprint": receipt.observation_fingerprint,
            "document_sha256": receipt.document_sha256,
            "path": receipt.path,
            "created": receipt.created,
            "cache_hit": receipt.cache_hit,
        })
    result = {
        "contract": "stage121r0p-persistent-adaptive-shadow-store-v1",
        "status": "PASS",
        "source_r0o_sha256": hashlib.sha256(raw).hexdigest(),
        "store_root": str(args.store_root.resolve()),
        "source_observation_count": len(records),
        "roundtrip_verified_count": roundtrip,
        "created_count": sum(item["created"] for item in receipts),
        "cache_hit_count": sum(item["cache_hit"] for item in receipts),
        "store_inventory_count": len(store.inventory()),
        "wrapper_observation_sink_ready": True,
        "atomic_content_addressed_write_ready": True,
        "persistent_store_ready": True,
        "effective_decision_behavior_changed": False,
        "adaptive_query_runtime_wired": False,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "gpu_required": False,
        "next_stage": "121R0Q_WIRE_ADAPTIVE_PROVIDER_AS_PRODUCTION_SHADOW_OBSERVER",
        "receipts": receipts,
    }
    args.output.resolve().write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": "PASS", "created_count": result["created_count"],
        "cache_hit_count": result["cache_hit_count"],
        "output": str(args.output.resolve()),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
PY

# Patch the installed R0N wrapper with an optional structural sink.
"$PYTHON" - "$PROVIDER_MODULE" <<'PY' >>"$LOG" 2>&1
import sys
from pathlib import Path

path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")
replacements = (
    (
        "        escalation_policy: AdaptiveEscalationPolicy = DEFAULT_ESCALATION_POLICY,\n"
        "    ) -> None:",
        "        escalation_policy: AdaptiveEscalationPolicy = DEFAULT_ESCALATION_POLICY,\n"
        "        observation_sink: Any | None = None,\n"
        "    ) -> None:",
    ),
    (
        "        self.escalation_policy = escalation_policy\n"
        "        self.identity = AdaptiveProviderIdentity.create(",
        "        self.escalation_policy = escalation_policy\n"
        "        if observation_sink is not None and not callable(getattr(observation_sink, 'put', None)):\n"
        "            raise TypeError('observation sink must provide put(observation)')\n"
        "        self.observation_sink = observation_sink\n"
        "        self.identity = AdaptiveProviderIdentity.create(",
    ),
    (
        "            self._observations[observation.observation_fingerprint] = observation\n"
        "        # Critical shadow boundary: never substitute the second-tier decision.",
        "            self._observations[observation.observation_fingerprint] = observation\n"
        "        if self.observation_sink is not None:\n"
        "            self.observation_sink.put(observation)\n"
        "        # Critical shadow boundary: never substitute the second-tier decision.",
    ),
)
for old, new in replacements:
    count = source.count(old)
    if count != 1:
        raise RuntimeError(f"shadow sink patch anchor differs: {count}:{old[:60]!r}")
    source = source.replace(old, new, 1)
path.write_text(source, encoding="utf-8")
print("SHADOW_WRAPPER_OPTIONAL_OBSERVATION_SINK_PATCHED=true")
PY
WRAPPER_PATCH_RC=$?
if test "$WRAPPER_PATCH_RC" -ne 0; then
  rollback
  ROLLBACK_APPLIED=true fail 121 "SHADOW_WRAPPER_SINK_PATCH_FAILED"
fi

mkdir -p \
  "$PROJECT/src/foldbindrl/mcts" "$PROJECT/tests/unit/mcts" \
  "$PROJECT/docs/architecture" "$PROJECT/scripts/diagnostics" "$STORE_ROOT"

INSTALL_RC=0
install -m 640 "$staged/src/foldbindrl/mcts/adaptive_shadow_observation_store.py" "$STORE_MODULE" || INSTALL_RC=$?
install -m 640 "$staged/tests/unit/mcts/test_adaptive_shadow_observation_store.py" "$TEST" || INSTALL_RC=$?
install -m 640 "$staged/docs/architecture/persistent_adaptive_shadow_observation_store.md" "$DOC" || INSTALL_RC=$?
install -m 750 "$staged/scripts/diagnostics/backfill_adaptive_shadow_observation_store.py" "$DIAGNOSTIC" || INSTALL_RC=$?

SYNTAX_RC=0
"$PYTHON" -m py_compile "$PROVIDER_MODULE" "$STORE_MODULE" "$TEST" "$DIAGNOSTIC" || SYNTAX_RC=$?

TEST_RC=1
if test "$INSTALL_RC" -eq 0 && test "$SYNTAX_RC" -eq 0; then
  PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q \
    "$PROJECT/tests/unit/mcts/test_adaptive_on_demand_provider.py" "$TEST" \
    >>"$LOG" 2>&1
  TEST_RC=$?
fi

RUN_RC=1
if test "$TEST_RC" -eq 0; then
  PYTHONPATH="$PROJECT/src" "$PYTHON" "$DIAGNOSTIC" \
    --r0o-result "$R0O_RESULT" --store-root "$STORE_ROOT" --output "$RESULT" \
    >"$report/backfill.stdout" 2>"$STDERR"
  RUN_RC=$?
fi
cat "$report/backfill.stdout" >>"$LOG" 2>/dev/null || true
cat "$STDERR" >>"$LOG" 2>/dev/null || true

AUDIT_RC=1
if test "$RUN_RC" -eq 0; then
  "$PYTHON" - "$RESULT" "$PREFLIGHT_RC" "$WRAPPER_PATCH_RC" "$INSTALL_RC" "$SYNTAX_RC" "$TEST_RC" "$RUN_RC" \
    >"$SUMMARY" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
if value.get("status") != "PASS" or value.get("source_observation_count") != 4:
    raise RuntimeError("R0P observation inventory differs")
if value.get("roundtrip_verified_count") != 4:
    raise RuntimeError("R0P roundtrip count differs")
if value.get("persistent_store_ready") is not True:
    raise RuntimeError("persistent store is not ready")
print("STAGE_121R0P_STATUS=PASS")
print("PERSISTENT_ADAPTIVE_SHADOW_OBSERVATION_STORE_READY=true")
print("SHADOW_WRAPPER_OBSERVATION_SINK_READY=true")
print("ATOMIC_CONTENT_ADDRESSED_WRITE_READY=true")
print("SOURCE_OBSERVATION_COUNT=" + str(value["source_observation_count"]))
print("ROUNDTRIP_VERIFIED_COUNT=" + str(value["roundtrip_verified_count"]))
print("CREATED_COUNT=" + str(value["created_count"]))
print("CACHE_HIT_COUNT=" + str(value["cache_hit_count"]))
print("STORE_INVENTORY_COUNT=" + str(value["store_inventory_count"]))
print("R0O_BBDEP_REEXECUTED=false")
print("EFFECTIVE_DECISION_BEHAVIOR_CHANGED=false")
print("ADAPTIVE_QUERY_RUNTIME_WIRED=false")
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_INPUT_WIRED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=" + value["next_stage"])
print("PREFLIGHT_RC=" + sys.argv[2])
print("WRAPPER_PATCH_RC=" + sys.argv[3])
print("INSTALL_RC=" + sys.argv[4])
print("SYNTAX_RC=" + sys.argv[5])
print("TEST_RC=" + sys.argv[6])
print("RUN_RC=" + sys.argv[7])
print("STORE_ROOT=/public/ldx/x_proj/FoldBindRL_next/cache/adaptive_shadow_observations")
print("RESULT=/tmp/a_x/121R0P_persistent_adaptive_shadow_observation_store.json")
print("STDERR=/tmp/a_x/121R0P_persistent_adaptive_shadow_observation_store.stderr")
print("LOG=/tmp/a_x/121R0P_initialize_persistent_adaptive_shadow_observation_store.log")
PY
  AUDIT_RC=$?
fi

if test "$INSTALL_RC" -ne 0 || test "$SYNTAX_RC" -ne 0 || test "$TEST_RC" -ne 0 \
    || test "$RUN_RC" -ne 0 || test "$AUDIT_RC" -ne 0; then
  rollback
  {
    echo "STAGE_121R0P_STATUS=FAIL"
    echo "RC=12179"
    echo "PREFLIGHT_RC=$PREFLIGHT_RC"
    echo "WRAPPER_PATCH_RC=$WRAPPER_PATCH_RC"
    echo "INSTALL_RC=$INSTALL_RC"
    echo "SYNTAX_RC=$SYNTAX_RC"
    echo "TEST_RC=$TEST_RC"
    echo "RUN_RC=$RUN_RC"
    echo "AUDIT_RC=$AUDIT_RC"
    echo "ROLLBACK_APPLIED=true"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$report"
    echo "RESULT=$RESULT"
    echo "STDERR=$STDERR"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit 121
fi

cat "$SUMMARY"
exit 0
