# Agent prompt — deploy posteriorHCA on an unfamiliar HPC

Copy this prompt when asking an agent to deploy the pipeline on a new cluster.
Do **not** invent paths, accounts, modules or partitions; discover them on the host.

---

You are deploying **posteriorHCA** (`posteriorHCA_HPC_pipeline`) on an unfamiliar HPC.

## Goal

Produce a working site configuration and a **PASS** result from:

```bash
Rscript scripts/check_environment.R --config config/<site>.yml --full
```

so another researcher can run the GitHub control plane + offline compute workflow.

## Hard constraints

- Reuse `config/registry.yml` → `git@github.com:zhanchen/posteriorHCA_registry.git` (do not create another registry repo).
- Reuse `config/input_dataset.yml` expected MD5 (do not generate a new expected checksum from an unverified local copy).
- Satisfy `docs/environment/requirements.md` / `package_versions.csv` (R ≥ 4.6, brmDE 0.1.3 @ `492fc89…`, CmdStan 2.40.0).
- Do **not** modify scientific pipeline settings, preprocessing, models, MCMC, or production targets stores.
- Do **not** launch production cell-type campaigns unless explicitly authorised.
- Compute jobs must run **offline** (no GitHub). Coordination stays on a network-enabled login/workflow node.
- Follow `docs/deployment.md`. Use Phoenix (`config/phoenix.yml`, `scripts/env/activate_R46_phoenix.sh`) only as a reference pattern.

## Required workflow

1. Discover scheduler, accounts, partitions/queues, shared filesystems, and software provisioning (Conda / module / container).
2. Provision a compatible environment; write an idempotent activation script.
3. Create `config/<site>.yml` from `config/pawsey.yml` or `config/phoenix.yml` with:
   - `site`, `scheduler`
   - `environment.type|name|activation|inheritance|renviron|r_libs|cmdstan`
   - `input.h5ad`, `input.dataset_manifest`
   - `output.root`, `tmpdir`
   - `registry.clone_root|state_root|output_root|compute_slurm`
   - `verification.result_path|checksum_cache`
   - `slurm.account|partition|script_lines` (activation inside `script_lines`)
4. Place the canonical H5AD; verify MD5 on a compute/data-transfer node against `config/input_dataset.yml`.
5. Configure non-interactive GitHub SSH for the **control plane only** (`scripts/env/github_auth.md`).
6. Run lightweight then `--full` verification; fix every FAIL / mandatory NOT_TESTED.
7. Document site-specific commands and remaining blockers; stop for human review before production claims.

## Success criteria

- `check_environment.R --full` exits 0 and writes a PASS site-local `deployment_verification.json`
  (not a historical `reports/*.html`). Mandatory checks include environment identity,
  library isolation, package/SHA pins, input MD5, H5AD metadata, live scheduler account
  probe, and master/worker CmdStan+crew smoke.
- `distributed_run.R` accepts the verification gate without bypass flags.
- Verification bypass (if used at all) requires both `--skip-verification` and
  `POSTERIOR_HCA_ALLOW_SKIP_VERIFICATION=1` for isolated dummy tests only.
- Prefer unique test campaign IDs; do not reset a shared campaign without
  `POSTERIOR_HCA_AUTHORISE_CAMPAIGN_RESET=1` after verifying jobs/coordinators are gone.
- Dummy offline Slurm compute still works when Phase 3B validation is requested.
- No secrets committed; no legacy environment accidentally activated.
- Clearly mark unsupported schedulers (e.g. PBS) — do not imply they are ready.
