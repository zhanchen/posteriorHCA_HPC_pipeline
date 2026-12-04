# Portable HPC deployment (posteriorHCA)

Phoenix is the validated reference site. Other HPCs follow the same steps with
site-specific paths discovered locally — never invent module names, accounts, or mounts.

## Artefacts

| Artefact | Location |
|----------|----------|
| Pipeline repository | this repo (`posteriorHCA_HPC_pipeline`) |
| Private task registry | `git@github.com:zhanchen/posteriorHCA_registry.git` (`config/registry.yml`) |
| Software pins | `docs/environment/package_versions.csv`, `docs/environment/requirements.md` |
| Canonical input identity | `config/input_dataset.yml` |
| Site template | `config/phoenix.yml` (reference) / `config/pawsey.yml` (placeholders) |

## Architecture

```text
Login / workflow node (GitHub)          Slurm compute (offline)
──────────────────────────────          ───────────────────────
check_environment.R --full              activate site env
distributed_run.R                       scientific_compute.slurm → batch_run.R
  claim → sbatch → monitor → sync       no GitHub access
```

Control plane claims cell types and updates GitHub. Compute jobs run offline
against the local targets store. Gene-level progress stays in `_targets`
(no gene-level registry).

## Deployment steps

1. **Discover the site** — scheduler, account, partitions, shared mounts, software provisioning.
2. **Provision the environment** — satisfy `docs/environment/requirements.md`. On Phoenix: `bash scripts/env/setup_R46_phoenix.sh` then `source scripts/env/activate_R46_phoenix.sh`.
3. **Create site YAML + activation** — copy `config/phoenix.yml` or `config/pawsey.yml`; fill paths, `registry.*`, `slurm.script_lines`, `verification.*`. Activation must make ordinary `Rscript` and `Rscript --vanilla` equivalent for library paths.
4. **Obtain the canonical input** — same H5AD as `config/input_dataset.yml`; verify MD5 on a compute/data-transfer node.
5. **Configure GitHub auth (control plane only)** — non-interactive SSH to `git@github.com` with registry write access. See `scripts/env/github_auth.md`. Compute nodes must not require GitHub.
6. **Verify**
   ```bash
   source <site-activation>
   Rscript scripts/check_environment.R --config config/<site>.yml
   Rscript scripts/check_environment.R --config config/<site>.yml --full
   ```
7. **Run**
   ```bash
   Rscript distributed_run.R --config config/<site>.yml
   # or
   Rscript batch_run.R --config config/<site>.yml --cell-type plasma
   ```

Campaign seeding and registry reset are maintainer operations. Concurrent
coordinators on one host need distinct `POSTERIOR_HCA_SITE` labels.
`distributed_run.R` requires a matching PASS verification artefact from `--full`.

## Limitations

- Phoenix is validated; Pawsey/Gadi templates are unvalidated; PBS is unsupported.
- End-to-end scientific registry → Slurm → `batch_run` has not been production-validated after the production-interface simplification; supervise first campaigns.

## Agent prompt

For an unfamiliar HPC, use `docs/prompts/deploy_unfamiliar_hpc.md`.
