#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R24"
TMP_ROOT="/tmp/a_x"

R23_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R23_esmfold_adapter_boundary.json"
R23_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R23_audit_minimal_esmfold_run_scoped_worker_adapter_implementation_boundary.sh"
R23_SCRIPT_SHA="0c122832313e342916bfba062660c0bfe4886e807ff04d01112af86ef6bf758e"

MINCFG_AUTH_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG_AUTH="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_AUTH_SHA}.json"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
RUNTIME_INIT="$PROJECT/src/foldbindrl/runtime/__init__.py"
TEST="$PROJECT/tests/unit/runtime/test_esmfold_run_scoped_adapter.py"

REPORT="${TMP_ROOT}/${STAGE}_adapter_install.json"
DETAILS="${TMP_ROOT}/${STAGE}_adapter_install.txt"
LOG="${TMP_ROOT}/${STAGE}_adapter_install.log"
BACKUP_ROOT="${TMP_ROOT}/${STAGE}_source_backup"
BACKUP_MANIFEST="${BACKUP_ROOT}/manifest.json"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  echo "BACKUP_MANIFEST=${BACKUP_MANIFEST}"
  exit "$rc"
}

for p in "$R23_REPORT" "$R23_SCRIPT" "$MINCFG_AUTH"; do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$R23_REPORT" "$R23_SCRIPT" "$R23_SCRIPT_SHA" \
  "$MINCFG_AUTH" "$MINCFG_AUTH_SHA" "$ADAPTER" "$RUNTIME_INIT" "$TEST" \
  "$REPORT" "$DETAILS" "$BACKUP_ROOT" "$BACKUP_MANIFEST" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations
import hashlib, json, os, shutil, subprocess, sys
from pathlib import Path
from typing import Any

