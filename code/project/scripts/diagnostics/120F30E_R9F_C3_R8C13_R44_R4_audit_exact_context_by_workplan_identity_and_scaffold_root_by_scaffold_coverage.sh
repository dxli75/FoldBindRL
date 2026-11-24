#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R44_R4"
TMP_ROOT="/tmp/a_x"

R44R3_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_R3_monomer_context_scaffold_provenance.json"
R44R3_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R44_R3_audit_exact_monomer_context_artifact_and_scaffold_root_provenance.sh"
R44R3_SCRIPT_SHA="064e39c7da6698183a5e6e60d7da95f11efd98bd600bccbfaf2eaa0338e7f707"

R44R2_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_R2_exact_remaining_provenance.json"

LEGACY_AUTH_SHA="cc8c9c2950979c0074efb6d23391c7de6be6ff3bcbccea222e0bc40c86c5ed72"
LEGACY_AUTH="$PROJECT/cache/controlled_terminal_only_legacy_invocation_authorities/${LEGACY_AUTH_SHA}.json"

RUNTIME_AUTH_SHA="9c2970f078266cf4fce38cb1353b36dc01cb29ea98122b131c856d4074c44ab4"
RUNTIME_AUTH="$PROJECT/cache/controlled_terminal_only_runtime_binding_authorities/${RUNTIME_AUTH_SHA}.json"

ENTRY_AUTH_SHA="ac2bba2e60ec0e61370e51f78ebf3c2ff4e69fdf3f99cbebd129bd95ecbf7b5f"
ENTRY_AUTH="$PROJECT/cache/controlled_terminal_only_entrypoint_contract_authorities/${ENTRY_AUTH_SHA}.json"

CORRECTED_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_SHA}.json"

ESMFOLD_AUTH_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTH="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTH_SHA}.json"

WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
WORKPLAN="$PROJECT/cache/terminal_workplans/${WORKPLAN_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

R43_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R43_legacy_binding_install.json"

MONOMER_REL="scripts/data/evaluate_production_monomer_gate.py"
MONOMER="$PROJECT/$MONOMER_REL"
MONOMER_SHA="37aed20ece2fae1a9c32587fce1993bc4b1021dc5222e16f59ed902d5d7be3da"

VALIDITY_REL="scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
VALIDITY="$PROJECT/$VALIDITY_REL"
VALIDITY_SHA="684afe90a42ba1d2a60f33e016cab7d201962c0cb85cfd5e9012fcb0d3f1c9a2"

INTERFACE_REL="scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE="$PROJECT/$INTERFACE_REL"
INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

REPORT="${TMP_ROOT}/${STAGE}_context_scaffold_identity_resolution.json"
DETAILS="${TMP_ROOT}/${STAGE}_context_scaffold_identity_resolution.txt"
LOG="${TMP_ROOT}/${STAGE}_context_scaffold_identity_resolution.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_context_scaffold_identity_resolution_excerpts.txt"

mkdir -p "$TMP_ROOT"
: >"$LOG"
: >"$EXCERPTS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  echo "EXCERPTS=${EXCERPTS}"
  exit "$rc"
}

for p in \
  "$R44R3_REPORT" "$R44R3_SCRIPT" "$R44R2_REPORT" "$R43_REPORT" \
  "$LEGACY_AUTH" "$RUNTIME_AUTH" "$ENTRY_AUTH" "$CORRECTED" "$ESMFOLD_AUTH" \
  "$WORKPLAN" "$PREEXEC" "$MINCFG" "$MONOMER" "$VALIDITY" "$INTERFACE"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R44R3_SCRIPT" | grep -q "^${R44R3_SCRIPT_SHA}  " || fail 120 "R44_R3_SCRIPT_SHA_DIFFERS"
sha256sum "$LEGACY_AUTH" | grep -q "^${LEGACY_AUTH_SHA}  " || fail 120 "LEGACY_AUTH_SHA_DIFFERS"
sha256sum "$RUNTIME_AUTH" | grep -q "^${RUNTIME_AUTH_SHA}  " || fail 120 "RUNTIME_AUTH_SHA_DIFFERS"
sha256sum "$ENTRY_AUTH" | grep -q "^${ENTRY_AUTH_SHA}  " || fail 120 "ENTRY_AUTH_SHA_DIFFERS"
sha256sum "$CORRECTED" | grep -q "^${CORRECTED_SHA}  " || fail 120 "CORRECTED_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTH" | grep -q "^${ESMFOLD_AUTH_SHA}  " || fail 120 "ESMFOLD_AUTH_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " || fail 120 "PREEXEC_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " || fail 120 "MINCFG_SHA_DIFFERS"
sha256sum "$MONOMER" | grep -q "^${MONOMER_SHA}  " || fail 120 "MONOMER_SHA_DIFFERS"
sha256sum "$VALIDITY" | grep -q "^${VALIDITY_SHA}  " || fail 120 "VALIDITY_SHA_DIFFERS"
sha256sum "$INTERFACE" | grep -q "^${INTERFACE_SHA}  " || fail 120 "INTERFACE_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R44R3_REPORT" "$R44R2_REPORT" "$R43_REPORT" \
  "$LEGACY_AUTH" "$LEGACY_AUTH_SHA" \
  "$RUNTIME_AUTH" "$RUNTIME_AUTH_SHA" \
  "$ENTRY_AUTH" "$ENTRY_AUTH_SHA" \
  "$CORRECTED" "$CORRECTED_SHA" \
  "$ESMFOLD_AUTH" "$ESMFOLD_AUTH_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$MONOMER" "$MONOMER_REL" "$MONOMER_SHA" \
  "$VALIDITY" "$VALIDITY_REL" "$VALIDITY_SHA" \
  "$INTERFACE" "$INTERFACE_REL" "$INTERFACE_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s, r44r3_s, r44r2_s, r43_s,
    legacy_s, legacy_sha,
    runtime_s, runtime_sha,
    entry_s, entry_sha,
    corrected_s, corrected_sha,
    esmfold_s, esmfold_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    monomer_s, monomer_rel, monomer_sha,
    validity_s, validity_rel, validity_sha,
    interface_s, interface_rel, interface_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R44R3 = Path(r44r3_s).resolve()
