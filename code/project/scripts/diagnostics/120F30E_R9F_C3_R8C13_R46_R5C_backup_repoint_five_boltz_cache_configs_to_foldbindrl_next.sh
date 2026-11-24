#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

OLD_CACHE="/public/ldx/x_proj/FoldBindRL/cache/boltz2"
NEW_CACHE="$PROJECT/cache/boltz2"

if [ ! -d "$PROJECT" ]; then
    echo "ERROR=PROJECT_NOT_FOUND"
    exit 2
fi
if [ ! -x "$PYTHON" ]; then
    echo "ERROR=PYTHON_NOT_EXECUTABLE"
    exit 2
fi

STAMP="$(date +%Y%m%d_%H%M%S)"
STAGE="120F30E_R9F_C3_R8C13_R46_R5C"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_exact_project_local_cache_path_repair_${STAMP}"
BACKUP="$PROJECT/backups/${STAGE}_before_cache_path_repair_${STAMP}"

mkdir -p "$OUT" "$BACKUP"

CONFIGS=(
  "configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json"
  "configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
  "configs/learning_cycles/pdl1_generic_v1_explore_v2_rootnoise_canary.json"
  "configs/learning_cycles/pdl1_generic_v1.json"
  "configs/learning_cycles/pdl1_generic_v1_explore_v1.json"
)

###############################################################################
# Preflight:
# - all five files exist;
# - JSON parses;
# - each file contains exactly one scalar value equal to OLD_CACHE;
# - no source/config modification before all checks pass.
###############################################################################

"$PYTHON" - "$PROJECT" "$OLD_CACHE" "${CONFIGS[@]}" \
>"$OUT/preflight.txt" 2>&1 <<'PY'
from __future__ import annotations
import json
import pathlib
import sys

P = pathlib.Path(sys.argv[1]).resolve()
OLD = sys.argv[2]
rels = sys.argv[3:]

def walk_count(obj):
    if isinstance(obj, dict):
        return sum(walk_count(v) for v in obj.values())
    if isinstance(obj, list):
        return sum(walk_count(v) for v in obj)
    return int(isinstance(obj, str) and obj == OLD)

total = 0
ok = True

print(f"EXPECTED_CONFIG_COUNT={len(rels)}")

for rel in rels:
    path = P / rel
    exists = path.is_file()
    print(f"CONFIG={rel}")
    print(f"CONFIG_EXISTS={str(exists).lower()}")
    if not exists:
        ok = False
        continue

    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        parse_ok = True
    except Exception as exc:
        data = None
        parse_ok = False
        print(f"JSON_ERROR={type(exc).__name__}:{exc}")
        ok = False

    print(f"JSON_PARSE_READY={str(parse_ok).lower()}")

    if not parse_ok:
        continue

    count = walk_count(data)
    total += count
    print(f"EXACT_OLD_CACHE_SCALAR_COUNT={count}")

    if count != 1:
        ok = False

print(f"TOTAL_EXACT_OLD_CACHE_SCALAR_COUNT={total}")
print(f"R46_R5C_PREFLIGHT_READY={str(ok and total == len(rels)).lower()}")
PY

PREFLIGHT_RC=$?

PREFLIGHT_READY="$(
  grep -E '^R46_R5C_PREFLIGHT_READY=' "$OUT/preflight.txt" \
  | tail -1 | cut -d= -f2 || true
)"

if [ "$PREFLIGHT_RC" -ne 0 ] || [ "$PREFLIGHT_READY" != "true" ]; then
    echo "CLASSIFICATION=R46_R5C_PREFLIGHT_FAILED"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "R46_R5C_STATUS=FAIL"
    echo "REPORT=$OUT/preflight.txt"
    exit 3
fi

###############################################################################
# Backup the exact five files and record hashes.
###############################################################################

{
  echo "STAGE=$STAGE"
  echo "STAMP=$STAMP"
  echo "PROJECT=$PROJECT"
  echo "OLD_CACHE=$OLD_CACHE"
  echo "NEW_CACHE=$NEW_CACHE"
  echo "CONFIG_COUNT=${#CONFIGS[@]}"
} > "$BACKUP/MANIFEST.txt"

