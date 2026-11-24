#!/usr/bin/env bash
# FoldBindRL_next Stage 4A：Variable-length HHH Topology Adapter
# （可变长度三螺旋拓扑适配器）
#
# 本阶段新增 topology-agnostic protocol（拓扑无关协议）与首个 HHH adapter：
#   1. 接收 sequence + DSSP secondary-structure string；
#   2. 解析三条 helix、两段内部 linker 和两端 flank；
#   3. 不写死 58 aa，支持任意满足配置门槛的长度；
#   4. 生成稳定 topology fingerprint；
#   5. 比较 reference/candidate 的 helix IoU 与边界漂移，给出 monomer retention。
#
# 边界：本阶段不调用 mkdssp，不推断 core/surface，不建立 L×20 legal mask，也不运行 MCTS。
# 完整日志写 /tmp/a_4a；终端只输出摘要；已有冲突文件不会被覆盖。

stage_4a_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_4a}"
    local log_file="${log_root}/13_initialize_hhh_topology_adapter.log"
    local payload="${log_root}/payload"
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_4A_STATUS=FAIL\nRC=60\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 60
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_4A_STATUS=FAIL\nRC=61\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 61
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_4A_STATUS=FAIL\nRC=62\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 62
    fi
    if [ ! -f "$project/src/foldbindrl/scaffold_library/cao_release.py" ] || \
       [ ! -f "$project/src/foldbindrl/schema/scaffold_record.py" ]; then
        printf 'STAGE_4A_STATUS=FAIL\nRC=63\nREASON=STAGE_1_OR_3B_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 63
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.schema import ScaffoldRecord' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_4A_STATUS=FAIL\nRC=64\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 64
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/topology" \
        "$payload/tests/unit/topology" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=65
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_4A_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/topology/__init__.py" <<'PY'
"""Topology-agnostic interfaces and topology-specific adapters."""

from .base import (
    SecondaryStructureSegment,
    TopologyAdapter,
    TopologyParseError,
    TopologyParseResult,
    TopologyRetention,
)
from .hhh import HHHAdapter, HHHAdapterConfig

__all__ = [
    "HHHAdapter",
    "HHHAdapterConfig",
    "SecondaryStructureSegment",
    "TopologyAdapter",
    "TopologyParseError",
    "TopologyParseResult",
    "TopologyRetention",
]
PY

    cat >"$payload/src/foldbindrl/topology/base.py" <<'PY'
"""Topology-agnostic contracts（拓扑无关契约）。"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Protocol, runtime_checkable


class TopologyParseError(ValueError):
    """Secondary structure cannot satisfy a topology adapter's frozen rules."""


@dataclass(frozen=True, order=True, slots=True)
class SecondaryStructureSegment:
    """A zero-based, half-open secondary-structure interval: [start, end)."""

    kind: str
    start: int
    end: int

    def __post_init__(self) -> None:
        if self.start < 0 or self.end <= self.start:
            raise ValueError(f"invalid segment interval: [{self.start}, {self.end})")
        if not self.kind:
            raise ValueError("segment kind must not be empty")

    @property
    def length(self) -> int:
        return self.end - self.start


@dataclass(frozen=True, slots=True)
class TopologyParseResult:
    """Normalized topology interpretation consumed by downstream context builders."""

    topology_class: str
    sequence_length: int
    helix_segments: tuple[SecondaryStructureSegment, ...]
    linker_segments: tuple[SecondaryStructureSegment, ...]
    terminal_segments: tuple[SecondaryStructureSegment, ...]
    residue_regions: tuple[str, ...]
    fingerprint: str


@dataclass(frozen=True, slots=True)
class TopologyRetention:
    """Reference-vs-candidate topology preservation metrics for monomer evaluation."""

    topology_class: str
    length_preserved: bool
    helix_count_preserved: bool
    mean_helix_iou: float
    max_boundary_shift: int | None
    retained: bool
    failure_reason: str | None = None


@runtime_checkable
class TopologyAdapter(Protocol):
    """Interface implemented independently by HHH and future topology adapters."""

    @property
    def topology_class(self) -> str: ...

    def parse(self, sequence: str, secondary_structure: str) -> TopologyParseResult: ...

    def evaluate_retention(
        self,
        reference: TopologyParseResult,
        candidate_sequence: str,
        candidate_secondary_structure: str,
    ) -> TopologyRetention: ...
PY

    cat >"$payload/src/foldbindrl/topology/hhh.py" <<'PY'
