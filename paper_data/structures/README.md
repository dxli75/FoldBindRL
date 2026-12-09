# Manuscript structure archives

The molecular structures and confidence files are stored in three independent ZIP archives in this directory. Each is below 100 MiB and contains different files. Download all three, or clone the repository to obtain them together.

| Archive | Size | Files |
|---|---|---|
| [FoldBindRL_structures_part01.zip](FoldBindRL_structures_part01.zip) | 87.64 MiB | 1985 |
| [FoldBindRL_structures_part02.zip](FoldBindRL_structures_part02.zip) | 87.65 MiB | 1986 |
| [FoldBindRL_structures_part03.zip](FoldBindRL_structures_part03.zip) | 87.65 MiB | 1986 |

Together they contain the same 5,957 files as the original structure deposit: 2,917 AF3 complexes, 2,823 repacked complexes and 217 confidence/PAE files. Coordinate and confidence bytes are unchanged; only the ZIP grouping has changed. You do not concatenate these archives.

From repository root, verify the archives and extract all three:

```bash
(cd paper_data/structures && sha256sum -c SHA256SUMS.txt)
for part in paper_data/structures/FoldBindRL_structures_part{01,02,03}.zip; do
  unzip -n "$part" -d .
done
python code/prepare/verify_paper_data.py --repository "$PWD" \
  --output /absolute/path/to/checks/files.json
```

Each ZIP contains repository-relative paths. After extraction the files appear under `paper_data/structures/af3/`, `rosetta/` and `af3_confidence/`. `-n` preserves any files already extracted; the verification script detects missing or differing files. For a fresh download, use a new checkout or directory.

The `paper_data/results/` correspondence tables identify individual structures by SHA-256 and map them to methods, targets, sequences, roots and attempts. See [the data guide](../README.md) for statistical definitions and analysis commands. Scientific structure filenames identify the uncompressed SHA-256; the adjacent checksum file verifies these three ZIP archives.
