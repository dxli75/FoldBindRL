#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
BOLTZ_PYTHON="${BOLTZ_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python}"

# Explicit one-time source for immutable third-party Boltz assets.
# This is a staging source only; it will not remain a runtime dependency.
BOLTZ_ASSET_SOURCE="${BOLTZ_ASSET_SOURCE:-/public/ldx/x_proj/FoldBindRL/cache/boltz2}"

STAGE="120F30E_R9F_C3_R8C13_R46_R6A"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_project_local_boltz_asset_staging_${STAMP}"
DEST="$PROJECT/cache/boltz2"
STAGING="$PROJECT/cache/.boltz2_${STAGE}_staging_${STAMP}"
PROVENANCE_NAME="ASSET_PROVENANCE_R46_R6A.json"
LOG="$OUT/staging.log"

WORKER="$PROJECT/scripts/workers/boltz_resident_jsonl_worker.py"
CLIENT="$PROJECT/src/foldbindrl/runtime/boltz_resident_worker_client.py"
ADAPTER="$PROJECT/src/foldbindrl/runtime/terminal_boltz_resident_artifact_adapter.py"
ENTRY="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"

EXPECTED_WORKER_SHA="7e0084c35939eae301dfcf18ec866f2ebc0fb32190a7fa2d14030f817a68f5bc"
EXPECTED_CLIENT_SHA="9c73ebd62b8ea2b64ebb67ca0cd71f8690623d5f43b7d10ffa96c2c842c01ae9"
EXPECTED_ADAPTER_SHA="78e607b27babca39526262f887ad0e07d7afe04918874b171cd7eba014e27806"
EXPECTED_ENTRY_SHA="5d2974da6274113e33c0967842be45dd8780231439573bf86de4843604224c8f"

mkdir -p "$OUT"
: > "$LOG"

fail() {
    local rc="$1"
    shift
    printf 'ERROR=%s\n' "$*" | tee -a "$LOG"
    exit "$rc"
}

sha() {
    sha256sum "$1" | awk '{print $1}'
}

cleanup_staging() {
    if [ -d "$STAGING" ]; then
        rm -rf "$STAGING"
    fi
}
trap cleanup_staging EXIT

###############################################################################
# Preflight: R46_R6_R1 must remain installed exactly.
###############################################################################

[ -d "$PROJECT" ] || fail 2 "PROJECT_NOT_FOUND"
[ -x "$PYTHON" ] || fail 2 "MAIN_PYTHON_NOT_EXECUTABLE"
[ -x "$BOLTZ_PYTHON" ] || fail 2 "BOLTZ_PYTHON_NOT_EXECUTABLE"

for spec in \
    "$WORKER:$EXPECTED_WORKER_SHA" \
    "$CLIENT:$EXPECTED_CLIENT_SHA" \
    "$ADAPTER:$EXPECTED_ADAPTER_SHA" \
    "$ENTRY:$EXPECTED_ENTRY_SHA"
do
    path="${spec%%:*}"
    expected="${spec##*:}"
    [ -s "$path" ] || fail 3 "R46_R6_R1_FILE_MISSING:$path"
    observed="$(sha "$path")"
    [ "$observed" = "$expected" ] \
        || fail 3 "R46_R6_R1_FILE_SHA_DIFFERS:$path:$observed"
done

BOLTZ_VERSION="$(
    "$BOLTZ_PYTHON" - <<'PY'
import importlib.metadata
print(importlib.metadata.version("boltz"))
PY
)"
[ "$BOLTZ_VERSION" = "2.2.1" ] \
    || fail 4 "BOLTZ_VERSION_DIFFERS:$BOLTZ_VERSION"

###############################################################################
# Source asset audit.
#
# Required Boltz-2 immutable runtime assets:
#   mols.tar
#   mols/
#   boltz2_conf.ckpt
#   boltz2_aff.ckpt
#
# Nothing else from the old project is imported.
###############################################################################