for rel in "${CONFIGS[@]}"; do
    src="$PROJECT/$rel"
    dst="$BACKUP/$rel"
    mkdir -p "$(dirname "$dst")"
    cp -p "$src" "$dst"
    printf '%s  %s\n' "$(sha256sum "$src" | awk '{print $1}')" "$rel" \
      >> "$BACKUP/SHA256_BEFORE.txt"
done

###############################################################################
# Repair exactly five JSON scalar values.
# This is structural JSON editing, not sed/global text replacement.
###############################################################################

"$PYTHON" - "$PROJECT" "$OLD_CACHE" "$NEW_CACHE" "${CONFIGS[@]}" \
>"$OUT/repair.txt" 2>&1 <<'PY'
from __future__ import annotations
import json
import pathlib
import sys
import tempfile
import os

P = pathlib.Path(sys.argv[1]).resolve()
OLD = sys.argv[2]
NEW = sys.argv[3]
rels = sys.argv[4:]

def replace(obj):
    if isinstance(obj, dict):
        out = {}
        n = 0
        for k, v in obj.items():
            nv, c = replace(v)
            out[k] = nv
            n += c
        return out, n
    if isinstance(obj, list):
        out = []
        n = 0
        for v in obj:
            nv, c = replace(v)
            out.append(nv)
            n += c
        return out, n
    if isinstance(obj, str) and obj == OLD:
        return NEW, 1
    return obj, 0

total = 0

for rel in rels:
    path = P / rel
    original = path.read_text(encoding="utf-8")
    data = json.loads(original)

    new_data, count = replace(data)
    if count != 1:
        raise RuntimeError(
            f"{rel}: expected exactly one replacement, observed {count}"
        )

    # Preserve the original file formatting exactly. Only replace the one
    # exact JSON string scalar that preflight already proved exists once.
    old_json = json.dumps(OLD, ensure_ascii=False)
    new_json = json.dumps(NEW, ensure_ascii=False)
    if original.count(old_json) != 1:
        raise RuntimeError(
            f"{rel}: expected exactly one textual JSON scalar, "
            f"observed {original.count(old_json)}"
        )
    rendered = original.replace(old_json, new_json, 1)

    # Parse the rendered text before committing it.
    json.loads(rendered)

    fd, tmp_name = tempfile.mkstemp(
        prefix=path.name + ".",
        suffix=".tmp",
        dir=str(path.parent),
        text=True,
    )
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(rendered)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp_name, path)
    finally:
        if os.path.exists(tmp_name):
            os.unlink(tmp_name)

    total += count
    print(f"REPAIRED_CONFIG={rel}")
    print(f"REPLACEMENT_COUNT={count}")

print(f"TOTAL_REPLACEMENT_COUNT={total}")
print(f"EXACT_FIVE_CONFIG_REPAIR_READY={str(total == 5).lower()}")
PY

REPAIR_RC=$?

if [ "$REPAIR_RC" -ne 0 ]; then
    # Exact rollback from backups.
    for rel in "${CONFIGS[@]}"; do
        cp -p "$BACKUP/$rel" "$PROJECT/$rel"
    done
    echo "CLASSIFICATION=R46_R5C_REPAIR_FAILED_AND_ROLLED_BACK"
    echo "SOURCE_MODIFIED=false"
    echo "R46_R5C_STATUS=FAIL"
    echo "BACKUP=$BACKUP"
    echo "REPORT=$OUT/repair.txt"
    exit 4
fi

###############################################################################
# Establish project-local Boltz cache directory only.
# IMPORTANT: do NOT copy or symlink anything from old FoldBindRL here.
###############################################################################

mkdir -p "$NEW_CACHE"
chmod 750 "$NEW_CACHE" 2>/dev/null || true

###############################################################################
# Validation:
# 1) all five JSON files parse;
# 2) each contains exactly one NEW_CACHE scalar and zero OLD_CACHE scalar;
# 3) production/runtime surfaces have zero exact old-project references;
# 4) no symlink under new cache points to old project;
# 5) record before/after hashes.
###############################################################################

for rel in "${CONFIGS[@]}"; do
    printf '%s  %s\n' "$(sha256sum "$PROJECT/$rel" | awk '{print $1}')" "$rel" \
      >> "$BACKUP/SHA256_AFTER.txt"
done

