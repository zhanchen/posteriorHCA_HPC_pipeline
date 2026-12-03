# Setonix (Pawsey) preliminary checklist (Phase 2B)

Do **not** invent account IDs, project codes, module names, or filesystem roots.

## Transferable from Phoenix Phase 2B

- Same package pins (`requirements.md`); brmDE `@ 492fc89`.
- Same activation pattern: dedicated R≥4.6 env + campaign `R_ENVIRON_USER` (do not rely on a login `~/.Renviron`).
- Same model formulas and pilot CLI; fitting uses `parallelly::availableCores()` within Slurm `cpus_per_task`.
- Offline disease CSV under `config/resources/`.
- Separate pilot vs production campaign directories.

## Phoenix lessons to apply

1. Prefer project/group filesystem for R libraries if home quotas are tight.
2. Isolate compilers from any legacy `Makevars` (`R_MAKEVARS_USER=/dev/null` or campaign Makevars).
3. Workers need the **same R binary** (container or module) — not only `R_LIBS_USER`.
4. Start with small crew worker counts for pilots.

## Platform-specific TBD on Setonix

| Topic | Status |
|-------|--------|
| R ≥ 4.6 module / Spack / container | TBD |
| Project R library path | TBD |
| CmdStan build | TBD |
| Slurm account / partition | TBD |
| Input H5AD path | Update `config/pawsey.yml` |
| Network on login vs compute | TBD |

Out of scope for Phase 2B: install/test on Pawsey; Gadi/PBS.