SOURCE="$(readlink -f "$BOLTZ_ASSET_SOURCE")"
[ -d "$SOURCE" ] || fail 5 "BOLTZ_ASSET_SOURCE_NOT_DIRECTORY:$SOURCE"
[ ! -L "$BOLTZ_ASSET_SOURCE" ] \
    || fail 5 "BOLTZ_ASSET_SOURCE_ROOT_SYMLINK_FORBIDDEN"

for asset in mols.tar boltz2_conf.ckpt boltz2_aff.ckpt; do
    [ -s "$SOURCE/$asset" ] \
        || fail 5 "SOURCE_IMMUTABLE_ASSET_MISSING_OR_EMPTY:$asset"
done

[ -d "$SOURCE/mols" ] \
    || fail 5 "SOURCE_MOLS_DIRECTORY_MISSING"

SOURCE_MOLS_FILE_COUNT="$(
    find "$SOURCE/mols" -type f 2>/dev/null | wc -l
)"
[ "$SOURCE_MOLS_FILE_COUNT" -gt 0 ] \
    || fail 5 "SOURCE_MOLS_DIRECTORY_EMPTY"

SOURCE_SYMLINK_COUNT="$(
    find "$SOURCE/mols" -type l 2>/dev/null | wc -l
)"
[ "$SOURCE_SYMLINK_COUNT" -eq 0 ] \
    || fail 5 "SOURCE_MOLS_CONTAINS_SYMLINKS:$SOURCE_SYMLINK_COUNT"

# The destination created by R46_R5C must still be empty.
[ -d "$DEST" ] || fail 6 "PROJECT_LOCAL_BOLTZ_CACHE_DIRECTORY_MISSING"
DEST_ENTRY_COUNT="$(
    find "$DEST" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l
)"
[ "$DEST_ENTRY_COUNT" -eq 0 ] \
    || fail 6 "PROJECT_LOCAL_BOLTZ_CACHE_NOT_EMPTY"

###############################################################################
# Canonical source fingerprint + strong content tree hash + capacity check.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$SOURCE" "$DEST" \
  >"$OUT/source_asset_audit.json" <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import shutil
import sys

P = pathlib.Path(sys.argv[1]).resolve()
source = pathlib.Path(sys.argv[2]).resolve()
dest = pathlib.Path(sys.argv[3]).resolve()

sys.path.insert(0, str(P / "src"))
from foldbindrl.workers.boltz2_cli_complex import audit_boltz2_offline_assets

def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for block in iter(lambda: fh.read(8 * 1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

def tree_content_hash(root: pathlib.Path):
    h = hashlib.sha256()
    count = 0
    total = 0
    for path in sorted((p for p in root.rglob("*") if p.is_file()), key=lambda p: p.relative_to(root).as_posix()):
        rel = path.relative_to(root).as_posix()
        digest = sha256_file(path)
        size = path.stat().st_size
        h.update(rel.encode("utf-8"))
        h.update(b"\0")
        h.update(str(size).encode("ascii"))
        h.update(b"\0")
        h.update(digest.encode("ascii"))
        h.update(b"\n")
        count += 1
        total += size
    return h.hexdigest(), count, total

canonical = audit_boltz2_offline_assets(source)
mols_tree_sha, mols_count, mols_bytes = tree_content_hash(source / "mols")

required = {
    name: source / name
    for name in ("mols.tar", "boltz2_conf.ckpt", "boltz2_aff.ckpt")
}
top_level_bytes = sum(path.stat().st_size for path in required.values())
required_total_bytes = top_level_bytes + mols_bytes

usage = shutil.disk_usage(dest.parent)
capacity_ready = usage.free > required_total_bytes + 512 * 1024 * 1024

doc = {
    "contract": "foldbindrl-next-boltz2-immutable-asset-staging-preflight-v1",
    "source_root": str(source),
    "destination_root": str(dest),
    "source_offline_asset_contract": canonical["contract"],
    "source_offline_asset_fingerprint": canonical["offline_asset_fingerprint"],
    "source_mols_inventory_sha256": canonical["mols_inventory_sha256"],
    "source_mols_file_count": canonical["mols_file_count"],
    "source_mols_total_bytes": canonical["mols_total_bytes"],
    "source_mols_content_tree_sha256": mols_tree_sha,
    "source_strong_mols_file_count": mols_count,
    "source_strong_mols_total_bytes": mols_bytes,
    "source_required_file_sha256": {
        name: sha256_file(path)
        for name, path in required.items()
    },
    "source_required_file_size": {
        name: path.stat().st_size
        for name, path in required.items()
    },
    "source_total_copy_bytes": required_total_bytes,
    "destination_free_bytes_before": usage.free,
    "capacity_ready": capacity_ready,
}

print(json.dumps(doc, indent=2, sort_keys=True))
PY

grep -q '"capacity_ready": true' "$OUT/source_asset_audit.json" \
    || fail 7 "INSUFFICIENT_DESTINATION_CAPACITY"

SOURCE_FINGERPRINT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["source_offline_asset_fingerprint"])' \
      "$OUT/source_asset_audit.json"
)"
SOURCE_TREE_SHA="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["source_mols_content_tree_sha256"])' \
      "$OUT/source_asset_audit.json"
)"

