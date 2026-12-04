# posteriorHCA HPC pipeline

Gene-level Bayesian modelling of healthy Human Cell Atlas (HCA) pseudobulk
expression across tissues, ages and sexes, using
[`brmDE`](https://github.com/stemangiola/brmDE) and the
[targets](https://books.ropensci.org/targets/) / [crew](https://wlandau.github.io/crew/)
framework on shared HPC systems.

This README is the primary developer entry point: clone, verify, join a
campaign, and start the registry-driven coordinator.

| Deploy path | Audience |
|-------------|----------|
| **[docs/deployment.md](docs/deployment.md)** | Full HPC deployment (new site) |
| **[docs/prompts/deploy_unfamiliar_hpc.md](docs/prompts/deploy_unfamiliar_hpc.md)** | Agent-assisted deployment |

Phoenix is the validated reference. Pawsey/Gadi are templates only. PBS is not supported.

---

## 1. Quick start (developers)

```bash
git clone git@github.com:zhanchen/posteriorHCA_HPC_pipeline.git
cd posteriorHCA_HPC_pipeline

# Activate the site environment (Phoenix reference)
source scripts/env/activate_R46_phoenix.sh

# Full deployment verification (control plane; required before coordinating)
Rscript --vanilla scripts/check_environment.R --config config/phoenix.yml --full
```

Canonical input H5AD and private registry access come from project maintainers
(`config/input_dataset.yml`, `config/registry.yml`). There is no public download URL.

GitHub SSH on the **control plane** only: see [`scripts/env/github_auth.md`](scripts/env/github_auth.md).

---

## 2. Architecture

```text
Control plane (login / workflow, GitHub)     Compute (Slurm, offline)
───────────────────────────────────────     ────────────────────────
check_environment.R --full
distributed_run.R  ──claim──► registry
  Mode A: scientific → batch_run command      targets + crew (local store)
  Mode dummy: sbatch phase3b_dummy_compute    (orchestration tests)
```

Cell-type claims live in the private GitHub registry. Gene progress stays in
the local `_targets` store (no gene-level registry updates).

---

## 3. Mode A — Registry-driven execution (preferred)

The coordinator **claims the next pending cell type** from GitHub. You do
**not** pass `--cell-type` or `--from-manifest`.

### Maintainer: initialise a shared scientific campaign (once)

```bash
source scripts/env/activate_R46_phoenix.sh
# Use an explicit campaign id; do not reset a live campaign without authorisation.
export POSTERIOR_HCA_CAMPAIGN=v2a_scientific   # example
export POSTERIOR_HCA_AUTHORISE_CAMPAIGN_RESET=1  # only after jobs/coordinators stopped
```

```r
# R — seed pending rows from the cell-type manifest (maintainer only)
source("functions/task_registry.R")
source("functions/load_registry_config.R")
cfg <- load_registry_config(site_config_path = "config/phoenix.yml")
dir <- file.path(cfg$clone_root, paste0("init_", Sys.getpid()))
reg <- open_registry(cfg$url, dir, branch = cfg$branch)
registry_fetch(reg)
manifest <- utils::read.csv("config/cell_type_manifest.csv", stringsAsFactors = FALSE)
cts <- manifest$cell_type[manifest$include_in_v2 %in% c(TRUE, "TRUE", "true", 1, "1")]
# Prefer reset_registry_campaign() when re-seeding; requires authorisation flags.
init_registry_scaffold(
  reg$path,
  campaign = cfg$campaign,
  cell_types = cts,
  pipeline_commit = system2("git", c("rev-parse", "--short", "HEAD"), stdout = TRUE)[1],
  dataset_version = "v2",
  scientific_config = "dynamic_tar_script.R"
)
# git add / commit / push_ff(reg) — same pattern as scripts/phase3b_prepare_and_submit.sh
```

### Developer: join an existing campaign (no reset)

```bash
source scripts/env/activate_R46_phoenix.sh
# Match the shared campaign in config/registry.yml or override:
# export POSTERIOR_HCA_CAMPAIGN=v2a_scientific

Rscript distributed_run.R \
  --site-config config/phoenix.yml \
  --site phoenix_c1 \
  --mode scientific
```

Phase 3D.1 wires the scientific command:

```text
Rscript --vanilla batch_run.R --config <site.yml> --cell-type '<claimed>'
```

**Live `batch_run` / Slurm scientific submit is not enabled yet.** The
coordinator constructs and logs that command, then releases the claim unless
you use an orchestration simulation (below). End-to-end scientific submit
follows in a later phase.

### Restart / resume

```bash
# Same --site label reuses local claim state under registry.state_root
Rscript distributed_run.R \
  --site-config config/phoenix.yml \
  --site phoenix_c1 \
  --mode scientific
```

Stuck `running` claims (after verified job termination):

```bash
Rscript distributed_run.R \
  --site-config config/phoenix.yml \
  --site phoenix_c1 \
  --authorise-recovery \
  --recover-cell-type '<cell>' \
  --recover-claim-id '<uuid>'
```

### Registry orchestration check (simulation only)

Isolated campaign; **does not** run `batch_run`, Slurm scientific jobs, or
touch production campaign rows:

```bash
export POSTERIOR_HCA_CAMPAIGN=phase3d1_$(date +%Y%m%d%H%M%S)
export POSTERIOR_HCA_ALLOW_SKIP_VERIFICATION=1   # isolated test only

Rscript distributed_run.R \
  --site-config config/phoenix.yml \
  --site phoenix_orch_test \
  --mode scientific \
  --simulate-outcome done \
  --once --skip-recover --skip-verification
```

Use `--simulate-outcome failed` to exercise the failed transition.

---

## 4. Mode B — Standalone execution

Manually select cell types (no registry claim):

```bash
source scripts/env/activate_R46_phoenix.sh
Rscript batch_run.R --config config/phoenix.yml --cell-type plasma --preflight
Rscript batch_run.R --config config/phoenix.yml --cell-type plasma
```

---

## 5. Dummy distributed testing

Offline Slurm dummy tasks (Phase 3B concurrency). Prefer a unique campaign;
campaign reset requires `POSTERIOR_HCA_AUTHORISE_CAMPAIGN_RESET=1`.

```bash
Rscript distributed_run.R \
  --site-config config/phoenix.yml \
  --site phoenix_c1 \
  --mode dummy \
  --once
```

---

## 6. Monitoring and outputs

| What | Where |
|------|--------|
| Task status | Registry `campaigns/<id>/tasks.csv` (`pending` / `running` / `done` / `failed`) |
| Coordinator logs | `<registry.output_root>/coordinator_logs/` |
| Local claim state | `<registry.state_root>/<site>/<claim_id>/` |
| Scientific targets | `<output.root>/<version_prefix>_<cell>/_targets` |

---

## 7. Environment verification

```bash
Rscript --vanilla scripts/check_environment.R --config config/<site>.yml          # lightweight
Rscript --vanilla scripts/check_environment.R --config config/<site>.yml --full   # deployment gate
```

| Status | Meaning |
|--------|---------|
| **PASS** | Check succeeded |
| **FAIL** | Blocking |
| **WARNING** | Inspect |
| **NOT_TESTED** | In `--full`, mandatory NOT_TESTED fails the run |

Site-local artefact: `verification.result_path`. `reports/*.html` are not the gate.

---

## 8. Configuration

| File | Role |
|------|------|
| `config/registry.yml` | Shared registry URL / branch / default campaign |
| `config/input_dataset.yml` | Canonical input identity (MD5, required `obs`) |
| `config/<site>.yml` | Paths, scheduler, activation, registry local paths |
| `config/environment_phoenix.yml` | Shared Phoenix env defaults (pilots merge this) |
| `dynamic_tar_script.R` | Scientific model + production controller defaults |

---

## 9. Support and limitations

| Item | Status |
|------|--------|
| Phoenix env + `--full` verification | Validated |
| Registry claim / FF concurrency / dummy compute | Validated (Phase 3B) |
| Scientific command construction + simulated registry transitions | Phase 3D.1 |
| End-to-end scientific `batch_run` via coordinator | **Not yet** (wired, not submitted) |
| Pawsey / Gadi | Templates only |
| PBS | Unsupported |

---

## 10. Scientific specification (summary)

Abundance (brmDE appends `offset(offset)`):

```r
~ 1 + assay_groups_altered + (1 | dataset_id_altered) + tissue_groups +
  age_decade:tissue_groups + sex:tissue_groups +
  age_decade:sex:tissue_groups + ethnicity_groups:tissue_groups
```

ZINB; coefficient prior scale 1.4, df 3; 2 chains, 400 warmup, 500 sampling.
Five independent downstream targets (see `dynamic_tar_script.R`).

Further docs: [docs/deployment.md](docs/deployment.md),
[docs/environment/requirements.md](docs/environment/requirements.md),
[reports/phase_03ab_environment_and_registry_validation.qmd](reports/phase_03ab_environment_and_registry_validation.qmd).
