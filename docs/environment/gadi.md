# Gadi (NCI) preliminary guide (Phase 3A)

**Status: NOT validated. Preliminary only.**  
Do **not** invent project codes, PBS/queue names, modules, or filesystem paths.

## Intent

Follow the same documentation structure as Phoenix/Pawsey and the same software pins (`requirements.md`).

## Transferable

- R **4.6.2**, brmDE **0.1.3@492fc89**, brms **2.24.0**, cmdstanr **0.9.0**, CmdStan **2.40.0**.
- Isolated project library + campaign `R_ENVIRON_USER`.
- SSH GitHub auth for pipeline (read) and registry (read/write).
- Coordinator via `distributed_run.R`; scientific execution remains `batch_run.R --config … --cell-type …`.
- Verify environment on the **execution** node, not only the login node.

## Platform-specific (UNVERIFIED)

| Topic | Status |
|-------|--------|
| R 4.6.2 provision (module / container) | **UNVERIFIED** |
| Project storage for R libs + CmdStan | **UNVERIFIED** |
| PBS/jobfs vs `/scratch` for TMPDIR | **UNVERIFIED** |
| Compute-node outbound SSH to GitHub | **UNVERIFIED** |
| Site config file | `config/gadi.yml` when paths known |
| Activation script | `scripts/env/activate_R46_gadi.sh` — **not created** until paths verified |

## Out of scope for Phase 3A–3B

No install, no scheduler tests, no registry participation from Gadi.