###############################################################################
# Independent copy into a project-local staging directory.
#
# --reflink=never: no copy-on-write sharing.
# No symlinks / hardlinks are created intentionally.
###############################################################################

mkdir -p "$STAGING"

cp -a --reflink=never "$SOURCE/mols.tar" "$STAGING/mols.tar"
cp -a --reflink=never "$SOURCE/boltz2_conf.ckpt" "$STAGING/boltz2_conf.ckpt"
cp -a --reflink=never "$SOURCE/boltz2_aff.ckpt" "$STAGING/boltz2_aff.ckpt"
cp -a --reflink=never "$SOURCE/mols" "$STAGING/mols"

###############################################################################
# Validate staging copy against source.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$SOURCE" "$STAGING" "$SOURCE_FINGERPRINT" "$SOURCE_TREE_SHA" \
  >"$OUT/staged_asset_validation.json" <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import sys

P = pathlib.Path(sys.argv[1]).resolve()
source = pathlib.Path(sys.argv[2]).resolve()
staged = pathlib.Path(sys.argv[3]).resolve()
expected_fp = sys.argv[4]
expected_tree = sys.argv[5]

sys.path.insert(0, str(P / "src"))
from foldbindrl.workers.boltz2_cli_complex import audit_boltz2_offline_assets