"""Variable-length HHH（三螺旋束）secondary-structure adapter."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass

from .base import (
    SecondaryStructureSegment,
    TopologyParseError,
    TopologyParseResult,
    TopologyRetention,
)


_CANONICAL_AA = frozenset("ACDEFGHIKLMNPQRSTVWY")
_DSSP_CODES = frozenset("HBEGITS- ")


@dataclass(frozen=True, slots=True)
class HHHAdapterConfig:
    """Frozen HHH parsing and retention thresholds; values belong in run manifests."""

    min_helix_length: int = 5
    min_linker_length: int = 1
    max_linker_length: int | None = None
    max_terminal_flank: int | None = None
    helix_codes: frozenset[str] = frozenset({"H", "G", "I"})
    retention_min_mean_iou: float = 0.60
    retention_max_boundary_shift: int = 3

    def __post_init__(self) -> None:
        if self.min_helix_length < 1 or self.min_linker_length < 0:
            raise ValueError("minimum segment lengths must be non-negative and helix >= 1")
        if self.max_linker_length is not None and self.max_linker_length < self.min_linker_length:
            raise ValueError("max_linker_length must be >= min_linker_length")
        if self.max_terminal_flank is not None and self.max_terminal_flank < 0:
            raise ValueError("max_terminal_flank must be non-negative")
        if not self.helix_codes or not self.helix_codes.issubset(_DSSP_CODES):
            raise ValueError("helix_codes must be supported DSSP codes")
        if not 0.0 <= self.retention_min_mean_iou <= 1.0:
            raise ValueError("retention_min_mean_iou must be in [0, 1]")
        if self.retention_max_boundary_shift < 0:
            raise ValueError("retention_max_boundary_shift must be non-negative")


def _runs(secondary_structure: str, helix_codes: frozenset[str]) -> list[tuple[bool, int, int]]:
    if not secondary_structure:
        return []
    result: list[tuple[bool, int, int]] = []
    start = 0
    current = secondary_structure[0] in helix_codes
    for index, code in enumerate(secondary_structure[1:], start=1):
        state = code in helix_codes
        if state != current:
            result.append((current, start, index))
            start, current = index, state
    result.append((current, start, len(secondary_structure)))
    return result


def _fingerprint(
    sequence_length: int,
    helices: tuple[SecondaryStructureSegment, ...],
    linkers: tuple[SecondaryStructureSegment, ...],
    terminals: tuple[SecondaryStructureSegment, ...],
) -> str:
    document = {
        "contract": "hhh-topology-v1",
        "sequence_length": sequence_length,
        "helices": [(segment.start, segment.end) for segment in helices],
        "linkers": [(segment.start, segment.end) for segment in linkers],
        "terminals": [(segment.kind, segment.start, segment.end) for segment in terminals],
    }
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


def _iou(left: SecondaryStructureSegment, right: SecondaryStructureSegment) -> float:
    intersection = max(0, min(left.end, right.end) - max(left.start, right.start))
    union = max(left.end, right.end) - min(left.start, right.start)
    return intersection / union if union else 0.0


class HHHAdapter:
    """Parse exactly three eligible helical runs without assuming a fixed binder length."""

    def __init__(self, config: HHHAdapterConfig | None = None) -> None:
        self.config = config or HHHAdapterConfig()

    @property
    def topology_class(self) -> str:
        return "HHH"

    def parse(self, sequence: str, secondary_structure: str) -> TopologyParseResult:
        normalized_sequence = sequence.strip().upper()
        dssp = secondary_structure.rstrip("\r\n").upper()
        if not normalized_sequence:
            raise TopologyParseError("sequence must not be empty")
        illegal_amino_acids = sorted(set(normalized_sequence) - _CANONICAL_AA)
        if illegal_amino_acids:
            raise TopologyParseError(f"non-canonical amino acids: {illegal_amino_acids}")
        if len(normalized_sequence) != len(dssp):
            raise TopologyParseError(
                f"sequence/DSSP length mismatch: {len(normalized_sequence)} != {len(dssp)}"
            )
        illegal_codes = sorted(set(dssp) - _DSSP_CODES)
        if illegal_codes:
            raise TopologyParseError(f"unsupported DSSP codes: {illegal_codes}")

        helices = tuple(
            SecondaryStructureSegment("HELIX", start, end)
            for is_helix, start, end in _runs(dssp, self.config.helix_codes)
            if is_helix and end - start >= self.config.min_helix_length
        )
        if len(helices) != 3:
            raise TopologyParseError(f"HHH requires exactly 3 eligible helices; observed {len(helices)}")

        linkers = tuple(
            SecondaryStructureSegment(f"LINKER_{index}", helices[index - 1].end, helices[index].start)
            for index in (1, 2)
        )
        for linker in linkers:
            if linker.length < self.config.min_linker_length:
                raise TopologyParseError(
                    f"{linker.kind} length {linker.length} < {self.config.min_linker_length}"
                )
            if self.config.max_linker_length is not None and linker.length > self.config.max_linker_length:
                raise TopologyParseError(
                    f"{linker.kind} length {linker.length} > {self.config.max_linker_length}"
                )

        terminals_list: list[SecondaryStructureSegment] = []
        if helices[0].start:
            terminals_list.append(SecondaryStructureSegment("N_TERMINAL", 0, helices[0].start))
        if helices[-1].end < len(normalized_sequence):
            terminals_list.append(
                SecondaryStructureSegment("C_TERMINAL", helices[-1].end, len(normalized_sequence))
            )
        terminals = tuple(terminals_list)
        if self.config.max_terminal_flank is not None:
            oversized = [segment for segment in terminals if segment.length > self.config.max_terminal_flank]
            if oversized:
                raise TopologyParseError(
                    "terminal flank exceeds maximum: "
                    + ", ".join(f"{item.kind}={item.length}" for item in oversized)
                )

        regions = ["UNASSIGNED"] * len(normalized_sequence)
        for index, helix in enumerate(helices, start=1):
            regions[helix.start : helix.end] = [f"HELIX_{index}"] * helix.length
        for linker in linkers:
            regions[linker.start : linker.end] = [linker.kind] * linker.length
        for terminal in terminals:
            regions[terminal.start : terminal.end] = [terminal.kind] * terminal.length
        if "UNASSIGNED" in regions:
            raise TopologyParseError("internal parser error: unassigned residues")

        return TopologyParseResult(
            topology_class=self.topology_class,
            sequence_length=len(normalized_sequence),
            helix_segments=helices,
            linker_segments=linkers,
            terminal_segments=terminals,
            residue_regions=tuple(regions),
            fingerprint=_fingerprint(len(normalized_sequence), helices, linkers, terminals),
        )

    def evaluate_retention(
        self,
        reference: TopologyParseResult,
        candidate_sequence: str,
        candidate_secondary_structure: str,
    ) -> TopologyRetention:
        if reference.topology_class != self.topology_class:
            raise ValueError(f"reference topology must be {self.topology_class}")
        try:
            candidate = self.parse(candidate_sequence, candidate_secondary_structure)
        except TopologyParseError as error:
            return TopologyRetention(
                topology_class=self.topology_class,
                length_preserved=len(candidate_sequence.strip()) == reference.sequence_length,
                helix_count_preserved=False,
                mean_helix_iou=0.0,
                max_boundary_shift=None,
                retained=False,
                failure_reason=str(error),
            )
        length_preserved = candidate.sequence_length == reference.sequence_length
        overlaps = tuple(
            _iou(reference_helix, candidate_helix)
            for reference_helix, candidate_helix in zip(
                reference.helix_segments, candidate.helix_segments, strict=True
            )
        )
        boundary_shifts = tuple(
            shift
            for reference_helix, candidate_helix in zip(
                reference.helix_segments, candidate.helix_segments, strict=True
            )
            for shift in (
                abs(reference_helix.start - candidate_helix.start),
                abs(reference_helix.end - candidate_helix.end),
            )
        )
        mean_iou = sum(overlaps) / len(overlaps)
        max_shift = max(boundary_shifts)
        retained = (
            length_preserved
            and mean_iou >= self.config.retention_min_mean_iou
            and max_shift <= self.config.retention_max_boundary_shift
        )
        reason = None if retained else "HHH retention thresholds not satisfied"
        return TopologyRetention(
            topology_class=self.topology_class,
            length_preserved=length_preserved,
            helix_count_preserved=True,
            mean_helix_iou=mean_iou,
            max_boundary_shift=max_shift,
            retained=retained,
            failure_reason=reason,
        )
PY

    cat >"$payload/tests/unit/topology/test_hhh_adapter.py" <<'PY'
import pytest

from foldbindrl.topology import HHHAdapter, HHHAdapterConfig, TopologyAdapter, TopologyParseError


def _sequence(length: int) -> str:
    return "A" * length


def test_adapter_satisfies_topology_protocol() -> None:
    assert isinstance(HHHAdapter(), TopologyAdapter)


def test_variable_length_hhh_is_not_hardcoded_to_58() -> None:
    adapter = HHHAdapter(HHHAdapterConfig(min_helix_length=4))
    short_dssp = "--HHHH--HHHH---HHHH--"
    long_dssp = "---HHHHHH---HHHHH----HHHHHHH---"
    short = adapter.parse(_sequence(len(short_dssp)), short_dssp)
    long = adapter.parse(_sequence(len(long_dssp)), long_dssp)
    assert short.sequence_length != 58
    assert long.sequence_length != 58
    assert tuple(segment.length for segment in short.helix_segments) == (4, 4, 4)
    assert tuple(segment.length for segment in long.helix_segments) == (6, 5, 7)
    assert short.topology_class == long.topology_class == "HHH"
    assert short.fingerprint != long.fingerprint


def test_regions_cover_terminals_helices_and_linkers() -> None:
    dssp = "--HHHH--HHHH---HHHH--"
    result = HHHAdapter(HHHAdapterConfig(min_helix_length=4)).parse(_sequence(len(dssp)), dssp)
    assert result.residue_regions[0] == "N_TERMINAL"
    assert result.residue_regions[2] == "HELIX_1"
    assert result.residue_regions[6] == "LINKER_1"
    assert result.residue_regions[8] == "HELIX_2"
    assert result.residue_regions[-1] == "C_TERMINAL"
    assert len(result.residue_regions) == len(dssp)


@pytest.mark.parametrize(
    "dssp, message",
    [
        ("HHHH--HHHH", "observed 2"),
        ("HHHH-HHHH-HHHH-HHHH", "observed 4"),
        ("HHHH--HH--HHHH--HH", "observed 2"),
    ],
)
def test_invalid_helix_count_or_short_fragment_is_rejected(dssp: str, message: str) -> None:
    with pytest.raises(TopologyParseError, match=message):
        HHHAdapter(HHHAdapterConfig(min_helix_length=4)).parse(_sequence(len(dssp)), dssp)


def test_retention_reports_overlap_and_boundary_shift() -> None:
    adapter = HHHAdapter(
        HHHAdapterConfig(
            min_helix_length=4,
            retention_min_mean_iou=0.70,
            retention_max_boundary_shift=2,
        )
    )
    reference_dssp = "--HHHHH---HHHHH---HHHHH--"
    candidate_dssp = "---HHHH---HHHHH---HHHHH--"
    reference = adapter.parse(_sequence(len(reference_dssp)), reference_dssp)
    retention = adapter.evaluate_retention(
        reference,
        _sequence(len(candidate_dssp)),
        candidate_dssp,
    )
    assert retention.length_preserved
    assert retention.helix_count_preserved
    assert retention.max_boundary_shift == 1
    assert retention.mean_helix_iou > 0.70
    assert retention.retained


def test_failed_candidate_parse_becomes_noncompensable_retention_failure() -> None:
    adapter = HHHAdapter(HHHAdapterConfig(min_helix_length=4))
    dssp = "--HHHH--HHHH--HHHH--"
    reference = adapter.parse(_sequence(len(dssp)), dssp)
    retention = adapter.evaluate_retention(reference, _sequence(len(dssp)), "-" * len(dssp))
    assert not retention.retained
    assert not retention.helix_count_preserved
    assert retention.mean_helix_iou == 0.0
    assert retention.failure_reason
PY

    cat >"$payload/docs/architecture/hhh_topology_adapter.md" <<'MD'
# Variable-length HHH Topology Adapter

`topology` package separates topology-agnostic core（拓扑无关核心）与 topology-specific adapter
（拓扑专用适配器）。MCTS core 不需要知道 HHH 的螺旋数；它只消费适配器产生的固定解析结果和后续角色/门控。

```text
sequence + DSSP secondary structure
               │
               ▼
          HHHAdapter
               │
      ┌────────┼────────┐
      ▼        ▼        ▼
 3 helices  2 linkers  terminal flanks
      │        │        │
      └────────┼────────┘
               ▼
    TopologyParseResult + fingerprint
               │
     ┌─────────┴──────────┐
     ▼                    ▼
Scaffold normalization   Monomer retention gate
```

## Frozen semantics（冻结语义）

- DSSP `H/G/I` 默认视为 helix；最短 helix、linker 和 terminal flank 门槛由 config 注入。
- residue interval 使用 zero-based half-open `[start, end)`，避免边界歧义。
- topology fingerprint 绑定长度及 helix/linker/terminal 边界，但不绑定具体 amino-acid sequence。
- HHH 必须恰好有三条满足门槛的 helix；四螺旋不会被“勉强”解析成 HHH。
- retention 使用每条 helix 的 IoU（intersection over union，交并比）和最大边界漂移。

## 本阶段故意不做的工作

适配器不运行 mkdssp；DSSP worker/normalization stage 负责提供 secondary-structure string。它也不凭一维
DSSP 推断 core/surface/interface，因为 residue role 需要三维坐标、SASA、接触和 pose context。后续阶段才用
这些角色构建 `legal_action_mask[L,20]` 与 topology prior。
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_4A_STATUS=FAIL\nRC=66\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 66
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_4A_STATUS=FAIL\nRC=67\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 67
    fi

    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/topology \
                tests/unit/scaffold_library \
                tests/unit/input \
                tests/unit/runtime \
                tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_4A_STATUS=FAIL\nRC=68\nTEST_RC=%s\nREASON=HHH_ADAPTER_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 68
    fi

    printf 'STAGE_4A_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nTOPOLOGY_IMPORT_READY=true\nHHH_VARIABLE_LENGTH_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_4a_main "$@"
STAGE_4A_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_4A_RC"
fi
return "$STAGE_4A_RC"