"$PYTHON" - "$PROJECT" "$OLD_CACHE" "$NEW_CACHE" "${CONFIGS[@]}" \
>"$OUT/validation.txt" 2>&1 <<'PY'
from __future__ import annotations
import json
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
OLD_CACHE = sys.argv[2]
NEW_CACHE = sys.argv[3]
rels = sys.argv[4:]

OLD_PROJECT_RE = re.compile(
    r"/public/ldx/x_proj/FoldBindRL(?![A-Za-z0-9_])"
)

def count_value(obj, target):
    if isinstance(obj, dict):
        return sum(count_value(v, target) for v in obj.values())
    if isinstance(obj, list):
        return sum(count_value(v, target) for v in obj)
    return int(isinstance(obj, str) and obj == target)

configs_ok = True
new_total = 0
old_total = 0

for rel in rels:
    path = P / rel
    data = json.loads(path.read_text(encoding="utf-8"))
    old_count = count_value(data, OLD_CACHE)
    new_count = count_value(data, NEW_CACHE)
    old_total += old_count
    new_total += new_count

    print(f"CONFIG={rel}")
    print(f"OLD_CACHE_SCALAR_COUNT={old_count}")
    print(f"NEW_CACHE_SCALAR_COUNT={new_count}")

    if old_count != 0 or new_count != 1:
        configs_ok = False

roots = [
    P / "src",
    P / "scripts" / "run",
    P / "scripts" / "workers",
    P / "scripts" / "data",
    P / "configs",
]

suffixes = {
    ".py", ".sh", ".json", ".jsonl", ".yaml", ".yml",
    ".toml", ".ini", ".cfg", ".txt"
}

old_refs = []

for root in roots:
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        if path.suffix.lower() not in suffixes:
            continue
        try:
            if path.stat().st_size > 5_000_000:
                continue
            lines = path.read_text(
                encoding="utf-8",
                errors="ignore",
            ).splitlines()
        except OSError:
            continue

        for lineno, line in enumerate(lines, 1):
            if OLD_PROJECT_RE.search(line):
                old_refs.append(
                    (
                        str(path.relative_to(P)),
                        lineno,
                        line.strip(),
                    )
                )

new_cache = pathlib.Path(NEW_CACHE)
old_root = pathlib.Path("/public/ldx/x_proj/FoldBindRL")
bad_symlinks = []

if new_cache.exists():
    for path in new_cache.rglob("*"):
        if not path.is_symlink():
            continue
        resolved = path.resolve(strict=False)
        try:
            resolved.relative_to(old_root)
            bad_symlinks.append((str(path), str(resolved)))
        except ValueError:
            pass

print(f"TOTAL_OLD_CACHE_SCALAR_COUNT_AFTER={old_total}")
print(f"TOTAL_NEW_CACHE_SCALAR_COUNT_AFTER={new_total}")
print(f"EXACT_OLD_PROJECT_RUNTIME_REFERENCE_COUNT_AFTER={len(old_refs)}")

for rel, lineno, line in old_refs:
    print(f"OLD_RUNTIME_REF {rel}:{lineno} {line[:1000]}")

print(f"OLD_PROJECT_CACHE_SYMLINK_COUNT_AFTER={len(bad_symlinks)}")

for src, dst in bad_symlinks:
    print(f"BAD_SYMLINK {src} -> {dst}")

cache_dir_ready = new_cache.is_dir()

print(f"FOLDBINDRL_NEXT_BOLTZ_CACHE_DIR_READY={str(cache_dir_ready).lower()}")

assets = {
    "boltz2_conf.ckpt": new_cache / "boltz2_conf.ckpt",
    "mols.tar": new_cache / "mols.tar",
}
asset_ready = True
for name, path in assets.items():
    exists = path.is_file()
    asset_ready = asset_ready and exists
    print(f"BOLTZ_LOCAL_ASSET={name}")
    print(f"BOLTZ_LOCAL_ASSET_EXISTS={str(exists).lower()}")
    print(f"BOLTZ_LOCAL_ASSET_SIZE={path.stat().st_size if exists else 0}")

print(f"FIRST_REAL_BOLTZ_SMOKE_ASSET_READY={str(asset_ready).lower()}")

isolation_ready = (
    configs_ok
    and old_total == 0
    and new_total == 5
    and len(old_refs) == 0
    and len(bad_symlinks) == 0
    and cache_dir_ready
)