def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for block in iter(lambda: fh.read(8 * 1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

def tree_content_hash(root: pathlib.Path):
    h = hashlib.sha256()
    count = 0
    total = 0
    shared_inode_count = 0

    for dst in sorted((p for p in root.rglob("*") if p.is_file()), key=lambda p: p.relative_to(root).as_posix()):
        rel = dst.relative_to(root).as_posix()
        src = source / "mols" / rel
        digest = sha256_file(dst)
        size = dst.stat().st_size
        h.update(rel.encode("utf-8"))
        h.update(b"\0")
        h.update(str(size).encode("ascii"))
        h.update(b"\0")
        h.update(digest.encode("ascii"))
        h.update(b"\n")
        count += 1
        total += size

        if src.is_file():
            a = src.stat()
            b = dst.stat()
            if a.st_dev == b.st_dev and a.st_ino == b.st_ino:
                shared_inode_count += 1

    return h.hexdigest(), count, total, shared_inode_count

canonical = audit_boltz2_offline_assets(staged)
tree_sha, count, total, shared_mols = tree_content_hash(staged / "mols")

required = ("mols.tar", "boltz2_conf.ckpt", "boltz2_aff.ckpt")
top_shared = 0
required_match = True
required_rows = {}

for name in required:
    src = source / name
    dst = staged / name
    ssha = sha256_file(src)
    dsha = sha256_file(dst)
    match = ssha == dsha and src.stat().st_size == dst.stat().st_size
    required_match = required_match and match
    a = src.stat()
    b = dst.stat()
    shared = a.st_dev == b.st_dev and a.st_ino == b.st_ino
    top_shared += int(shared)
    required_rows[name] = {
        "source_sha256": ssha,
        "staged_sha256": dsha,
        "match": match,
        "shared_inode": shared,
    }

symlinks = [str(p.relative_to(staged)) for p in staged.rglob("*") if p.is_symlink()]

ready = (
    canonical["offline_asset_fingerprint"] == expected_fp
    and tree_sha == expected_tree
    and required_match
    and top_shared == 0
    and shared_mols == 0
    and not symlinks
)

doc = {
    "contract": "foldbindrl-next-boltz2-immutable-asset-staging-copy-validation-v1",
    "staged_offline_asset_fingerprint": canonical["offline_asset_fingerprint"],
    "staged_mols_inventory_sha256": canonical["mols_inventory_sha256"],
    "staged_mols_content_tree_sha256": tree_sha,
    "staged_mols_file_count": count,
    "staged_mols_total_bytes": total,
    "required_file_validation": required_rows,
    "top_level_shared_inode_count": top_shared,
    "mols_shared_inode_count": shared_mols,
    "symlink_count": len(symlinks),
    "ready": ready,
}
print(json.dumps(doc, indent=2, sort_keys=True))
PY

grep -q '"ready": true' "$OUT/staged_asset_validation.json" \
    || fail 8 "STAGED_ASSET_VALIDATION_FAILED"

###############################################################################
# Commit: replace the intentionally empty FoldBindRL_next/cache/boltz2
# directory with the already-validated independent staging directory.
###############################################################################

rmdir "$DEST"
mv "$STAGING" "$DEST"

find "$DEST" -type d -exec chmod 750 {} +
find "$DEST" -type f -exec chmod 640 {} +

###############################################################################
# Project-local post-commit audit + provenance.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$SOURCE" "$DEST" "$OUT/source_asset_audit.json" \
  >"$OUT/destination_asset_audit.json" <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
source = pathlib.Path(sys.argv[2]).resolve()
dest = pathlib.Path(sys.argv[3]).resolve()
preflight = json.loads(pathlib.Path(sys.argv[4]).read_text(encoding="utf-8"))

sys.path.insert(0, str(P / "src"))
from foldbindrl.workers.boltz2_cli_complex import audit_boltz2_offline_assets

def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for block in iter(lambda: fh.read(8 * 1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

def tree_hash(root: pathlib.Path):
    h = hashlib.sha256()
    count = 0
    total = 0
    for path in sorted((p for p in root.rglob("*") if p.is_file()), key=lambda p: p.relative_to(root).as_posix()):
        rel = path.relative_to(root).as_posix()
        digest = sha256_file(path)
        size = path.stat().st_size
        h.update(rel.encode("utf-8"))
        h.update(b"\0")
        h.update(str(size).encode("ascii"))
        h.update(b"\0")
        h.update(digest.encode("ascii"))
        h.update(b"\n")
        count += 1
        total += size
    return h.hexdigest(), count, total

source_canonical = audit_boltz2_offline_assets(source)
dest_canonical = audit_boltz2_offline_assets(dest)
dest_tree_sha, dest_count, dest_bytes = tree_hash(dest / "mols")

required_names = ("mols.tar", "boltz2_conf.ckpt", "boltz2_aff.ckpt")
required_equal = True
shared_top = 0
for name in required_names:
    src = source / name
    dst = dest / name
    required_equal = (
        required_equal
        and sha256_file(src) == sha256_file(dst)
        and src.stat().st_size == dst.stat().st_size
    )
    a = src.stat()
    b = dst.stat()
    shared_top += int(a.st_dev == b.st_dev and a.st_ino == b.st_ino)

shared_mols = 0
for dst in (p for p in (dest / "mols").rglob("*") if p.is_file()):
    rel = dst.relative_to(dest / "mols")
    src = source / "mols" / rel
    if src.is_file():
        a = src.stat()
        b = dst.stat()
        shared_mols += int(a.st_dev == b.st_dev and a.st_ino == b.st_ino)

symlink_count = sum(1 for p in dest.rglob("*") if p.is_symlink())

# Production/runtime paths must still contain zero exact old-project references.
old_re = re.compile(r"/public/ldx/x_proj/FoldBindRL(?![A-Za-z0-9_])")
old_refs = []
for root in (
    P / "src",
    P / "scripts/run",
    P / "scripts/workers",
    P / "scripts/data",
    P / "configs",
):
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in {
            ".py", ".sh", ".json", ".jsonl", ".yaml", ".yml",
            ".toml", ".ini", ".cfg", ".txt"
        }:
            continue
        try:
            lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
        except OSError:
            continue
        for lineno, line in enumerate(lines, 1):
            if old_re.search(line):
                old_refs.append((str(path.relative_to(P)), lineno, line.strip()))

source_unchanged = (
    source_canonical["offline_asset_fingerprint"]
    == preflight["source_offline_asset_fingerprint"]
)

ready = (
    source_unchanged
    and dest_canonical["offline_asset_fingerprint"]
        == preflight["source_offline_asset_fingerprint"]
    and dest_tree_sha == preflight["source_mols_content_tree_sha256"]
    and dest_count == preflight["source_strong_mols_file_count"]
    and dest_bytes == preflight["source_strong_mols_total_bytes"]
    and required_equal
    and shared_top == 0
    and shared_mols == 0
    and symlink_count == 0
    and len(old_refs) == 0
)

doc = {
    "contract": "foldbindrl-next-boltz2-immutable-runtime-assets-v1",
    "source_root": str(source),
    "destination_root": str(dest),
    "copy_semantics": "one-time-independent-copy-no-runtime-dependency",
    "source_unchanged": source_unchanged,
    "source_offline_asset_fingerprint":
        source_canonical["offline_asset_fingerprint"],
    "destination_offline_asset_fingerprint":
        dest_canonical["offline_asset_fingerprint"],
    "fingerprint_equal":
        source_canonical["offline_asset_fingerprint"]
        == dest_canonical["offline_asset_fingerprint"],
    "destination_mols_inventory_sha256":
        dest_canonical["mols_inventory_sha256"],
    "destination_mols_content_tree_sha256": dest_tree_sha,
    "destination_mols_file_count": dest_count,
    "destination_mols_total_bytes": dest_bytes,
    "required_file_content_equal": required_equal,
    "top_level_shared_inode_count": shared_top,
    "mols_shared_inode_count": shared_mols,
    "symlink_count": symlink_count,
    "exact_old_project_runtime_reference_count": len(old_refs),
    "runtime_dependency_on_source": False,
    "project_local_asset_ready": ready,
}
print(json.dumps(doc, indent=2, sort_keys=True))
PY

grep -q '"project_local_asset_ready": true' "$OUT/destination_asset_audit.json" \
    || fail 9 "DESTINATION_ASSET_POSTCOMMIT_AUDIT_FAILED"

###############################################################################
# Nonexecuting Boltz 2.2.1 API import compatibility.
# Imports API only; does not construct/load Boltz2 and does not call predict().
###############################################################################

CUDA_VISIBLE_DEVICES="" \
BOLTZ_CACHE="$DEST" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$BOLTZ_PYTHON" - >"$OUT/boltz_221_api_import_audit.txt" 2>&1 <<'PY'
from __future__ import annotations

import importlib.metadata
import inspect

from boltz.data.module.inferencev2 import Boltz2InferenceDataModule
from boltz.data.types import Manifest
from boltz.data.write.writer import BoltzWriter
from boltz.main import (
    Boltz2DiffusionParams,
    BoltzProcessedInput,
    BoltzSteeringParams,
    MSAModuleArgs,
    PairformerArgsV2,
    filter_inputs_structure,
    process_inputs,
)
from boltz.model.models.boltz2 import Boltz2

version = importlib.metadata.version("boltz")
assert version == "2.2.1"
assert hasattr(Boltz2, "load_from_checkpoint")
assert callable(process_inputs)
assert callable(filter_inputs_structure)

print(f"BOLTZ_INSTALLED_VERSION={version}")
print(
    "BOLTZ2_INFERENCE_DATAMODULE_SIGNATURE="
    + str(inspect.signature(Boltz2InferenceDataModule))
)
print("BOLTZ_WRITER_SIGNATURE=" + str(inspect.signature(BoltzWriter)))
print("PROCESS_INPUTS_SIGNATURE=" + str(inspect.signature(process_inputs)))
print(
    "FILTER_INPUTS_STRUCTURE_SIGNATURE="
    + str(inspect.signature(filter_inputs_structure))
)
print("BOLTZ2_LOAD_FROM_CHECKPOINT_PRESENT=true")
print("BOLTZ_221_RESIDENT_API_IMPORT_READY=true")
print("BOLTZ_MODEL_CONSTRUCTED=false")
print("BOLTZ_CHECKPOINT_LOADED=false")
PY

grep -q '^BOLTZ_221_RESIDENT_API_IMPORT_READY=true$' \
    "$OUT/boltz_221_api_import_audit.txt" \
    || fail 10 "BOLTZ_221_RESIDENT_API_IMPORT_NOT_READY"

###############################################################################
# Write provenance into the new project-local immutable cache.
###############################################################################

"$PYTHON" - "$PROJECT" "$SOURCE" "$DEST" \
  "$OUT/source_asset_audit.json" \
  "$OUT/destination_asset_audit.json" \
  >"$DEST/$PROVENANCE_NAME" <<'PY'
from __future__ import annotations

import datetime
import json
import pathlib
import sys

project = pathlib.Path(sys.argv[1]).resolve()
source = pathlib.Path(sys.argv[2]).resolve()
dest = pathlib.Path(sys.argv[3]).resolve()
source_doc = json.loads(pathlib.Path(sys.argv[4]).read_text(encoding="utf-8"))
dest_doc = json.loads(pathlib.Path(sys.argv[5]).read_text(encoding="utf-8"))

doc = {
    "contract":
        "foldbindrl-next-boltz2-immutable-runtime-asset-provenance-v1",
    "created_at_utc":
        datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "project_root": str(project),
    "destination_root": str(dest),
    "source_root_at_staging_time": str(source),
    "source_role":
        "one-time immutable third-party asset import only",
    "runtime_dependency_on_source": False,
    "source_modified": False,
    "symlink_created": False,
    "hardlink_created": False,
    "generated_prediction_data_imported": False,
    "generated_request_cache_imported": False,
    "generated_result_cache_imported": False,
    "offline_asset_fingerprint":
        dest_doc["destination_offline_asset_fingerprint"],
    "mols_inventory_sha256":
        dest_doc["destination_mols_inventory_sha256"],
    "mols_content_tree_sha256":
        dest_doc["destination_mols_content_tree_sha256"],
    "mols_file_count":
        dest_doc["destination_mols_file_count"],
    "mols_total_bytes":
        dest_doc["destination_mols_total_bytes"],
    "required_file_sha256":
        source_doc["source_required_file_sha256"],
    "required_file_size":
        source_doc["source_required_file_size"],
}
print(json.dumps(doc, indent=2, sort_keys=True))
PY

chmod 640 "$DEST/$PROVENANCE_NAME"

###############################################################################
# Quiet summary.
###############################################################################

DEST_FP="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["destination_offline_asset_fingerprint"])' \
      "$OUT/destination_asset_audit.json"
)"
DEST_TREE="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["destination_mols_content_tree_sha256"])' \
      "$OUT/destination_asset_audit.json"
)"
DEST_MOLS_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["destination_mols_file_count"])' \
      "$OUT/destination_asset_audit.json"
)"
DEST_MOLS_BYTES="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["destination_mols_total_bytes"])' \
      "$OUT/destination_asset_audit.json"
)"
SHARED_TOP="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["top_level_shared_inode_count"])' \
      "$OUT/destination_asset_audit.json"
)"
SHARED_MOLS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["mols_shared_inode_count"])' \
      "$OUT/destination_asset_audit.json"
)"
DEST_SYMLINKS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["symlink_count"])' \
      "$OUT/destination_asset_audit.json"
)"
OLD_RUNTIME_REFS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["exact_old_project_runtime_reference_count"])' \
      "$OUT/destination_asset_audit.json"
)"

