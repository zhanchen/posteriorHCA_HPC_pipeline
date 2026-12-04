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

# Production
Rscript scripts/check_environment.R --config config/phoenix.yml
Rscript distributed_run.R --config config/phoenix.yml
Rscript batch_run.R --config config/phoenix.yml --cell-type plasma

# Testing (isolated registry queue + targets stores)
Rscript scripts/check_environment.R --config config/phoenix_test.yml
Rscript distributed_run.R --config config/phoenix_test.yml
Rscript batch_run.R --config config/phoenix_test.yml --cell-type plasma
```

Site YAML selects the registry queue (`registry.queue`) and all paths.
Production (`config/phoenix.yml`) and testing (`config/phoenix_test.yml`) share
the same pipeline code but never share `output.root`, `version_prefix`, or
coordinator `state_root`.

Shared settings: `config/registry.yml`, `config/input_dataset.yml`.
Deployment notes: [docs/deployment.md](docs/deployment.md).
Historical pilots and phase scripts: [archive/](archive/).

## Layout

| Path | Role |
|------|------|
| `batch_run.R` / `distributed_run.R` / `dynamic_tar_script.R` | Production entry points + targets graph |
| `scripts/check_environment.R` | Environment / connectivity checks |
| `scripts/scientific_compute.slurm` | Offline compute wrapper |
| `scripts/env/` | Activation, setup, smokes, GitHub auth notes |
| `config/` | Site YAML, registry, input identity, manifest |
| `functions/` | Pipeline and registry helpers |
| `docs/` | Deployment and environment documentation |
| `reports/` | Historical validation reports (preserved) |
| `archive/` | Superseded pilots, benchmarks, phase scripts |

## Limitations

- Phoenix is the validated reference site; Pawsey/Gadi templates are unvalidated.
- Supervise the first scientific campaign after the queue-schema cutover.
