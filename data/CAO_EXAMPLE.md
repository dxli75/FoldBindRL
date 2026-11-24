# Historical PD-L1 scaffold example

This is the example that completed generation and downstream evaluation in the user-reported RTX4090 deployment. It remains a historical LOCKED_TEST replay, not new held-out evidence or training input.

- Upstream dataset: Cao et al., 2021 minibinder scaffold release.
- Source archive: https://files.ipd.uw.edu/pub/robust_de_novo_design_minibinders_2021/supplemental_files/scaffolds.tar.gz
- File: `HHH_ems/HHH_ems_03524.pdb`.
- SHA256: `adaf71962d8107ba500f5f35feb01e373ada7f437c8e3d96bae958ff209a222e`.
- Root, checkpoint and attempt identifiers: `pdl1_example.json`.

The PDB is not redistributed in this archive. Obtain it from the upstream release under its applicable terms. Public download availability is not itself a redistribution license. Cite the upstream work associated with the release; a verified full bibliographic citation has not yet been added here.

## Prepare the exact structure

Run from the repository root, choosing one command:

```bash
# Reuse an already extracted full library:
python code/prepare/prepare_cao_example.py --library /path/to/scaffolds --destination /path/to/prepared/scaffolds

# Or use an existing official archive:
python code/prepare/prepare_cao_example.py --archive /path/to/scaffolds.tar.gz --destination /path/to/prepared/scaffolds

# Or download the full archive and select the one structure:
python code/prepare/prepare_cao_example.py --download /path/to/downloads/scaffolds.tar.gz --destination /path/to/prepared/scaffolds
```

The tool installs only the named PDB, verifies its expected SHA256, and refuses to overwrite a different existing file. It does not extract arbitrary archive paths. Download mode fetches the full archive and does not support automatic resume; preserve interrupted partial files before retrying. Network download has not been retested during this packaging update.

## Remaining runtime dependencies

The matching structural context and design mask are included in `data/pdl1_inputs/`. Prepare the external receptor and authorized rotamer resource, then run the public example builder as described in `environment/ISOLATED.md`. The scaffold extraction alone does not run generation.
