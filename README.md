# posteriorHCA HPC pipeline

Gene-level Bayesian modelling of healthy Human Cell Atlas (HCA) pseudobulk
expression across tissues, ages and sexes, using
[`brmDE`](https://github.com/stemangiola/brmDE) and the
[targets](https://books.ropensci.org/targets/) / [crew](https://wlandau.github.io/crew/)
framework on shared HPC systems.

This README is the entry point for researchers and developers deploying or
running the pipeline. Historical phase notes live under `reports/`.

## Deploy on a new HPC (start here)

| Path | Audience |
|------|----------|
| **[docs/deployment.md](docs/deployment.md)** | Manual, step-by-step deployment |
| **[docs/prompts/deploy_unfamiliar_hpc.md](docs/prompts/deploy_unfamiliar_hpc.md)** | Reusable prompt for an AI agent assisting deployment |

Phoenix is the validated reference site. Pawsey/Gadi templates exist but are
**not** validated in this phase. PBS is **not** supported.

---

## 1. Project overview

| | |
|--|--|
| **Purpose** | Fit per–cell-type ZINB models with tissue fixed effects and age/sex interactions; produce five downstream inference targets |
| **Input** | Canonical H5AD identified in [`config/input_dataset.yml`](config/input_dataset.yml) (Ensembl gene IDs; required `obs` columns listed there) |
| **Outputs** | Per–cell-type `targets` stores under the site `output.root`, plus five independent downstream result objects |
| **Coordination** | Private GitHub **task registry** (cell-type claims only; no gene-level registry updates) |

Collaborators obtain the canonical H5AD and private registry access from the
project maintainers (paths and checksums are documented in
`config/input_dataset.yml` and `config/registry.yml`). There is no public
download URL for the input dataset.

## 2. Architecture

```text
Control plane (login / workflow node, GitHub egress)
  check_environment.R --full
  distributed_run.R          claim → sbatch → monitor → sync registry
        │
        ▼
Compute (Slurm, offline — no GitHub)
  activate site environment
  phase3b_dummy_compute / batch_run + targets + crew workers
  local _targets store (gene progress stays local)
```

- **Registry:** `git@github.com:zhanchen/posteriorHCA_registry.git` (private).
- **Fast-forward Git pushes** serialise cell-type claims across sites.
- **Scientific settings** (formula, priors, MCMC) live only in
  `dynamic_tar_script.R` — not in YAML.

## 3. Prerequisites

- Shared filesystem for pipeline clone, input H5AD, outputs and TMPDIR
- Scheduler: **Slurm** (account + partition known). PBS/other: unsupported
- Software stack matching [`docs/environment/requirements.md`](docs/environment/requirements.md)
  (R ≥ 4.6, brmDE `0.1.3` @ `492fc89…`, CmdStan 2.40.0, …)
- Control-plane SSH access to GitHub (pipeline read; registry read/write)
- Canonical input copy whose MD5 matches `config/input_dataset.yml`

Phoenix: use `scripts/env/activate_R46_phoenix.sh` (Conda env `R46_brmDE`).
Do **not** use legacy `use_R_env` for this pipeline.

## 4. Quick start

```bash
git clone git@github.com:zhanchen/posteriorHCA_HPC_pipeline.git
cd posteriorHCA_HPC_pipeline

# Site-specific: activate the provisioned environment
source scripts/env/activate_R46_phoenix.sh   # Phoenix reference

# Lightweight checks (no large MD5 / no smoke jobs)
Rscript --vanilla scripts/check_environment.R --config config/<site>.yml

# Full deployment verification (control plane; orchestrates compute smokes)
Rscript --vanilla scripts/check_environment.R --config config/<site>.yml --full

# Single cell type (compute node; after verification)
Rscript batch_run.R --config config/<site>.yml --cell-type plasma --preflight
```

## 5. Deploy on a new HPC

Follow **[docs/deployment.md](docs/deployment.md)**. For agent-assisted work,
use **[docs/prompts/deploy_unfamiliar_hpc.md](docs/prompts/deploy_unfamiliar_hpc.md)**.

Site-specific absolute paths belong in `config/<site>.yml` and
`docs/environment/<site>.md` — not in generic instructions.

## 6. Configuration reference

| File | Role |
|------|------|
| `config/registry.yml` | Shared registry URL, branch, default campaign |
| `config/input_dataset.yml` | Canonical dataset id, MD5, required `obs` columns |
| `config/environment_phoenix.yml` | Shared Phoenix env defaults (merged into pilots) |
| `config/<site>.yml` | Paths, scheduler, activation, verification artefact paths, optional controller overrides |
| `dynamic_tar_script.R` | Scientific model + production controller defaults |

Pilots omit duplicated `environment:` blocks; `load_pipeline_config()` merges
`config/environment_<site>.yml` when `site:` matches.

## 7. Environment verification

```bash
source <site-activation>
Rscript --vanilla scripts/check_environment.R --config config/<site>.yml --full
```

| Status | Meaning |
|--------|---------|
| **PASS** | Check succeeded |
| **FAIL** | Blocking failure — do not start distributed execution |
| **WARNING** | Non-blocking concern; still inspect |
| **NOT_TESTED** | Not run; in `--full`, mandatory NOT_TESTED counts as failure |

`--full` orchestrates a lightweight Slurm probe (account/partition) and a
compute-node smoke (MD5, H5AD metadata, CmdStan sample, crew worker). It does
**not** contact GitHub from compute jobs. `--skip-md5` is incompatible with a
valid full PASS.

Artefact: site `verification.result_path` (JSON). Historical HTML under
`reports/` is **not** a deployment gate.

## 8. Running the pipeline

**Standalone cell type** (scientific targets store):

```bash
Rscript batch_run.R --config config/<site>.yml --cell-type <name>
```

**Distributed dummy testing** (registry + offline Slurm; no production fits):

```bash
# After a PASS --full artefact; unique campaign recommended for tests
export POSTERIOR_HCA_CAMPAIGN=test_$(date +%Y%m%d%H%M%S)
# Campaign reset requires explicit authorisation — see docs/deployment.md
Rscript distributed_run.R --site-config config/<site>.yml --site <unique_label> --once
```

Scientific multi-site batch execution is deferred to **Phase 3D**.

## 9. Monitoring and recovery

- Registry: clone and inspect `campaigns/<id>/tasks.csv` (status, site, claim_id, job_id)
- Local claim state: site `registry.state_root` (per coordinator site + claim)
- Targets store: `<output.root>/<version_prefix>_<cell>/_targets`
- Restart coordinators safely: recovery **does not** resubmit when scheduler
  status is uncertain; dual coordinators use a per-campaign recovery lock
- Authorised release of a stuck running claim:
  `distributed_run.R --authorise-recovery --recover-cell-type X --recover-claim-id ID`

## 10. Current support and limitations

| Site / feature | Status |
|----------------|--------|
| Phoenix (Slurm + R46_brmDE) | Validated reference |
| Pawsey Setonix | Template only — Phase 3C |
| Gadi / PBS | **Not supported** |
| Distributed scientific fits | Deferred to Phase 3D |
| Dummy registry concurrency | Supported (Phase 3B) |

## 11. Scientific specification and outputs

Abundance (brmDE appends `offset(offset)`):

```r
~ 1 + assay_groups_altered + (1 | dataset_id_altered) + tissue_groups +
  age_decade:tissue_groups + sex:tissue_groups +
  age_decade:sex:tissue_groups + ethnicity_groups:tissue_groups
```

Dispersion `shape ~ 1`; family ZINB; priors coefficient scale 1.4, df 3;
MCMC 2 chains, 400 warmup, 500 sampling (cmdstanr).

**Five downstream targets** (independent branches): age monotonic changes,
sex differences at decades, tissue contrasts, and related inference objects
built from fitted draws (see `dynamic_tar_script.R` / Phase 2G report).

## 12. Documentation and validation reports

| Document | Description |
|----------|-------------|
| [docs/deployment.md](docs/deployment.md) | Portable deployment guide |
| [docs/prompts/deploy_unfamiliar_hpc.md](docs/prompts/deploy_unfamiliar_hpc.md) | Agent deployment prompt |
| [docs/environment/requirements.md](docs/environment/requirements.md) | Software pins |
| [docs/environment/phoenix.md](docs/environment/phoenix.md) | Phoenix site notes |
| [docs/input_contract.md](docs/input_contract.md) | Input schema |
| [scripts/env/github_auth.md](scripts/env/github_auth.md) | Control-plane GitHub auth |
| [reports/phase_03ab_environment_and_registry_validation.qmd](reports/phase_03ab_environment_and_registry_validation.qmd) | Phase 3A–3B.2 validation |
| [reports/phase_02g_final_code_review.md](reports/phase_02g_final_code_review.md) | Controller / downstream baseline |

## Repository layout

```text
TAR_SCRIPTS/
├── batch_run.R                      # Single cell-type driver
├── distributed_run.R                # Control-plane registry coordinator
├── dynamic_tar_script.R             # targets graph + scientific defaults
├── config/
│   ├── phoenix.yml                  # Phoenix production site
│   ├── phoenix_pilot_*.yml          # Isolated pilots (env merged)
│   ├── environment_phoenix.yml      # Shared Phoenix environment block
│   ├── pawsey.yml                   # Setonix template (unvalidated)
│   ├── registry.yml                 # Shared registry identity
│   ├── input_dataset.yml            # Canonical input + MD5
│   └── cell_type_manifest.csv
├── functions/
│   ├── load_pipeline_config.R
│   ├── load_registry_config.R
│   ├── deployment_verification.R    # Gate artefact helpers
│   ├── task_registry.R              # Git FF claims + completion
│   └── …
├── scripts/
│   ├── check_environment.R          # Unified verification (--full)
│   ├── phase3b_dummy_compute.R/.slurm
│   ├── phase3b_prepare_and_submit.sh
│   └── env/                         # Activation, Renviron, smokes
├── docs/
│   ├── deployment.md
│   ├── prompts/deploy_unfamiliar_hpc.md
│   └── environment/
└── reports/                         # Validation QMD/HTML (not the gate)
```