print(f"FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY={str(isolation_ready).lower()}")
print(f"R46_R6_PROJECT_ISOLATION_INPUT_READY={str(isolation_ready).lower()}")
print("OLD_FOLDBINDRL_CACHE_CONTENT_COPIED=false")
print("OLD_FOLDBINDRL_CACHE_SYMLINK_CREATED=false")
PY

VALIDATION_RC=$?

ISOLATION_READY="$(
  grep -E '^FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY=' \
    "$OUT/validation.txt" | tail -1 | cut -d= -f2 || true
)"

ASSET_READY="$(
  grep -E '^FIRST_REAL_BOLTZ_SMOKE_ASSET_READY=' \
    "$OUT/validation.txt" | tail -1 | cut -d= -f2 || true
)"

STATUS="PASS"

if [ "$VALIDATION_RC" -ne 0 ] || [ "$ISOLATION_READY" != "true" ]; then
    # Roll back the five config edits on validation failure.
    for rel in "${CONFIGS[@]}"; do
        cp -p "$BACKUP/$rel" "$PROJECT/$rel"
    done
    STATUS="FAIL"
fi

{
    echo "CLASSIFICATION=R46_R5C_FIVE_BOLTZ_CACHE_CONFIG_REFERENCES_REPOINTED_TO_FOLDBINDRL_NEXT_PROJECT_LOCAL_CACHE"
    echo "PROJECT=$PROJECT"
    echo "BACKUP=$BACKUP"
    echo "OLD_CACHE=$OLD_CACHE"
    echo "NEW_CACHE=$NEW_CACHE"
    if [ "$STATUS" = "PASS" ]; then
        echo "SOURCE_CONFIGS_MODIFIED=true"
    else
        echo "SOURCE_CONFIGS_MODIFIED=false"
    fi
    echo "SRC_FOLDBINDRL_MODIFIED=false"
    echo "CACHE_DIRECTORY_CREATED=true"
    echo "OLD_FOLDBINDRL_CACHE_CONTENT_COPIED=false"
    echo "OLD_FOLDBINDRL_CACHE_SYMLINK_CREATED=false"
    echo "GPU_USED=false"
    echo "ESMFOLD_INFERENCE_EXECUTED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"
    echo "TERMINAL_EVALUATION_STARTED=false"
    echo "MCTS_USED=false"
    echo "NATIVE_BACKUP_STARTED=false"
    echo "TRAINING_STARTED=false"

    grep -E \
'^(TOTAL_OLD_CACHE_SCALAR_COUNT_AFTER|TOTAL_NEW_CACHE_SCALAR_COUNT_AFTER|EXACT_OLD_PROJECT_RUNTIME_REFERENCE_COUNT_AFTER|OLD_PROJECT_CACHE_SYMLINK_COUNT_AFTER|FOLDBINDRL_NEXT_BOLTZ_CACHE_DIR_READY|FIRST_REAL_BOLTZ_SMOKE_ASSET_READY|FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY|R46_R6_PROJECT_ISOLATION_INPUT_READY)=' \
      "$OUT/validation.txt" || true

    if [ "$STATUS" = "PASS" ]; then
        echo "R46_R5C_ROLLBACK_EXECUTED=false"
        echo "R46_R6_SOURCE_IMPLEMENTATION_ALLOWED=true"
        if [ "$ASSET_READY" = "true" ]; then
            echo "BOLTZ_ASSET_STAGING_REQUIRED_BEFORE_REAL_SMOKE=false"
        else
            echo "BOLTZ_ASSET_STAGING_REQUIRED_BEFORE_REAL_SMOKE=true"
        fi
        echo "NEXT=120F30E_R9F_C3_R8C13_R46_R6_BACKUP_IMPLEMENT_RUN_SCOPED_RESIDENT_BOLTZ_NONEXECUTING"
    else
        echo "R46_R5C_ROLLBACK_EXECUTED=true"
        echo "R46_R6_SOURCE_IMPLEMENTATION_ALLOWED=false"
        echo "NEXT=REVIEW_R46_R5C_VALIDATION_FAILURE"
    fi

    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R5C_STATUS=$STATUS"
    echo "PREFLIGHT=$OUT/preflight.txt"
    echo "REPAIR_REPORT=$OUT/repair.txt"
    echo "VALIDATION=$OUT/validation.txt"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$STATUS" = "PASS" ]
