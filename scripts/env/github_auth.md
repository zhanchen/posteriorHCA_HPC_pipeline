# GitHub authentication (Phase 3A)

## Required access

| Resource | Access | Default remote |
|----------|--------|----------------|
| Pipeline | read | `git@github.com:zhanchen/posteriorHCA_HPC_pipeline.git` |
| Registry | read + write | `git@github.com:zhanchen/posteriorHCA_registry.git` |

## Mechanism (Phoenix-validated)

Use **SSH deploy keys / user SSH keys** with `BatchMode` (non-interactive).

```bash
# From login or compute node — never paste tokens into shell history on shared nodes
ssh -o BatchMode=yes -o ConnectTimeout=15 -T git@github.com
# Expect: "Hi <user>! You've successfully authenticated..."

/usr/bin/git ls-remote git@github.com:zhanchen/posteriorHCA_HPC_pipeline.git HEAD
```

Do **not** store PATs in YAML, commits, reports, or Slurm logs.

Optional `gh` CLI auth is useful for **creating** the private registry repository once:

```bash
gh auth status
# If invalid: re-authenticate on a private session (device/web), then:
bash scripts/env/bootstrap_registry_repo.sh
```

After the registry exists, day-to-day coordinator operations use **git over SSH only**.

## Coordinator vs crew workers

- Registry URL/clone path belong on the **coordinator** job only.
- `distributed_run.R` clears `POSTERIOR_HCA_REGISTRY_URL` after reading args so child environments are less likely to inherit it.
- Gene-level crew workers must use site `activate_R46_*.sh` only — no registry remotes, no GitHub tokens.

## Verify on the execution node

Static login-node checks are insufficient. Re-run on the coordinator compute node:

```bash
source scripts/env/activate_R46_phoenix.sh
Rscript --vanilla scripts/check_environment.R \
  --config config/phoenix.yml \
  --registry-url "$POSTERIOR_HCA_REGISTRY_URL" \
  --registry-write-test
```

### Phoenix compute-node network (validated 2026-12-04)

Icelake compute nodes **cannot** reach GitHub (`github.com:22`, `ssh.github.com:443`, and HTTPS timed out).  
Login-node SSH GitHub access works. For Phase 3B Slurm coordinators on Phoenix, use a **group-FS bare Git remote** with the same FF-push claim logic, and perform GitHub registry maintenance from the login node (or a node with egress). Pawsey/Gadi agents must re-verify compute egress independently.