(
    _, project_s, r23_report_s, r23_script_s, r23_script_sha,
    mincfg_s, mincfg_sha, adapter_s, runtime_init_s, test_s,
    report_s, details_s, backup_root_s, backup_manifest_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R23_REPORT = Path(r23_report_s).resolve()
R23_SCRIPT = Path(r23_script_s).resolve()
MINCFG = Path(mincfg_s).resolve()
ADAPTER = Path(adapter_s).resolve()
RUNTIME_INIT = Path(runtime_init_s).resolve()
TEST = Path(test_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
BACKUP_ROOT = Path(backup_root_s).resolve()
BACKUP_MANIFEST = Path(backup_manifest_s).resolve()

REFERENCED_CORE = [
    PROJECT / "src/foldbindrl/workers/esmfold_batch.py",
    PROJECT / "src/foldbindrl/mcts/portfolio_esmfold_bridge.py",
    PROJECT / "src/foldbindrl/workers/terminal_esmfold.py",
    PROJECT / "scripts/data/build_mcts_terminal_candidate_portfolio.py",
    PROJECT / "scripts/data/build_structure_terminal_workplan.py",
    PROJECT / "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py",
    PROJECT / "scripts/data/cache_production_terminal_evaluations.py",
]

ADAPTER_SOURCE = 'from __future__ import annotations\n\nimport gc\nfrom dataclasses import dataclass\nfrom enum import Enum\nfrom typing import Any, Callable, Generic, Optional, TypeVar\n\n_BackendT = TypeVar("_BackendT")\n_RequestT = TypeVar("_RequestT")\n_ResponseT = TypeVar("_ResponseT")\n\n\nclass AdapterState(str, Enum):\n    NEW = "NEW"\n    STARTED = "STARTED"\n    CLOSED = "CLOSED"\n\n\n@dataclass(frozen=True)\nclass RunScopedESMFoldAdapterStats:\n    start_count: int\n    request_count: int\n    close_count: int\n    state: AdapterState\n\n\nclass RunScopedESMFoldAdapter(Generic[_BackendT, _RequestT, _ResponseT]):\n    # Own exactly one in-process ESMFold backend for one controlled run.\n\n    def __init__(\n        self,\n        *,\n        backend_factory: Callable[[], _BackendT],\n        predictor: Callable[[_BackendT, _RequestT], _ResponseT],\n        cleanup: Optional[Callable[[_BackendT], None]] = None,\n        healthcheck: Optional[Callable[[_BackendT], bool]] = None,\n        empty_cuda_cache_on_close: bool = True,\n    ) -> None:\n        if not callable(backend_factory):\n            raise TypeError("backend_factory must be callable")\n        if not callable(predictor):\n            raise TypeError("predictor must be callable")\n        if cleanup is not None and not callable(cleanup):\n            raise TypeError("cleanup must be callable or None")\n        if healthcheck is not None and not callable(healthcheck):\n            raise TypeError("healthcheck must be callable or None")\n\n        self._backend_factory = backend_factory\n        self._predictor = predictor\n        self._cleanup = cleanup\n        self._healthcheck = healthcheck\n        self._empty_cuda_cache_on_close = bool(empty_cuda_cache_on_close)\n\n        self._backend: Optional[_BackendT] = None\n        self._state = AdapterState.NEW\n        self._start_count = 0\n        self._request_count = 0\n        self._close_count = 0\n\n    @property\n    def state(self) -> AdapterState:\n        return self._state\n\n    @property\n    def started(self) -> bool:\n        return self._state is AdapterState.STARTED\n\n    @property\n    def closed(self) -> bool:\n        return self._state is AdapterState.CLOSED\n\n    @property\n    def stats(self) -> RunScopedESMFoldAdapterStats:\n        return RunScopedESMFoldAdapterStats(\n            start_count=self._start_count,\n            request_count=self._request_count,\n            close_count=self._close_count,\n            state=self._state,\n        )\n\n    def start_once(self) -> _BackendT:\n        if self._state is AdapterState.CLOSED:\n            raise RuntimeError(\n                "RunScopedESMFoldAdapter is closed and cannot be restarted"\n            )\n        if self._backend is not None:\n            return self._backend\n\n        backend = self._backend_factory()\n        if backend is None:\n            raise RuntimeError("ESMFold backend_factory returned None")\n\n        self._backend = backend\n        self._state = AdapterState.STARTED\n        self._start_count += 1\n\n        if not self.health_or_ready():\n            self.close_owned_worker()\n            raise RuntimeError(\n                "ESMFold backend failed health/readiness check after start"\n            )\n        return backend\n\n    def health_or_ready(self) -> bool:\n        if self._state is not AdapterState.STARTED or self._backend is None:\n            return False\n        if self._healthcheck is None:\n            return True\n        return bool(self._healthcheck(self._backend))\n\n    def predict_many_or_request(self, request: _RequestT) -> _ResponseT:\n        backend = self.start_once()\n        if not self.health_or_ready():\n            raise RuntimeError(\n                "ESMFold backend is not healthy/ready before prediction"\n            )\n        response = self._predictor(backend, request)\n        self._request_count += 1\n        return response\n\n    def close_owned_worker(self) -> None:\n        if self._state is AdapterState.CLOSED:\n            return\n\n        backend = self._backend\n        self._backend = None\n        try:\n            if backend is not None and self._cleanup is not None:\n                self._cleanup(backend)\n        finally:\n            self._state = AdapterState.CLOSED\n            self._close_count += 1\n            gc.collect()\n            if self._empty_cuda_cache_on_close:\n                self._empty_cuda_cache()\n\n    @staticmethod\n    def _empty_cuda_cache() -> None:\n        try:\n            import torch\n        except Exception:\n            return\n        try:\n            if torch.cuda.is_available():\n                torch.cuda.empty_cache()\n        except Exception:\n            return\n\n    def __enter__(self) -> "RunScopedESMFoldAdapter[_BackendT, _RequestT, _ResponseT]":\n        self.start_once()\n        return self\n\n    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> None:\n        self.close_owned_worker()\n'
TEST_SOURCE = 'from __future__ import annotations\n\nfrom dataclasses import dataclass\n\nimport pytest\n\nfrom foldbindrl.runtime.esmfold_run_scoped_adapter import (\n    AdapterState,\n    RunScopedESMFoldAdapter,\n)\n\n\n@dataclass\nclass FakeBackend:\n    token: int\n    healthy: bool = True\n\n\ndef test_start_is_idempotent_and_factory_runs_once() -> None:\n    calls = {"factory": 0}\n\n    def factory() -> FakeBackend:\n        calls["factory"] += 1\n        return FakeBackend(token=17)\n\n    adapter = RunScopedESMFoldAdapter(\n        backend_factory=factory,\n        predictor=lambda backend, request: (backend.token, request),\n        empty_cuda_cache_on_close=False,\n    )\n    first = adapter.start_once()\n    second = adapter.start_once()\n\n    assert first is second\n    assert calls["factory"] == 1\n    assert adapter.stats.start_count == 1\n    assert adapter.state is AdapterState.STARTED\n\n\ndef test_predict_reuses_same_backend_across_multiple_terminal_rounds() -> None:\n    created = []\n    seen_backend_ids = []\n\n    def factory() -> FakeBackend:\n        backend = FakeBackend(token=23)\n        created.append(backend)\n        return backend\n\n    def predictor(backend: FakeBackend, request: str) -> str:\n        seen_backend_ids.append(id(backend))\n        return f"{backend.token}:{request}"\n\n    adapter = RunScopedESMFoldAdapter(\n        backend_factory=factory,\n        predictor=predictor,\n        empty_cuda_cache_on_close=False,\n    )\n\n    assert adapter.predict_many_or_request("round1") == "23:round1"\n    assert adapter.predict_many_or_request("round2") == "23:round2"\n    assert len(created) == 1\n    assert len(set(seen_backend_ids)) == 1\n    assert adapter.stats.start_count == 1\n    assert adapter.stats.request_count == 2\n\n\ndef test_close_is_idempotent_and_only_cleans_owned_backend() -> None:\n    cleanup = []\n    backend = FakeBackend(token=31)\n    adapter = RunScopedESMFoldAdapter(\n        backend_factory=lambda: backend,\n        predictor=lambda owned, request: request,\n        cleanup=lambda owned: cleanup.append(owned),\n        empty_cuda_cache_on_close=False,\n    )\n    adapter.start_once()\n    adapter.close_owned_worker()\n    adapter.close_owned_worker()\n\n    assert cleanup == [backend]\n    assert adapter.stats.close_count == 1\n    assert adapter.state is AdapterState.CLOSED\n\n\ndef test_context_manager_closes_on_exception() -> None:\n    cleanup = []\n    backend = FakeBackend(token=41)\n\n    with pytest.raises(RuntimeError, match="boom"):\n        with RunScopedESMFoldAdapter(\n            backend_factory=lambda: backend,\n            predictor=lambda owned, request: request,\n            cleanup=lambda owned: cleanup.append(owned),\n            empty_cuda_cache_on_close=False,\n        ) as adapter:\n            assert adapter.health_or_ready() is True\n            raise RuntimeError("boom")\n\n    assert cleanup == [backend]\n\n\ndef test_health_failure_fails_closed_and_cleans_backend() -> None:\n    cleanup = []\n    backend = FakeBackend(token=53, healthy=False)\n    adapter = RunScopedESMFoldAdapter(\n        backend_factory=lambda: backend,\n        predictor=lambda owned, request: request,\n        cleanup=lambda owned: cleanup.append(owned),\n        healthcheck=lambda owned: owned.healthy,\n        empty_cuda_cache_on_close=False,\n    )\n\n    with pytest.raises(RuntimeError, match="health/readiness"):\n        adapter.start_once()\n\n    assert cleanup == [backend]\n    assert adapter.state is AdapterState.CLOSED\n\n\ndef test_closed_adapter_cannot_restart_or_predict() -> None:\n    adapter = RunScopedESMFoldAdapter(\n        backend_factory=lambda: FakeBackend(token=61),\n        predictor=lambda owned, request: request,\n        empty_cuda_cache_on_close=False,\n    )\n    adapter.start_once()\n    adapter.close_owned_worker()\n\n    with pytest.raises(RuntimeError, match="closed"):\n        adapter.start_once()\n    with pytest.raises(RuntimeError, match="closed"):\n        adapter.predict_many_or_request("round3")\n\n\ndef test_source_contains_no_broad_process_kill_or_learning_cycle_config() -> None:\n    import inspect\n    import foldbindrl.runtime.esmfold_run_scoped_adapter as module\n\n    source = inspect.getsource(module).lower()\n    for forbidden in (\n        "pkill",\n        "killall",\n        "fuser -k",\n        "kill -9",\n        "subprocess.popen",\n        "subprocess.run",\n        "os.kill",\n        "current.json",\n        "run_production_learning_cycle",\n        "learning_cycles/",\n    ):\n        assert forbidden not in source\n'
INIT_SOURCE = '"""Run-scoped runtime adapters for FoldBindRL."""\n'

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_sha(path: Path, expected: str, label: str) -> None:
    observed = sha256_file(path)
    if observed != expected:
        raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected}")

def load_json(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return data

def write_atomic(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.parent / f".{path.name}.tmp.{os.getpid()}"
    tmp.write_text(content, encoding="utf-8", newline="\n")
    os.replace(tmp, path)

def compile_python(path: Path) -> None:
    compile(path.read_text(encoding="utf-8"), str(path), "exec")

require_sha(R23_SCRIPT, r23_script_sha, "R23_SCRIPT")
require_sha(MINCFG, mincfg_sha, "MINCFG_AUTHORITY")
r23 = load_json(R23_REPORT)
mincfg = load_json(MINCFG)

if r23.get("status") != "PASS":
    raise BoundaryError("R23_NOT_PASS")
if r23.get("source_change_ready") is not True:
    raise BoundaryError("R23_SOURCE_CHANGE_NOT_READY")
if r23.get("adapter_kind") != "OWN_INPROCESS_ESMFOLD_MODEL_OBJECT_PER_CONTROLLED_RUN":
    raise BoundaryError(f"R23_ADAPTER_KIND_DIFFERS:{r23.get('adapter_kind')}")
if r23.get("core_esmfold_source_modification_required") is not False:
    raise BoundaryError("R23_CORE_ESMFOLD_MODIFICATION_REQUIRED")
if r23.get("core_terminal_source_modification_required") is not False:
    raise BoundaryError("R23_CORE_TERMINAL_MODIFICATION_REQUIRED")
if r23.get("unsafe_cleanup_surface_count") != 0:
    raise BoundaryError("R23_UNSAFE_CLEANUP_SURFACE_PRESENT")

if mincfg.get("contract") != "minimal-terminal-config-authority-v1":
    raise BoundaryError("MINCFG_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise BoundaryError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if mincfg.get("implicit_config_inheritance_allowed") is not False:
    raise BoundaryError("MINCFG_IMPLICIT_CONFIG_INHERITANCE_ALLOWED")

core_before = {}
for path in REFERENCED_CORE:
    if not path.is_file():
        raise BoundaryError(f"REFERENCED_CORE_MISSING:{path}")
    core_before[str(path.relative_to(PROJECT))] = sha256_file(path)

BACKUP_ROOT.mkdir(parents=True, exist_ok=True)
backup_entries = []
for path in REFERENCED_CORE:
    rel = path.relative_to(PROJECT)
    out = BACKUP_ROOT / rel
    out.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, out)
    if sha256_file(out) != sha256_file(path):
        raise BoundaryError(f"BACKUP_SHA_DIFFERS:{rel}")
    backup_entries.append({"path": str(rel), "sha256": sha256_file(path), "backup": str(out)})

target_state = {}
for path in (RUNTIME_INIT, ADAPTER, TEST):
    rel = str(path.relative_to(PROJECT))
    if path.exists():
        backup = BACKUP_ROOT / "preexisting_targets" / rel
        backup.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, backup)
        target_state[rel] = {"existed": True, "sha256": sha256_file(path), "backup": str(backup)}
    else:
        target_state[rel] = {"existed": False, "sha256": None, "backup": None}

BACKUP_MANIFEST.write_text(
    json.dumps({"stage": "120F30E_R9F_C3_R8C13_R24", "referenced_core": backup_entries, "preexisting_targets": target_state},
               indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

staging = BACKUP_ROOT / "staging"
staging.mkdir(parents=True, exist_ok=True)
staged_adapter = staging / "esmfold_run_scoped_adapter.py"
staged_test = staging / "test_esmfold_run_scoped_adapter.py"
staged_init = staging / "__init__.py"
staged_adapter.write_text(ADAPTER_SOURCE, encoding="utf-8", newline="\n")
staged_test.write_text(TEST_SOURCE, encoding="utf-8", newline="\n")
staged_init.write_text(INIT_SOURCE, encoding="utf-8", newline="\n")
for path in (staged_adapter, staged_test, staged_init):
    compile_python(path)

try:
    if not RUNTIME_INIT.exists():
        write_atomic(RUNTIME_INIT, INIT_SOURCE)
    write_atomic(ADAPTER, ADAPTER_SOURCE)
    write_atomic(TEST, TEST_SOURCE)
    for path in (RUNTIME_INIT, ADAPTER, TEST):
        compile_python(path)

    lower = ADAPTER.read_text(encoding="utf-8").lower()
    for forbidden in (
        "pkill", "killall", "fuser -k", "kill -9", "subprocess.popen",
        "subprocess.run", "os.kill", "run_production_learning_cycle",
        "learning_cycles/", "current.json",
    ):
        if forbidden in lower:
            raise BoundaryError(f"ADAPTER_FORBIDDEN_TOKEN:{forbidden}")

    env = dict(os.environ)
    env["CUDA_VISIBLE_DEVICES"] = ""
    env["PYTHONPATH"] = str(PROJECT / "src") + (":" + env["PYTHONPATH"] if env.get("PYTHONPATH") else "")
    proc = subprocess.run(
        [sys.executable, "-m", "pytest", "-q", str(TEST)],
        cwd=str(PROJECT), env=env, capture_output=True, text=True, timeout=180,
    )
    if proc.returncode != 0:
        raise BoundaryError("ADAPTER_UNIT_TEST_FAILED:\n" + proc.stdout[-5000:] + "\n" + proc.stderr[-5000:])

    core_after = {str(path.relative_to(PROJECT)): sha256_file(path) for path in REFERENCED_CORE}
    if core_after != core_before:
        raise BoundaryError("REFERENCED_CORE_SOURCE_CHANGED")

except Exception:
    for path in (RUNTIME_INIT, ADAPTER, TEST):
        rel = str(path.relative_to(PROJECT))
        prior = target_state[rel]
        if prior["existed"]:
            backup = Path(prior["backup"])
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(backup, path)
            if sha256_file(path) != prior["sha256"]:
                raise RuntimeError(f"ROLLBACK_SHA_DIFFERS:{rel}")
        else:
            path.unlink(missing_ok=True)
    raise

adapter_sha = sha256_file(ADAPTER)
test_sha = sha256_file(TEST)
init_sha = sha256_file(RUNTIME_INIT)

classification = (
    "RUN_SCOPED_ESMFOLD_INPROCESS_OWNERSHIP_ADAPTER_IMPLEMENTED_AND_UNIT_"
    "VALIDATED_REFERENCED_CORE_SOURCES_BYTE_IDENTICAL_READY_FOR_EXACT_"
    "SAFE_PRIMITIVE_INTEGRATION_AUDIT_BEFORE_TERMINAL_ONLY_RUNNER"
)
next_stage = (
    "120F30E_R9F_C3_R8C13_R25_AUDIT_EXACT_SAFE_ESMFOLD_FACTORY_PREDICTOR_"
    "INTEGRATION_WITH_RUN_SCOPED_ADAPTER_AND_TERMINAL_ONLY_ENTRYPOINT"
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R24",
    "status": "PASS",
    "classification": classification,
    "adapter_path": str(ADAPTER.relative_to(PROJECT)),
    "adapter_sha256": adapter_sha,
    "adapter_test_path": str(TEST.relative_to(PROJECT)),
    "adapter_test_sha256": test_sha,
    "runtime_init_path": str(RUNTIME_INIT.relative_to(PROJECT)),
    "runtime_init_sha256": init_sha,
    "backup_manifest": str(BACKUP_MANIFEST),
    "backup_manifest_sha256": sha256_file(BACKUP_MANIFEST),
    "referenced_core_before": core_before,
    "referenced_core_after": core_after,
    "referenced_core_unchanged": core_after == core_before,
    "pytest_returncode": proc.returncode,
    "adapter_kind": r23.get("adapter_kind"),
    "terminal_entrypoint_created": False,
    "terminal_entrypoint_creation_deferred": True,
    "core_esmfold_source_modified": False,
    "core_terminal_source_modified": False,
    "source_modified": True,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "gpu_used": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": next_stage,
}
REPORT.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")

DETAILS.write_text("\n".join([
    f"CLASSIFICATION={classification}",
    f"ADAPTER={ADAPTER.relative_to(PROJECT)}",
    f"ADAPTER_SHA256={adapter_sha}",
    f"ADAPTER_TEST={TEST.relative_to(PROJECT)}",
    f"ADAPTER_TEST_SHA256={test_sha}",
    f"RUNTIME_INIT={RUNTIME_INIT.relative_to(PROJECT)}",
    f"RUNTIME_INIT_SHA256={init_sha}",
    f"BACKUP_MANIFEST={BACKUP_MANIFEST}",
    f"BACKUP_MANIFEST_SHA256={sha256_file(BACKUP_MANIFEST)}",
    "ADAPTER_KIND=OWN_INPROCESS_ESMFOLD_MODEL_OBJECT_PER_CONTROLLED_RUN",
    "START_ONCE_READY=true",
    "PREDICT_REUSE_READY=true",
    "HEALTH_READY=true",
    "OWNED_CLEANUP_READY=true",
    "CONTEXT_MANAGER_CLEANUP_READY=true",
    "BROAD_PROCESS_KILL_FORBIDDEN=true",
    "LEARNING_CYCLE_CONFIG_INHERITANCE_FORBIDDEN=true",
    "REFERENCED_CORE_SOURCE_UNCHANGED=true",
    "ADAPTER_UNIT_TESTS_PASS=true",
    "TERMINAL_ENTRYPOINT_CREATED=false",
    "TERMINAL_ENTRYPOINT_CREATION_DEFERRED=true",
    "CORE_ESMFOLD_SOURCE_MODIFIED=false",
    "CORE_TERMINAL_SOURCE_MODIFIED=false",
    "SOURCE_MODIFIED=true",
    "CHECKPOINT_MODIFIED=false",
    "REGISTRY_MODIFIED=false",
    "REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false",
    "WAVE2_MODIFIED=false",
    "GPU_USED=false",
    "MCTS_USED=false",
    "TERMINAL_EVALUATION_STARTED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    "PROMOTION_STARTED=false",
    f"NEXT={next_stage}",
]) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R24 FAILURE ====="
  tail -280 "$LOG"
  fail "$rc" "ESMFOLD_RUN_SCOPED_ADAPTER_IMPLEMENTATION_FAILED"
fi

grep -E \
'^(CLASSIFICATION|ADAPTER|ADAPTER_SHA256|ADAPTER_TEST|ADAPTER_TEST_SHA256|RUNTIME_INIT|RUNTIME_INIT_SHA256|BACKUP_MANIFEST|BACKUP_MANIFEST_SHA256|ADAPTER_KIND|START_ONCE_READY|PREDICT_REUSE_READY|HEALTH_READY|OWNED_CLEANUP_READY|CONTEXT_MANAGER_CLEANUP_READY|BROAD_PROCESS_KILL_FORBIDDEN|LEARNING_CYCLE_CONFIG_INHERITANCE_FORBIDDEN|REFERENCED_CORE_SOURCE_UNCHANGED|ADAPTER_UNIT_TESTS_PASS|TERMINAL_ENTRYPOINT_CREATED|TERMINAL_ENTRYPOINT_CREATION_DEFERRED|CORE_ESMFOLD_SOURCE_MODIFIED|CORE_TERMINAL_SOURCE_MODIFIED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
