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

# 2a) Registry-driven run (control plane with GitHub access)
Rscript distributed_run.R --config config/phoenix.yml

# 2b) Or standalone single cell type (compute node)
Rscript batch_run.R --config config/phoenix.yml --cell-type plasma
```

Configuration comes from YAML: `config/phoenix.yml` (site paths / scheduler),
`config/registry.yml` (GitHub registry; default queue `production`), and
`config/input_dataset.yml` (canonical input identity). Use
`POSTERIOR_HCA_QUEUE=testing` or `--queue testing` for the testing queue.
Concurrent coordinators on one host need distinct `POSTERIOR_HCA_SITE` labels.

New HPC deployment: [docs/deployment.md](docs/deployment.md).

## What each command does

| Command | Role |
|---------|------|
| `check_environment.R` | Checks software, paths, input identity, scheduler, and registry access |
| `distributed_run.R` | Claims the next pending cell type (lowest attempt), submits offline `batch_run` via Slurm, updates `tasks.csv` + `log.csv`, continues |
| `batch_run.R` | Builds and runs the targets pipeline for explicit `--cell-type` values |

## Outputs

- Scientific stores: `<output.root>/<version_prefix>_<cell>/_targets`
- Registry: `production/` or `testing/` (`tasks.csv`, `log.csv`) in the private registry repo
- Coordinator state / Slurm logs: `<registry.state_root>/`

## Limitations

- Phoenix is the validated reference site. Pawsey/Gadi templates are unvalidated; PBS is unsupported.
- End-to-end registry → Slurm → scientific `batch_run` has not been production-validated after the queue-schema cutover; supervise the first run.
- Failed tasks return to `pending` until the third failed attempt, then remain `failed`.

## Model (locked in `dynamic_tar_script.R`)

```r
~ 1 + assay_groups_altered + (1 | dataset_id_altered) + tissue_groups +
  age_decade:tissue_groups + sex:tissue_groups +
  age_decade:sex:tissue_groups + ethnicity_groups:tissue_groups
```

ZINB; priors scale 1.4, df 3; 2 chains, 400 warmup, 500 sampling. Five downstream inference targets.
