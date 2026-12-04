# Portable HPC deployment (posteriorHCA)

This document is the **common** deployment guide. Phoenix is the validated
reference implementation. Other HPCs follow the same steps with site-specific
paths discovered locally — never invent module names, accounts or mounts.

## What you need

| Artefact | Location |
|----------|----------|
| Pipeline repository | this repo (`posteriorHCA_HPC_pipeline`) |
| Private task registry | `git@github.com:zhanchen/posteriorHCA_registry.git` (`config/registry.yml`) |
| Software pins | `docs/environment/package_versions.csv`, `docs/environment/requirements.md` |
| Canonical input identity | `config/input_dataset.yml` (MD5 + provenance) |
| Site template | `config/phoenix.yml` (reference) / `config/pawsey.yml` (placeholders) |

You do **not** need to understand Stan models or the targets graph to deploy.

## Architecture (Phase 3B.2)

```text
Login / workflow node (GitHub)          Slurm compute (offline)
──────────────────────────────          ───────────────────────
check_environment.R --full              activate site env
distributed_run.R                       phase3b_dummy_compute / batch_run
  claim → sbatch → monitor → sync       no GitHub access
```

- **Control plane** claims cell types and updates GitHub.
- **Compute jobs** run offline against the local targets store.
- Gene-level progress stays in the local `_targets` store (no gene-level registry).

## Steps (any HPC)

1. **Discover the site**
   - Scheduler (`sbatch` / PBS / …), account, partitions/queues.
   - Shared filesystem mounts for pipeline, input, output, TMPDIR.
   - How software is provisioned (Conda, modules, containers).

2. **Provision a compatible environment**
   - Satisfy `docs/environment/requirements.md` (R ≥ 4.6, brmDE 0.1.3 @ `492fc89…`, CmdStan 2.40.0, …).
   - On Phoenix: `bash scripts/env/setup_R46_phoenix.sh` then
     `source scripts/env/activate_R46_phoenix.sh`.
   - Do **not** use legacy Phoenix `use_R_env` (R 4.5.3) for this pipeline.

3. **Create site YAML + activation**
   - Copy `config/phoenix.yml` or `config/pawsey.yml`.
   - Fill `site`, `scheduler`, `environment.*`, `input.h5ad`, `output.root`,
     `tmpdir`, `registry.*`, `slurm.script_lines`, `verification.*`.
   - Point `input.dataset_manifest` at `config/input_dataset.yml`.
   - Activation must make ordinary `Rscript` and `Rscript --vanilla` equivalent
     for library paths (Phoenix uses `R_ENVIRON_USER` → campaign Renviron).

4. **Obtain and verify the canonical input**
   - Copy the **same** H5AD identified in `config/input_dataset.yml`.
   - On a **compute / data-transfer node**, compute MD5 and confirm it matches
     the expected value in the manifest (mismatch is a critical failure).
   - Cache evidence is reused only when path, size and mtime are unchanged.

5. **Configure GitHub authentication (control plane only)**
   - Non-interactive SSH (`BatchMode`) to `git@github.com`.
   - Read access to the pipeline remote; read/write to the registry remote.
   - See `scripts/env/github_auth.md`. Never put secrets in YAML or Slurm logs.
   - Compute nodes must **not** require GitHub.

6. **Run unified verification**
   ```bash
   source <site-activation>
   # Lightweight
   Rscript --vanilla scripts/check_environment.R --config config/<site>.yml

   # Full deployment gate (control plane)
   Rscript --vanilla scripts/check_environment.R --config config/<site>.yml --full
   ```
   - Writes `.tmp/phase3a_env_check.csv` and the site `verification.result_path` JSON.
   - Non-zero exit if any mandatory check FAILs or remains NOT_TESTED in `--full`.
   - `--skip-md5` cannot produce a valid full PASS.
   - Compute smokes (MD5, H5AD metadata, CmdStan, crew) run via Slurm; no GitHub from compute.

7. **Resolve failures**
   - Wrong Conda/module → re-activate; confirm `environment.name` (UNKNOWN fails in `--full`).
   - Library bleed from legacy envs → FAIL; fix activation / Renviron isolation.
   - Missing package or wrong brmDE SHA → FAIL; reinstall from pins.
   - MD5 mismatch → stop; re-obtain canonical input (do not rewrite expected MD5).
   - GitHub FAIL on control → fix SSH/`known_hosts`/keys.
   - Scheduler FAIL → fix PATH/account/partition in site YAML.
   - `master_worker_env` NOT_TESTED/FAIL → inspect `.tmp/logs/phase3b2_smoke_*.out`.

8. **Prepare distributed execution**
   ```bash
   # Prefer a unique test campaign rather than resetting the shared "test" campaign
   export POSTERIOR_HCA_CAMPAIGN=test_$(date +%Y%m%d%H%M%S)

   # If you must reset a shared campaign: verify no coordinators/jobs remain, then:
   export POSTERIOR_HCA_AUTHORISE_CAMPAIGN_RESET=1
   bash scripts/phase3b_prepare_and_submit.sh
   ```
   `distributed_run.R` refuses to start without a matching PASS verification
   artefact. Bypass requires **both** `--skip-verification` and
   `POSTERIOR_HCA_ALLOW_SKIP_VERIFICATION=1` (isolated dummy tests only).
   Historical `reports/*.html` are not gate artefacts.

## Phoenix reference commands

```bash
cd /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
source scripts/env/activate_R46_phoenix.sh
Rscript --vanilla scripts/check_environment.R --config config/phoenix.yml --full
```

## Agent prompt

For an unfamiliar HPC, use `docs/prompts/deploy_unfamiliar_hpc.md`.