{
    echo "CLASSIFICATION=R46_R6A_FOLDBINDRL_NEXT_PROJECT_LOCAL_BOLTZ2_IMMUTABLE_ASSETS_STAGED_WITH_PROVENANCE"
    echo "SOURCE_ASSET_ROOT=$SOURCE"
    echo "DEST_ASSET_ROOT=$DEST"
    echo "SOURCE_ROLE=ONE_TIME_IMMUTABLE_ASSET_IMPORT_ONLY"
    echo "RUNTIME_DEPENDENCY_ON_OLD_PROJECT=false"
    echo "OLD_PROJECT_SOURCE_MODIFIED=false"
    echo "OLD_PROJECT_GENERATED_DATA_IMPORTED=false"
    echo "OLD_PROJECT_PREDICTION_CACHE_IMPORTED=false"
    echo "OLD_PROJECT_SYMLINK_CREATED=false"
    echo "OLD_PROJECT_HARDLINK_CREATED=false"
    echo "CACHE_MODIFIED=true"
    echo "SOURCE_MODIFIED=false"
    echo "GPU_USED=false"
    echo "BOLTZ_MODEL_CONSTRUCTED=false"
    echo "BOLTZ_MODEL_LOADED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"
    echo "TERMINAL_EVALUATION_STARTED=false"
    echo "MCTS_USED=false"
    echo "NATIVE_BACKUP_STARTED=false"
    echo "TRAINING_STARTED=false"

    echo "SOURCE_OFFLINE_ASSET_FINGERPRINT=$SOURCE_FINGERPRINT"
    echo "DEST_OFFLINE_ASSET_FINGERPRINT=$DEST_FP"
    echo "SOURCE_DEST_ASSET_FINGERPRINT_EQUAL=$([ "$SOURCE_FINGERPRINT" = "$DEST_FP" ] && echo true || echo false)"
    echo "SOURCE_MOLS_CONTENT_TREE_SHA256=$SOURCE_TREE_SHA"
    echo "DEST_MOLS_CONTENT_TREE_SHA256=$DEST_TREE"
    echo "SOURCE_DEST_MOLS_CONTENT_TREE_EQUAL=$([ "$SOURCE_TREE_SHA" = "$DEST_TREE" ] && echo true || echo false)"
    echo "DEST_MOLS_FILE_COUNT=$DEST_MOLS_COUNT"
    echo "DEST_MOLS_TOTAL_BYTES=$DEST_MOLS_BYTES"
    echo "SOURCE_DEST_TOP_LEVEL_SHARED_INODE_COUNT=$SHARED_TOP"
    echo "SOURCE_DEST_MOLS_SHARED_INODE_COUNT=$SHARED_MOLS"
    echo "DEST_SYMLINK_COUNT=$DEST_SYMLINKS"
    echo "EXACT_OLD_PROJECT_RUNTIME_REFERENCE_COUNT=$OLD_RUNTIME_REFS"
    echo "BOLTZ_221_RESIDENT_API_IMPORT_READY=true"
    echo "PROJECT_LOCAL_BOLTZ_IMMUTABLE_ASSET_READY=true"
    echo "FIRST_REAL_BOLTZ_SMOKE_ASSET_READY=true"
    echo "R46_R7_REAL_RESIDENT_LIFECYCLE_SMOKE_INPUT_READY=true"
    echo "REAL_TERMINAL_EXECUTION_ALLOWED=false"
    echo "NEXT=120F30E_R9F_C3_R8C13_R46_R7_EXECUTE_FIRST_REAL_RUN_SCOPED_RESIDENT_BOLTZ_LIFECYCLE_SMOKE_ON_GPU3"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R6A_STATUS=PASS"
    echo "PROVENANCE=$DEST/$PROVENANCE_NAME"
    echo "SOURCE_AUDIT=$OUT/source_asset_audit.json"
    echo "DEST_AUDIT=$OUT/destination_asset_audit.json"
    echo "API_IMPORT_AUDIT=$OUT/boltz_221_api_import_audit.txt"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

# Keep the committed destination. The EXIT trap only removes STAGING, which
# no longer exists after the successful mv.
