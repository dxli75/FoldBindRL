"""FoldBindRL input API with cycle-safe lazy public exports."""

from __future__ import annotations

from importlib import import_module

_EXPORTS = {
    "DesignRequestLoader": (".design_request_loader", "DesignRequestLoader"),
    "RequestLoadError": (".design_request_loader", "RequestLoadError"),
    "InputValidationError": (".input_validator", "InputValidationError"),
    "InputValidator": (".input_validator", "InputValidator"),
    "ValidatedInput": (".input_validator", "ValidatedInput"),
    "LoadedStructure": (".structure_loader", "LoadedStructure"),
    "ResidueKey": (".structure_loader", "ResidueKey"),
    "StructureLoadError": (".structure_loader", "StructureLoadError"),
    "StructureLoader": (".structure_loader", "StructureLoader"),
    "TargetPatchError": (".target_patch_validator", "TargetPatchError"),
    "TargetPatchValidator": (".target_patch_validator", "TargetPatchValidator"),
}

__all__ = sorted(_EXPORTS)

def __getattr__(name: str):
    try:
        module_name, attribute = _EXPORTS[name]
    except KeyError as error:
        raise AttributeError(name) from error
    value = getattr(import_module(module_name, __name__), attribute)
    globals()[name] = value
    return value
