# Portable HPC deployment (posteriorHCA)

Phoenix is the validated reference site. Other HPCs follow the same steps with
site-specific paths discovered locally — never invent module names, accounts, or mounts.

## Artefacts

| Artefact | Location |
|----------|----------|
| Pipeline repository | this repo (`posteriorHCA_HPC_pipeline`) |
| Private task registry | `git@github.com:zhanchen/posteriorHCA_registry.git` (`production/` / `testing/`) |
| Software pins | `docs/environment/package_versions.csv`, `docs/environment/requirements.md` |
| Canonical input identity | `config/input_dataset.yml` |
| Site template | `config/phoenix.yml` (reference) / `config/pawsey.yml` (placeholders) |

## Architecture

```text
Login / workflow node (GitHub)          Slurm compute (offline)
──────────────────────────────          ───────────────────────
check_environment.R                     activate site env
distributed_run.R                       scientific_compute.slurm → batch_run.R
  claim → sbatch → monitor → sync       no GitHub access
```

Registry queues: `production/` (default) and `testing/`, each with `tasks.csv`
and `log.csv`. Job IDs stay local to the coordinator.

## Deployment steps

1. Discover scheduler, account, partitions, shared mounts, and software provisioning.
2. Provision the environment (`docs/environment/requirements.md`). Phoenix: `bash scripts/env/setup_R46_phoenix.sh` then `source scripts/env/activate_R46_phoenix.sh`.
3. Create site YAML from `config/phoenix.yml` / `config/pawsey.yml` (paths, `registry.*`, `slurm.account`, `slurm.script_lines`).
4. Obtain the canonical H5AD from `config/input_dataset.yml` and verify MD5.
5. Configure GitHub SSH for the control plane only (`scripts/env/github_auth.md`).
6. Verify and run:
   ```bash
   source <site-activation>
   Rscript scripts/check_environment.R --config config/<site>.yml
   Rscript distributed_run.R --config config/<site>.yml
   ```

## Limitations

- Phoenix is validated; Pawsey/Gadi are unvalidated; PBS is unsupported.
- Supervise the first scientific campaign after the queue-schema cutover.