R44R2 = Path(r44r2_s).resolve()
R43 = Path(r43_s).resolve()
LEGACY = Path(legacy_s).resolve()
RUNTIME = Path(runtime_s).resolve()
ENTRY = Path(entry_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD = Path(esmfold_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
MONOMER = Path(monomer_s).resolve()
VALIDITY = Path(validity_s).resolve()
INTERFACE = Path(interface_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = "controlled-terminal-only-dynamic-artifact-provenance-authority-v2"

class AuditError(RuntimeError):
    pass

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise AuditError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def canonical(value: dict[str, Any]) -> bytes:
    return (
        json.dumps(
            value,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        )
        + "\n"
    ).encode("utf-8")

def recursive_strings(obj: Any, path: str = "") -> list[dict[str, str]]:
    rows = []
    if isinstance(obj, dict):
        for key, value in obj.items():
            child = f"{path}.{key}" if path else str(key)
            rows.extend(recursive_strings(value, child))
    elif isinstance(obj, list):
        for index, value in enumerate(obj[:10000]):
            rows.extend(recursive_strings(value, f"{path}[{index}]"))
    elif isinstance(obj, str):
        rows.append({"json_path": path, "value": obj})
    return rows

def safe_path_values(value: str) -> list[Path]:
    value = value.strip()
    if (
        not value
        or len(value) > 1024
        or "\n" in value
        or "\r" in value
        or "\x00" in value
    ):
        return []
    if value.startswith("/"):
        return [Path(value)]
    if value.startswith(("http://", "https://", "sha256:")):
        return []
    if "/" not in value:
        return []
    if re.fullmatch(r"[A-Za-z0-9._@+\-=/]+", value) is None:
        return []
    return [PROJECT / value]

def collect_identity_tokens(obj: Any) -> dict[str, set[str]]:
    key_groups = {
        "terminal_keys": ("terminal_key",),
        "candidate_ids": ("candidate_id", "candidate_key", "proposal_id"),
        "root_ids": ("root_id",),
        "scaffold_ids": ("scaffold_id", "scaffold", "scaffold_key"),
        "target_ids": ("target_id",),
        "context_ids": ("context_id", "context_key"),
    }
    output = {group: set() for group in key_groups}

    def walk(value: Any, parent_key: str = "") -> None:
        if isinstance(value, dict):
            for key, child in value.items():
                low_key = str(key).lower()
                if isinstance(child, (str, int)):
                    text = str(child)
                    for group, keys in key_groups.items():
                        if low_key in keys and text:
                            output[group].add(text)
                walk(child, low_key)
        elif isinstance(value, list):
            for child in value[:20000]:
                walk(child, parent_key)

    walk(obj)
    return output

def flatten_identity_tokens(tokens: dict[str, set[str]]) -> set[str]:
    result = set()
    for values in tokens.values():
        result.update(values)
    return result

def path_json_meta(path: Path) -> dict[str, Any] | None:
    try:
        if (
            not path.is_file()
            or path.suffix.lower() != ".json"
            or path.stat().st_size > 100 * 1024 * 1024
        ):
            return None
        payload = json.loads(path.read_text(encoding="utf-8", errors="ignore"))
    except Exception:
        return None
    if not isinstance(payload, dict):
        return None
    return {
        "path": str(path.resolve()),
        "sha256": sha(path),
        "size_bytes": path.stat().st_size,
        "top_keys": sorted(payload.keys())[:300],
        "payload": payload,
        "identity_tokens": collect_identity_tokens(payload),
    }

def shell_commands_with_monomer() -> list[dict[str, Any]]:
    basename = MONOMER.name
    roots = (
        PROJECT / "scripts",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    )
    rows = []
    scanned = 0

    def join(text: str) -> list[str]:
        out, buf = [], ""
        for raw in text.splitlines():
            line = raw.rstrip()
            if buf:
                buf += " " + line.lstrip()
            else:
                buf = line
            if buf.rstrip().endswith("\\"):
                buf = buf.rstrip()[:-1].rstrip()
                continue
            if buf.strip():
                out.append(buf)
            buf = ""
        if buf.strip():
            out.append(buf)
        return out

    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*"):
            if scanned >= 10000:
                break
            scanned += 1
            try:
                if (
                    not path.is_file()
                    or path.resolve() == MONOMER
                    or path.stat().st_size > 8 * 1024 * 1024
                ):
                    continue
            except Exception:
                continue
            if path.suffix.lower() not in {".sh", ".py", ".txt", ".md", ".log"}:
                continue
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            if basename not in text:
                continue

            for command in join(text):
                if basename not in command:
                    continue
                values = {}
                for option in (
                    "--project-root",
                    "--terminal-workplan",
                    "--esmfold-run-artifact",
                    "--context-artifact",
                    "--scaffold-root",
                    "--mkdssp",
                ):
                    match = re.search(
                        re.escape(option)
                        + r"\s+(?P<value>'[^']*'|\"[^\"]*\"|[^\s]+)",
                        command,
                    )
                    if match:
                        values[option] = match.group("value").strip("'\"")
                rows.append({
                    "source_file": str(path.resolve()),
                    "command": command[:16000],
                    "values": values,
                })
    return rows

def resolve_value_path(raw: str) -> Path | None:
    for path in safe_path_values(raw):
        try:
            if path.exists():
                return path.resolve()
        except (OSError, RuntimeError, ValueError):
            continue
    return None

def current_workplan_identities(workplan: dict[str, Any]) -> dict[str, set[str]]:
    return collect_identity_tokens(workplan)

def candidate_context_paths(
    commands: list[dict[str, Any]],
    documents: list[tuple[str, dict[str, Any]]],
) -> list[dict[str, Any]]:
    rows = []
    seen = set()

    def add(path: Path, source: str, evidence: Any) -> None:
        meta = path_json_meta(path)
        if meta is None:
            return
        key = meta["path"]
        rec = {
            "path": key,
            "sha256": meta["sha256"],
            "size_bytes": meta["size_bytes"],
            "top_keys": meta["top_keys"],
            "identity_tokens": meta["identity_tokens"],
            "source": source,
            "evidence": evidence,
        }
        dedup = (key, source, json.dumps(evidence, sort_keys=True, default=str))
        if dedup not in seen:
            seen.add(dedup)
            rows.append(rec)

    for command in commands:
        raw = command["values"].get("--context-artifact")
        if not raw:
            continue
        path = resolve_value_path(raw)
        if path and path.is_file():
            add(path, "HISTORICAL_MONOMER_INVOCATION", command)

    for label, document in documents:
        for record in recursive_strings(document):
            blob = (record["json_path"] + " " + record["value"]).lower()
            if "context" not in blob:
                continue
            for path in safe_path_values(record["value"]):
                try:
                    if path.is_file():
                        add(path.resolve(), "CURRENT_DOCUMENT_REFERENCE:" + label, record)
                except (OSError, RuntimeError, ValueError):
                    continue

    # Recall scan: only JSON filenames that look context/scaffold/pose related.
    for root in (PROJECT/"cache", PROJECT/"runs", PROJECT/"outputs", Path("/tmp/a_x")):
        if not root.exists():
            continue
        scanned = 0
        for path in root.rglob("*.json"):
            if scanned >= 7000:
                break
            scanned += 1
            low = str(path).lower()
            if not any(token in low for token in ("context", "pose", "scaffold")):
                continue
            meta = path_json_meta(path)
            if meta is None:
                continue
            add(path.resolve(), "RECALL_SCAN", {"filename": str(path)})

    return rows

def score_context(
    rows: list[dict[str, Any]],
    current_ids: dict[str, set[str]],
) -> list[dict[str, Any]]:
    current_all = flatten_identity_tokens(current_ids)
    ranked = []
    for row in rows:
        artifact_ids = row["identity_tokens"]
        artifact_all = flatten_identity_tokens(artifact_ids)

        group_overlap = {
            group: sorted(current_ids[group].intersection(artifact_ids[group]))
            for group in current_ids
        }
        total_overlap = sorted(current_all.intersection(artifact_all))
        scaffold_overlap = group_overlap["scaffold_ids"]
        target_overlap = group_overlap["target_ids"]
        terminal_overlap = group_overlap["terminal_keys"]
        candidate_overlap = group_overlap["candidate_ids"]
        root_overlap = group_overlap["root_ids"]

        score = (
            len(terminal_overlap) * 100
            + len(candidate_overlap) * 80
            + len(root_overlap) * 60
            + len(scaffold_overlap) * 25
            + len(target_overlap) * 20
        )

        if row["source"].startswith("CURRENT_DOCUMENT_REFERENCE:"):
            score += 150
        elif row["source"] == "HISTORICAL_MONOMER_INVOCATION":
            score += 40

        ranked.append({
            **row,
            "score": score,
            "group_overlap": group_overlap,
            "total_identity_overlap_count": len(total_overlap),
            "current_scaffold_coverage": (
                len(scaffold_overlap) / len(current_ids["scaffold_ids"])
                if current_ids["scaffold_ids"] else 0.0
            ),
            "current_target_coverage": (
                len(target_overlap) / len(current_ids["target_ids"])
                if current_ids["target_ids"] else 0.0
            ),
        })

    # Deduplicate by path, keep strongest evidence.
    strongest = {}
    for row in ranked:
        key = row["path"]
        prev = strongest.get(key)
        if prev is None or row["score"] > prev["score"]:
            strongest[key] = row

    ranked = list(strongest.values())
    ranked.sort(
        key=lambda rec: (
            -rec["score"],
            -rec["total_identity_overlap_count"],
            -rec["current_scaffold_coverage"],
            rec["path"],
        )
    )
    return ranked

def select_context(
    ranked: list[dict[str, Any]],
    current_ids: dict[str, set[str]],
) -> tuple[dict[str, Any] | None, str | None]:
    if not ranked:
        return None, None

    top = ranked[0]
    second_score = ranked[1]["score"] if len(ranked) > 1 else -10**9

    strong_identity = (
        top["total_identity_overlap_count"] > 0
        and (
            top["current_scaffold_coverage"] >= 0.5
            or top["current_target_coverage"] > 0
            or len(top["group_overlap"]["terminal_keys"]) > 0
            or len(top["group_overlap"]["candidate_ids"]) > 0
        )
    )
    direct_current = top["source"].startswith("CURRENT_DOCUMENT_REFERENCE:")

    if top["score"] > second_score and (strong_identity or direct_current):
        return (
            top,
            "CURRENT_IDENTITY_OVERLAP"
            if strong_identity
            else "CURRENT_DOCUMENT_REFERENCE",
        )

    return None, None

def scaffold_files(root: Path) -> list[tuple[str, str, int]]:
    rows = []
    try:
        if not root.is_dir():
            return []
    except Exception:
        return []
    for path in root.rglob("*"):
        try:
            if not path.is_file():
                continue
        except Exception:
            continue
        if path.suffix.lower() not in {".pdb", ".cif", ".mmcif", ".ent"}:
            continue
        rows.append((str(path.relative_to(root)), sha(path), path.stat().st_size))
    rows.sort()
    return rows

def scaffold_id_matches(scaffold_id: str, relative_path: str) -> bool:
    sid = scaffold_id.lower()
    rel = relative_path.lower()
    stem = Path(relative_path).stem.lower()
    return sid == stem or sid in stem or stem in sid or sid in rel

def candidate_scaffold_roots(
    commands: list[dict[str, Any]],
    documents: list[tuple[str, dict[str, Any]]],
) -> list[dict[str, Any]]:
    paths: dict[str, dict[str, Any]] = {}

    def add(root: Path, source: str, evidence: Any) -> None:
        try:
            resolved = root.resolve()
            if not resolved.is_dir():
                return
        except (OSError, RuntimeError, ValueError):
            return
        key = str(resolved)
        rec = paths.setdefault(
            key,
            {
                "path": key,
                "evidence": [],
            },
        )
        rec["evidence"].append({
            "source": source,
            "detail": evidence,
        })

    for command in commands:
        raw = command["values"].get("--scaffold-root")
        if not raw:
            continue
        path = resolve_value_path(raw)
        if path and path.is_dir():
            add(path, "HISTORICAL_MONOMER_INVOCATION", command)

    for label, document in documents:
        for record in recursive_strings(document):
            blob = (record["json_path"] + " " + record["value"]).lower()
            if not any(token in blob for token in ("scaffold_root", "scaffold-root", "cao_2021", "scaffold library")):
                continue
            for path in safe_path_values(record["value"]):
                add(path, "CURRENT_DOCUMENT_REFERENCE:" + label, record)

    resource_root = PROJECT / "resources/scaffold_library"
    if resource_root.exists():
        for root in [resource_root] + [path for path in resource_root.rglob("*") if path.is_dir()]:
            low = str(root).lower()
            if "cao" in low or low.endswith("/scaffolds"):
                add(root, "PROJECT_SCAFFOLD_LIBRARY_DISCOVERY", {"path": str(root)})

    return list(paths.values())

def score_scaffold_roots(
    rows: list[dict[str, Any]],
    scaffold_ids: set[str],
) -> list[dict[str, Any]]:
    ranked = []
    for row in rows:
        root = Path(row["path"])
        files = scaffold_files(root)
        if not files:
            continue

        matched = {}
        for scaffold_id in sorted(scaffold_ids):
            matches = [
                rel
                for rel, digest, size in files
                if scaffold_id_matches(scaffold_id, rel)
            ]
            if matches:
                matched[scaffold_id] = matches[:20]

        coverage = (
            len(matched) / len(scaffold_ids)
            if scaffold_ids else 0.0
        )

        manifest_payload = [
            [rel, digest, size]
            for rel, digest, size in files
        ]
        manifest_sha = hashlib.sha256(
            (
                json.dumps(
                    manifest_payload,
                    ensure_ascii=False,
                    separators=(",", ":"),
                )
                + "\n"
            ).encode("utf-8")
        ).hexdigest()

        score = int(coverage * 1000)
        sources = {
            ev["source"]
            for ev in row["evidence"]
        }
        if any(source.startswith("CURRENT_DOCUMENT_REFERENCE:") for source in sources):
            score += 250
        if "HISTORICAL_MONOMER_INVOCATION" in sources:
            score += 100
        if "/resources/scaffold_library/" in row["path"].lower():
            score += 40
        if "/cao_2021/" in row["path"].lower():
            score += 40
        if row["path"].lower().endswith("/scaffolds"):
            score += 20

        ranked.append({
            **row,
            "structure_count": len(files),
            "manifest_sha256": manifest_sha,
            "matched_scaffold_ids": matched,
            "matched_scaffold_count": len(matched),
            "scaffold_coverage": coverage,
            "score": score,
            "first_structure_records": [
                {
                    "relative_path": rel,
                    "sha256": digest,
                    "size_bytes": size,
                }
                for rel, digest, size in files[:30]
            ],
        })

    ranked.sort(
        key=lambda rec: (
            -rec["score"],
            -rec["scaffold_coverage"],
            -rec["structure_count"],
            rec["path"],
        )
    )
    return ranked

def select_scaffold_root(
    ranked: list[dict[str, Any]],
    scaffold_ids: set[str],
) -> tuple[dict[str, Any] | None, str | None]:
    if not ranked:
        return None, None
    top = ranked[0]
    second_score = ranked[1]["score"] if len(ranked) > 1 else -10**9

    if scaffold_ids:
        if top["scaffold_coverage"] == 1.0 and top["score"] > second_score:
            return top, "FULL_CURRENT_WORKPLAN_SCAFFOLD_COVERAGE"
    else:
        strong_source = any(
            ev["source"].startswith("CURRENT_DOCUMENT_REFERENCE:")
            or ev["source"] == "HISTORICAL_MONOMER_INVOCATION"
            for ev in top["evidence"]
        )
        if strong_source and top["score"] > second_score:
            return top, "CURRENT_OR_HISTORICAL_EXPLICIT_ROOT"

    return None, None

# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r44r3 = load(R44R3)
r44r2 = load(R44R2)
r43 = load(R43)
legacy = load(LEGACY)
runtime = load(RUNTIME)
entry = load(ENTRY)
corrected = load(CORRECTED)
esmfold = load(ESMFOLD)
workplan = load(WORKPLAN)
preexec = load(PREEXEC)
mincfg = load(MINCFG)

if r44r3.get("status") != "PASS":
    raise AuditError("R44_R3_NOT_PASS")
if r44r3.get("blockers") != [
    "MONOMER_CONTEXT_ARTIFACT_NOT_EXACTLY_RESOLVED",
    "MONOMER_SCAFFOLD_ROOT_NOT_EXACTLY_RESOLVED",
]:
    raise AuditError(
        "R44_R3_BLOCKERS_DIFFER:"
        + json.dumps(r44r3.get("blockers"), sort_keys=True)
    )
if r44r3.get("monomer_required_inputs_ready") is not False:
    raise AuditError("R44_R3_MONOMER_UNEXPECTEDLY_READY")
if r44r3.get("validity_required_inputs_ready") is not True:
    raise AuditError("R44_R3_VALIDITY_REGRESSED")
if r44r3.get("interface_required_inputs_ready") is not True:
    raise AuditError("R44_R3_INTERFACE_REGRESSED")

for path, expected, label in (
    (LEGACY, legacy_sha, "LEGACY"),
    (RUNTIME, runtime_sha, "RUNTIME"),
    (ENTRY, entry_sha, "ENTRY"),
    (CORRECTED, corrected_sha, "CORRECTED"),
    (ESMFOLD, esmfold_sha, "ESMFOLD"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
    (MONOMER, monomer_sha, "MONOMER"),
    (VALIDITY, validity_sha, "VALIDITY"),
    (INTERFACE, interface_sha, "INTERFACE"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

# Preserve exact producer selections from R44_R2.
for key, rel, expected in (
    ("monomer_selected", monomer_rel, monomer_sha),
    ("validity_selected", validity_rel, validity_sha),
    ("interface_selected", interface_rel, interface_sha),
):
    record = r44r2.get(key)
    if (
        not isinstance(record, dict)
        or record.get("path") != rel
        or record.get("source_sha256") != expected
    ):
        raise AuditError(f"R44_R2_{key.upper()}_DIFFERS")

# ------------------------------------------------------------------
# Resolve current context by identity overlap and scaffold root by coverage.
# ------------------------------------------------------------------
current_ids = current_workplan_identities(workplan)
commands = shell_commands_with_monomer()

documents = [
    ("WORKPLAN", workplan),
    ("PREEXEC", preexec),
    ("MINCFG", mincfg),
    ("LEGACY_AUTH", legacy),
    ("RUNTIME_AUTH", runtime),
    ("ENTRY_AUTH", entry),
    ("R43_REPORT", r43),
    ("R44_R2_REPORT", r44r2),
    ("R44_R3_REPORT", r44r3),
]

context_raw = candidate_context_paths(commands, documents)
context_ranked = score_context(context_raw, current_ids)
context_selected, context_reason = select_context(context_ranked, current_ids)

scaffold_raw = candidate_scaffold_roots(commands, documents)
scaffold_ranked = score_scaffold_roots(
    scaffold_raw,
    current_ids["scaffold_ids"],
)
scaffold_selected, scaffold_reason = select_scaffold_root(
    scaffold_ranked,
    current_ids["scaffold_ids"],
)

blockers = []

if context_selected is None:
    blockers.append("MONOMER_CONTEXT_ARTIFACT_NOT_RESOLVED_BY_CURRENT_WORKPLAN_IDENTITY")
if scaffold_selected is None:
    blockers.append("MONOMER_SCAFFOLD_ROOT_NOT_RESOLVED_BY_CURRENT_WORKPLAN_SCAFFOLD_COVERAGE")

ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
fingerprint = None

if ready:
    previous_resolution = r44r2["producer_required_input_resolution"]

    monomer_required = []
    for record in previous_resolution["monomer_gate"]["required_inputs"]:
        item = dict(record)
        if item.get("option") == "--context-artifact":
            item["resolution"] = "CURRENT_CONTEXT_ARTIFACT_BY_WORKPLAN_IDENTITY"
            item["evidence"] = {
                "path": context_selected["path"],
                "sha256": context_selected["sha256"],
                "selection_reason": context_reason,
                "group_overlap": context_selected["group_overlap"],
                "total_identity_overlap_count": context_selected["total_identity_overlap_count"],
                "current_scaffold_coverage": context_selected["current_scaffold_coverage"],
                "current_target_coverage": context_selected["current_target_coverage"],
            }
        elif item.get("option") == "--scaffold-root":
            item["resolution"] = "CURRENT_SCAFFOLD_ROOT_BY_WORKPLAN_SCAFFOLD_COVERAGE"
            item["evidence"] = {
                "path": scaffold_selected["path"],
                "structure_count": scaffold_selected["structure_count"],
                "manifest_sha256": scaffold_selected["manifest_sha256"],
                "selection_reason": scaffold_reason,
                "scaffold_coverage": scaffold_selected["scaffold_coverage"],
                "matched_scaffold_count": scaffold_selected["matched_scaffold_count"],
            }
        monomer_required.append(item)

    updated_resolution = {
        "monomer_gate": {
            "required_inputs": monomer_required,
            "unresolved_required": [],
        },
        "validity_gate": previous_resolution["validity_gate"],
        "interface_evidence": previous_resolution["interface_evidence"],
    }

    core = {
        "contract": AUTH_CONTRACT,
        "supersedes_r44_heuristic_producer_selection": True,
        "supersedes_r44_r1_incomplete_provenance_attempt": True,
        "supersedes_r44_r2_unresolved_monomer_inputs": True,
        "supersedes_r44_r3_path_only_context_scaffold_resolution": True,
        "legacy_invocation_authority_sha256": legacy_sha,
        "runtime_binding_authority_sha256": runtime_sha,
        "entrypoint_contract_authority_sha256": entry_sha,
        "corrected_binding_authority_sha256": corrected_sha,
        "esmfold_resident_worker_authority_sha256": esmfold_sha,
        "real_workplan_sha256": workplan_sha,
        "portfolio_role": "UPSTREAM_IMMUTABLE_PORTFOLIO_BASE",
        "portfolio_upstream_base_ready": True,
        "current_workplan_identity_summary": {
            group: sorted(values)
            for group, values in current_ids.items()
        },
        "selected_producers": {
            "monomer_gate": r44r2["monomer_selected"],
            "validity_gate": r44r2["validity_selected"],
            "interface_evidence": r44r2["interface_selected"],
        },
        "monomer_context_artifact": {
            "path": context_selected["path"],
            "sha256": context_selected["sha256"],
            "selection_reason": context_reason,
            "group_overlap": context_selected["group_overlap"],
            "total_identity_overlap_count": context_selected["total_identity_overlap_count"],
            "current_scaffold_coverage": context_selected["current_scaffold_coverage"],
            "current_target_coverage": context_selected["current_target_coverage"],
        },
        "monomer_scaffold_root": {
            "path": scaffold_selected["path"],
            "structure_count": scaffold_selected["structure_count"],
            "manifest_sha256": scaffold_selected["manifest_sha256"],
            "selection_reason": scaffold_reason,
            "scaffold_coverage": scaffold_selected["scaffold_coverage"],
            "matched_scaffold_count": scaffold_selected["matched_scaffold_count"],
            "matched_scaffold_ids": scaffold_selected["matched_scaffold_ids"],
        },
        "producer_required_input_resolution": updated_resolution,
        "dynamic_artifact_provenance_chain_ready": True,
        "dynamic_artifact_producers_bound_yet": False,
        "real_terminal_execution_allowed_yet": False,
        "first_real_smoke_allowed_yet": False,
        "r45_contract": {
            "must_backup_before_source_write": True,
            "must_bind_portfolio_as_immutable_upstream_input": True,
            "must_bind_exact_selected_monomer_validity_interface_sources": True,
            "must_bind_context_artifact_sha256": context_selected["sha256"],
            "must_bind_scaffold_root_manifest_sha256": scaffold_selected["manifest_sha256"],
            "must_preserve_selected_source_sha256": True,
            "must_preserve_r43_exact_legacy_argv_contract": True,
            "must_preserve_r41_resident_pdb_provenance": True,
            "must_add_nonexecuting_dynamic_producer_plan_tests": True,
            "must_keep_real_execution_disabled_after_install": True,
            "must_not_run_gpu_or_models_during_install": True,
        },
        "next": "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_CORRECTED_DYNAMIC_ARTIFACT_PROVENANCE_CHAIN_WITH_NONEXECUTING_TESTS",
    }

    fingerprint = hashlib.sha256(canonical(core)).hexdigest()
    document = {**core, "contract_fingerprint": fingerprint}
    raw = canonical(document)
    authority_sha = hashlib.sha256(raw).hexdigest()

    outdir = PROJECT / "cache/controlled_terminal_only_dynamic_artifact_provenance_authorities"
    outdir.mkdir(parents=True, exist_ok=True)
    authority_path = outdir / f"{authority_sha}.json"

    if authority_path.exists():
        if authority_path.read_bytes() != raw:
            raise AuditError("DYNAMIC_PROVENANCE_AUTHORITY_CONTENT_ADDRESS_COLLISION")
    else:
        tmp = outdir / f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            raise AuditError("DYNAMIC_PROVENANCE_AUTHORITY_TEMP_SHA_DIFFERS")
        os.replace(tmp, authority_path)
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError("DYNAMIC_PROVENANCE_AUTHORITY_FINAL_SHA_DIFFERS")

classification = (
    "R44_R3_CONTEXT_RESOLVED_BY_CURRENT_WORKPLAN_IDENTITY_AND_SCAFFOLD_ROOT_RESOLVED_BY_CURRENT_WORKPLAN_SCAFFOLD_COVERAGE_DYNAMIC_PROVENANCE_AUTHORITY_V2_FROZEN_READY_FOR_R45_NONEXECUTING_BINDING"
    if ready
    else
    "R44_R4_IDENTITY_AND_SCAFFOLD_COVERAGE_AUDIT_COMPLETED_BUT_ONE_OR_MORE_CURRENT_MONOMER_INPUT_PROVENANCE_BLOCKERS_REMAIN"
)

next_stage = (
    "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_CORRECTED_DYNAMIC_ARTIFACT_PROVENANCE_CHAIN_WITH_NONEXECUTING_TESTS"
    if ready
    else
    "120F30E_R9F_C3_R8C13_R44_R5_AUDIT_REMAINING_CURRENT_MONOMER_INPUT_PROVENANCE_BLOCKERS"
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R44_R4",
    "status": "PASS",
    "classification": classification,
    "r44_r3_validated": True,
    "current_workplan_identity_summary": {
        group: sorted(values)
        for group, values in current_ids.items()
    },
    "historical_monomer_invocation_count": len(commands),
    "context_candidate_count": len(context_ranked),
    "context_candidates": context_ranked[:120],
    "context_selected": context_selected,
    "context_selection_reason": context_reason,
    "scaffold_candidate_count": len(scaffold_ranked),
    "scaffold_candidates": scaffold_ranked[:120],
    "scaffold_selected": scaffold_selected,
    "scaffold_selection_reason": scaffold_reason,
    "monomer_required_inputs_ready": ready,
    "validity_required_inputs_ready": True,
    "interface_required_inputs_ready": True,
    "dynamic_provenance_chain_ready": ready,
    "blockers": blockers,
    "dynamic_provenance_authority_contract": (
        AUTH_CONTRACT if ready else None
    ),
    "dynamic_provenance_fingerprint": fingerprint,
    "dynamic_provenance_authority_sha256": authority_sha,
    "dynamic_provenance_authority_path": (
        str(authority_path) if authority_path else None
    ),
    "dynamic_provenance_authority_created": authority_created,
    "dynamic_artifact_producers_bound": False,
    "real_terminal_execution_allowed": False,
    "first_real_smoke_allowed": False,
    "cache_modified": authority_created,
    "source_modified": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
    "boltz_model_loaded": False,
    "boltz_inference_executed": False,
    "terminal_evaluation_started": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "terminal_reward_thresholds_modified": False,
    "promotion_thresholds_modified": False,
    "next": next_stage,
}

REPORT.write_text(
    json.dumps(
        result,
        indent=2,
        sort_keys=True,
        default=str,
    ) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R44_R3_VALIDATED=true",
        f"CURRENT_TERMINAL_KEY_COUNT={len(current_ids['terminal_keys'])}",
        f"CURRENT_CANDIDATE_ID_COUNT={len(current_ids['candidate_ids'])}",
        f"CURRENT_ROOT_ID_COUNT={len(current_ids['root_ids'])}",
        f"CURRENT_SCAFFOLD_ID_COUNT={len(current_ids['scaffold_ids'])}",
        f"CURRENT_TARGET_ID_COUNT={len(current_ids['target_ids'])}",
        "CURRENT_SCAFFOLD_IDS="+json.dumps(sorted(current_ids["scaffold_ids"]), separators=(",",":")),
        "CURRENT_TARGET_IDS="+json.dumps(sorted(current_ids["target_ids"]), separators=(",",":")),
        f"HISTORICAL_MONOMER_INVOCATION_COUNT={len(commands)}",
        f"CONTEXT_CANDIDATE_COUNT={len(context_ranked)}",
        f"CONTEXT_ARTIFACT_SELECTED={context_selected['path'] if context_selected else ''}",
        f"CONTEXT_ARTIFACT_SHA256={context_selected['sha256'] if context_selected else ''}",
        f"CONTEXT_ARTIFACT_SELECTION_REASON={context_reason or ''}",
        f"CONTEXT_IDENTITY_OVERLAP_COUNT={context_selected['total_identity_overlap_count'] if context_selected else 0}",
        f"CONTEXT_SCAFFOLD_COVERAGE={context_selected['current_scaffold_coverage'] if context_selected else 0.0}",
        f"CONTEXT_TARGET_COVERAGE={context_selected['current_target_coverage'] if context_selected else 0.0}",
        f"SCAFFOLD_CANDIDATE_COUNT={len(scaffold_ranked)}",
        f"SCAFFOLD_ROOT_SELECTED={scaffold_selected['path'] if scaffold_selected else ''}",
        f"SCAFFOLD_ROOT_STRUCTURE_COUNT={scaffold_selected['structure_count'] if scaffold_selected else 0}",
        f"SCAFFOLD_ROOT_MANIFEST_SHA256={scaffold_selected['manifest_sha256'] if scaffold_selected else ''}",
        f"SCAFFOLD_ROOT_SELECTION_REASON={scaffold_reason or ''}",
        f"SCAFFOLD_ROOT_MATCHED_CURRENT_SCAFFOLD_COUNT={scaffold_selected['matched_scaffold_count'] if scaffold_selected else 0}",
        f"SCAFFOLD_ROOT_CURRENT_SCAFFOLD_COVERAGE={scaffold_selected['scaffold_coverage'] if scaffold_selected else 0.0}",
        f"MONOMER_REQUIRED_INPUTS_READY={'true' if ready else 'false'}",
        "VALIDITY_REQUIRED_INPUTS_READY=true",
        "INTERFACE_REQUIRED_INPUTS_READY=true",
        f"DYNAMIC_PROVENANCE_CHAIN_READY={'true' if ready else 'false'}",
        "BLOCKERS="+json.dumps(blockers, separators=(",",":")),
        f"DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT={AUTH_CONTRACT if ready else ''}",
        f"DYNAMIC_PROVENANCE_FINGERPRINT={fingerprint or ''}",
        f"DYNAMIC_PROVENANCE_AUTHORITY_SHA256={authority_sha or ''}",
        f"DYNAMIC_PROVENANCE_AUTHORITY={str(authority_path) if authority_path else ''}",
        f"DYNAMIC_PROVENANCE_AUTHORITY_CREATED={'true' if authority_created else 'false'}",
        "DYNAMIC_ARTIFACT_PRODUCERS_BOUND=false",
        "REAL_TERMINAL_EXECUTION_ALLOWED=false",
        "FIRST_REAL_SMOKE_ALLOWED=false",
        f"CACHE_MODIFIED={'true' if authority_created else 'false'}",
        "SOURCE_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
        "BOLTZ_MODEL_LOADED=false",
        "BOLTZ_INFERENCE_EXECUTED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "MCTS_USED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "TERMINAL_REWARD_THRESHOLDS_MODIFIED=false",
        "PROMOTION_THRESHOLDS_MODIFIED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## CURRENT WORKPLAN IDENTITIES ########\n"
    + json.dumps(
        {
            group: sorted(values)
            for group, values in current_ids.items()
        },
        indent=2,
        sort_keys=True,
    )
    + "\n\n######## HISTORICAL MONOMER COMMANDS ########\n"
    + json.dumps(commands[:250], indent=2, sort_keys=True, default=str)
    + "\n\n######## CONTEXT CANDIDATES ########\n"
    + json.dumps(context_ranked[:120], indent=2, sort_keys=True, default=str)
    + "\n\n######## SCAFFOLD ROOT CANDIDATES ########\n"
    + json.dumps(scaffold_ranked[:120], indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R44_R4 FAILURE ====="
  tail -760 "$LOG"
  fail "$rc" "CONTEXT_IDENTITY_SCAFFOLD_COVERAGE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R44_R3_VALIDATED|CURRENT_TERMINAL_KEY_COUNT|CURRENT_CANDIDATE_ID_COUNT|CURRENT_ROOT_ID_COUNT|CURRENT_SCAFFOLD_ID_COUNT|CURRENT_TARGET_ID_COUNT|CURRENT_SCAFFOLD_IDS|CURRENT_TARGET_IDS|HISTORICAL_MONOMER_INVOCATION_COUNT|CONTEXT_CANDIDATE_COUNT|CONTEXT_ARTIFACT_SELECTED|CONTEXT_ARTIFACT_SHA256|CONTEXT_ARTIFACT_SELECTION_REASON|CONTEXT_IDENTITY_OVERLAP_COUNT|CONTEXT_SCAFFOLD_COVERAGE|CONTEXT_TARGET_COVERAGE|SCAFFOLD_CANDIDATE_COUNT|SCAFFOLD_ROOT_SELECTED|SCAFFOLD_ROOT_STRUCTURE_COUNT|SCAFFOLD_ROOT_MANIFEST_SHA256|SCAFFOLD_ROOT_SELECTION_REASON|SCAFFOLD_ROOT_MATCHED_CURRENT_SCAFFOLD_COUNT|SCAFFOLD_ROOT_CURRENT_SCAFFOLD_COVERAGE|MONOMER_REQUIRED_INPUTS_READY|VALIDITY_REQUIRED_INPUTS_READY|INTERFACE_REQUIRED_INPUTS_READY|DYNAMIC_PROVENANCE_CHAIN_READY|BLOCKERS|DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT|DYNAMIC_PROVENANCE_FINGERPRINT|DYNAMIC_PROVENANCE_AUTHORITY_SHA256|DYNAMIC_PROVENANCE_AUTHORITY|DYNAMIC_PROVENANCE_AUTHORITY_CREATED|DYNAMIC_ARTIFACT_PRODUCERS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
