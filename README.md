# posteriorHCA HPC pipeline

Bayesian gene-expression modelling of healthy HCA pseudobulk data with
[`brmDE`](https://github.com/stemangiola/brmDE),
[targets](https://books.ropensci.org/targets/), and
[crew](https://wlandau.github.io/crew/) on shared HPC systems.

## Startup

```bash
git clone git@github.com:zhanchen/posteriorHCA_HPC_pipeline.git
cd posteriorHCA_HPC_pipeline
source scripts/env/activate_R46_phoenix.sh   # Phoenix reference environment

# 1) Verify this host can participate
Rscript scripts/check_environment.R --config config/phoenix.yml
# For a full deployment gate (MD5, smoke jobs, registry write): add --full

# 2a) Registry-driven run (control plane with GitHub access)
Rscript distributed_run.R --config config/phoenix.yml

# 2b) Or standalone single cell type (compute node)
Rscript batch_run.R --config config/phoenix.yml --cell-type plasma
```

Canonical input and private registry access are provided by maintainers
(`config/input_dataset.yml`, `config/registry.yml`). Site paths and scheduler
settings live in `config/<site>.yml`.

New HPC deployment: [docs/deployment.md](docs/deployment.md).

## What each command does

| Command | Role |
|---------|------|
| `check_environment.R` | Checks software, paths, input identity, scheduler, and (with `--full`) deployment readiness |
| `distributed_run.R` | Claims the next pending cell type from GitHub, submits offline `batch_run` via Slurm, updates registry status, continues |
| `batch_run.R` | Builds and runs the targets pipeline for one (or more) explicit `--cell-type` values |

Campaign seeding and GitHub registry setup are **maintainer / one-time deployment** steps, not routine startup. Concurrent coordinators on one host should set distinct `POSTERIOR_HCA_SITE` labels.

## Outputs and monitoring

- Scientific stores: `<output.root>/<version_prefix>_<cell>/_targets`
- Registry tasks: `campaigns/<campaign>/tasks.csv` in the private registry repo
- Coordinator logs: `<registry.output_root>/coordinator_logs/`

## Limitations

- Phoenix is the validated reference site. Pawsey/Gadi templates are unvalidated; PBS is unsupported.
- End-to-end registry → Slurm → scientific `batch_run` completion has **not** been production-validated after this interface simplification; treat first campaigns as supervised.
- Historical pilots, dummy orchestration scripts, and phase reports remain in the repository for reference but are not part of the production startup path.

## Model (locked in `dynamic_tar_script.R`)

```r
~ 1 + assay_groups_altered + (1 | dataset_id_altered) + tissue_groups +
  age_decade:tissue_groups + sex:tissue_groups +
  age_decade:sex:tissue_groups + ethnicity_groups:tissue_groups
```

ZINB; priors scale 1.4, df 3; 2 chains, 400 warmup, 500 sampling. Five downstream inference targets.
