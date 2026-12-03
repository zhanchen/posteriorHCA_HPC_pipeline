# Setonix (Pawsey) deployment guide (Phase 3A/3C handover)

**Status: NOT validated on Pawsey.** Phoenix is the only HPC actively deployed in Phase 3A–3B.  
Do **not** invent account IDs, project codes, module names, filesystem roots, or scheduler settings.

## Goal

Match the Phoenix **reference pins** (`requirements.md` / `package_versions.csv`) and participate in the same GitHub registry test campaign using an independent registry clone.

## Transferable from Phoenix

| Topic | Phoenix reference | Pawsey action |
|-------|-------------------|---------------|
| R | 4.6.2 | Provide equivalent dedicated env (**TBD** module/Spack/container) |
| brmDE | 0.1.3 @ `492fc89` | Install into isolated project library; stamp SHA |
| brms / cmdstanr / CmdStan | 2.24.0 / 0.9.0 / 2.40.0 | Match versions; build CmdStan on project FS if home quota is tight |
| Activation | `scripts/env/activate_R46_phoenix.sh` | Add `activate_R46_pawsey.sh` when paths known — **do not** copy Phoenix absolute paths blindly |
| Campaign Renviron | `Renviron.R46_phoenix` | Site-specific Renviron via `R_ENVIRON_USER` |
| GitHub | SSH BatchMode | Same; registry R/W; pipeline read |
| Coordinator | `distributed_run.R` + Slurm wrapper | Site Slurm script with **verified** account/partition |
| Scientific CLI | `batch_run.R --config … --cell-type …` | Use when Phase 3D integrates; Phase 3C stays dummy |

## Platform-specific (UNVERIFIED)

| Topic | Status |
|-------|--------|
| R ≥ 4.6.2 provision method | **UNVERIFIED** |
| Project / group R library path | **UNVERIFIED** |
| CmdStan build path | **UNVERIFIED** |
| Slurm account / partition / QoS | **UNVERIFIED** — do not copy `saigencir003` / `icelake` |
| Input H5AD path | Update `config/pawsey.yml` when known |
| Network on login vs compute | **UNVERIFIED** — re-check GitHub SSH on the coordinator compute node |
| Module conflicts with conda | **UNVERIFIED** |

## Agent checklist (Phase 3C)

Detailed agent-friendly steps: `docs/phase_03c_pawsey_handover.md`.

Minimum sequence once site paths exist:

1. Create/activate dedicated R 4.6.2 env + isolated libs (preserve any legacy env).
2. Install pins without upgrading past `package_versions.csv`.
3. Configure SSH GitHub auth (no tokens in repo/logs).
4. `Rscript scripts/check_environment.R --config config/pawsey.yml` (expect path WARNINGs until filled).
5. Clone registry; run `--registry-write-test` against campaign `test`.
6. Submit dummy coordinator(s) with unique `--registry-dir` and site label `pawsey`.
7. Synchronise readiness with Phoenix via agreed barrier commit or shared ready marker in the registry test campaign notes — **without** requiring live inter-agent chat if using time-based or registry-file barriers documented in the handover.
