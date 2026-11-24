"""Installed marker and public contract for strict TargetDesignSpec key validation."""

STRICT_TARGET_DESIGN_SPEC_KEYS_VERSION = "strict-target-design-spec-keys-v1"

ROOT_KEYS = frozenset({
    "spec_version", "target", "binding_site", "scaffold_search",
    "pose_search", "interaction", "selection",
})
