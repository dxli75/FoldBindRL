# Historical structural inputs

`manifest.json` maps target-specific Context, field, target-manifest and patch artifacts to their deposited files. The PD-L1 entries also include the repository's original geometry mask and root portfolio. Compressed files preserve the original bytes; `original_sha256` applies after decompression.

The Context files contain derived pose transforms and action/opportunity descriptions, not the Cao PDB library or rotamer database. Their embedded resource paths are historical identifiers. Use the repository preparation scripts and your resource settings to build a runtime deployment. These files let readers inspect the exact archived geometry/configuration authorities alongside the reported experiment windows and splits.

Example (Python standard library):

```python
import gzip, hashlib, json
from pathlib import Path
root = Path("paper_data")
for row in json.loads((root / "results/inputs/manifest.json").read_bytes()):
    raw = (root / row["file"]).read_bytes()
    if row["encoding"] == "gzip":
        raw = gzip.decompress(raw)
    assert hashlib.sha256(raw).hexdigest() == row["original_sha256"]
```
