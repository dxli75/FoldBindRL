from __future__ import annotations

CLI_CONTRACTS={
 "search":("scripts/run/run_generation4_formal_wave_search.py",("--project","--authority","--ledger","--config","--checkpoint","--native_feature","--output","--wave-index","--physical-gpu-id")),
 "terminal_portfolio":("scripts/data/build_generation4_wave_terminal_portfolio.py",("--project","--repaired-search","--authority","--config","--output")),
 "esmfold":("scripts/run/run_terminal_workplan_esmfold.py",("--project-root","--terminal-workplan","--esm-fold","--mkdssp","--work-root","--physical-gpu-id","--write")),
 "monomer_gate":("scripts/data/evaluate_production_monomer_gate.py",("--project-root","--terminal-workplan","--esmfold-run-artifact","--context-artifact","--scaffold-root","--mkdssp","--write")),
 "boltz_workplan":("scripts/data/build_mcts_portfolio_boltz2_workplan.py",("--project-root","--monomer-gate-artifact","--metric-source-workplan","--target-manifest","--expected-candidate-count","--write")),
 "boltz2":("scripts/run/run_boltz2_complex_workplan.py",("--project-root","--workplan","--boltz-python","--boltz-executable","--boltz-cache","--work-root","--physical-gpu-id","--write")),
 "interface":("scripts/data/cache_boltz2_complex_interface_evidence.py",("--project-root","--boltz-run-artifact","--target-manifest","--target-patch","--expected-record-count","--write")),
 "validity":("scripts/data/cache_mcts_portfolio_complex_validity_gate.py",("--project-root","--interface-evidence-artifact","--expected-candidate-count","--write")),
 "chemistry":("scripts/data/cache_mcts_portfolio_interface_chemistry.py",("--project-root","--interface-evidence-artifact","--validity-gate-artifact","--target-manifest","--target-patch","--expected-passing-count","--write")),
 "terminal_reward":("scripts/data/cache_mcts_portfolio_terminal_evaluations.py",("--project-root","--portfolio-artifact","--monomer-gate-artifact","--interface-evidence-artifact","--validity-gate-artifact","--chemistry-artifact","--anchor-realization-artifact","--expected-candidate-count","--write")),
 "backup":("scripts/data/commit_mcts_portfolio_terminal_backups.py",("--project-root","--search-run","--search-workplan","--portfolio-artifact","--terminal-evaluation-artifact","--expected-backup-count","--write")),
 "rewarded_snapshots":("scripts/data/commit_production_wave_rewarded_snapshots.py",("--project-root","--search-run","--search-workplan","--terminal-evaluation","--native-backup","--replay","--ledger","--write")),
}

__all__=["CLI_CONTRACTS"]
