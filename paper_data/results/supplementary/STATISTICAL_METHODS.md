# Statistical methods

## S1
Four methods, each 530 allocated attempts; 10 matched roots from six scaffolds. One root has 26 attempts and nine have 56. A high-reward hit requires Reward-ready and original frozen terminal Reward strictly >0.50. Failed/no-terminal attempts remain in the allocated denominator. Root differences are FULL minus comparator in percentage points. Average roots equally within each scaffold, then average the six scaffolds equally. Enumerate all 6^6=46,656 ordered scaffold bootstrap samples with replacement; use linear 2.5th and 97.5th percentiles. Intervals are exploratory and not multiplicity-adjusted; attempts are not independent training replicates.

## S2
Original Boltz-route C/S/Q/H only, restricted to Reward-ready records. Compute each component median within root, then arithmetic mean of the ten root medians. Do not substitute AF3 geometry, impute failed candidates, or pool all attempts. Frozen historical realization selection is retained and independently checked against the recovered original record.

## S3
Deduplicate exact full binder sequence within each method, never across methods. Retain all root/scaffold/attempt mappings and attempt-specific original rewards. Replicate external metric and AF3 structure identities were checked for agreement; no best-scoring replicate was selected. Joint pass is strict ipTM>0.80 AND binder Cα mean pLDDT>90 AND repacked global interface_dG_separated<−8 REU. Neither original Reward nor iPAE is a gate.

Use original AF3 coordinates (receptor A, binder B) for minimum interchain heavy-atom distance ≤5 Å. Patch positions: 2,6,9,37,39,41,49,59,96,98,100,102,103,104,105,106,107,108. Coverage=contacted patch residues/18; specificity=contacted patch residues/all contacted receptor residues. Symmetrize the two directed PAE entries of each contacting patch–binder residue pair, then take linear percentile 95. High patch means ≥14 contacted patch residues. ΔSASA and ΔG come from the matching archived repacked structure, not the original AF3 coordinates or Epatch. Normalized energy=100ΔG/ΔSASA, lower favorable. Table 6 is the per-method pooled median of high-patch unique candidates; median of per-candidate normalized energies, not ratio of medians.

All analysis was offline and read-only on original sources. No model, AF3, Boltz, ESMFold or PyRosetta rerun. The recomputation script and intermediate evidence are supplied alongside the workbook.
