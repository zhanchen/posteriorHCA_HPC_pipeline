# Phase 2H — Final Crew Configuration Simplification

**Date:** 2026-12-04  
**Baseline:** `8f7c29a61b0cc0bab5d369665e97c2e17fabdf6a` (Phase 2G)  
**Original production comparison:** `27f34fc`  
**Scope:** Crew controller configuration only. Static validation. Not pushed.

---

## 1. Final crew controller code

Defined once inside `tar_option_set()` in `dynamic_tar_script.R` (approx. lines 88–171). Production defaults are the `%||%` right-hand sides. Optional YAML overrides arrive as a single `resources` list.

```r
controller = if (isTRUE(USE_CREW)) {
  crew_controller_group(

    crew_controller_slurm(
      name = "elastic_mini",
      workers = resources$elastic_mini$workers %||% 500L,
      host = crew_host,
      tasks_max = 200,
      seconds_idle = 600,
      seconds_interval = 10,
      crashes_max = 7,
      options_cluster = crew_options_slurm(
        script_lines = slurm_lines,
        memory_gigabytes_required =
          resources$elastic_mini$memory_gigabytes_required %||%
          c(20, 40, 80, 160),
        cpus_per_task =
          resources$elastic_mini$cpus_per_task %||% 1L,
        time_minutes =
          resources$elastic_mini$time_minutes %||%
          c(240, 240, 240, 240, 1440, 1440),
        verbose = TRUE
      )
    ),

    crew_controller_slurm(
      name = "elastic_multi_cores",
      workers = resources$elastic_multi_cores$workers %||% 256L,
      host = crew_host,
      tasks_max = 25,
      seconds_idle = 300,
      seconds_interval = 10,
      crashes_max = 7,
      options_cluster = crew_options_slurm(
        script_lines = slurm_lines,
        memory_gigabytes_required =
          resources$elastic_multi_cores$memory_gigabytes_required %||%
          c(20, 40, 80, 160),
        cpus_per_task =
          resources$elastic_multi_cores$cpus_per_task %||% 8L,
        time_minutes =
          resources$elastic_multi_cores$time_minutes %||%
          c(240, 240, 240, 240, 1440, 1440),
        verbose = TRUE
      )
    ),

    crew_controller_slurm(
      name = "elastic_big_mem",
      workers = resources$elastic_big_mem$workers %||% 4L,
      host = crew_host,
      tasks_max = 5,
      seconds_idle = 30,
      seconds_interval = 10,
      crashes_max = 5,
      options_cluster = crew_options_slurm(
        script_lines = slurm_lines,
        memory_gigabytes_required =
          resources$elastic_big_mem$memory_gigabytes_required %||%
          c(80, 160),
        cpus_per_task =
          resources$elastic_big_mem$cpus_per_task %||% 2L,
        time_minutes =
          resources$elastic_big_mem$time_minutes %||%
          c(240, 240, 240, 240, 1440, 1440),
        verbose = TRUE
      )
    )

  )
} else NULL
```

Supporting bindings in the generated script:

- `` `%||%` `` defined in-script  
- `slurm_lines <- SLURM_LINES`  
- `resources <- RESOURCES` (YAML `controllers:` or empty list)  
- `crew_host` resolved on the master when `USE_CREW` is TRUE  

---

## 2. Final production and pilot YAML

### Production `config/phoenix.yml`

No `controllers:` section. Paths, complete `slurm.script_lines`, targets/watchdog only.

```yaml
slurm:
  script_lines: |
    #SBATCH -A saigencir003
    #SBATCH --export=ALL
    source …/activate_R46_phoenix.sh
    export R_MAKEVARS_USER=/dev/null
    export R_PROFILE_USER=/dev/null
```

Production does **not** pin `-p icelake` (documented as a runtime validation item). Active pilot retains `-p icelake`.

### Pawsey `config/pawsey.yml`

Template placeholders for paths/`script_lines` only. No duplicated controller defaults. Host selection returns `NULL` (crew package default).

### Active pilot `config/phoenix_pilot_2d.yml`

Differences only (CPU matches production → omitted):

```yaml
controllers:
  elastic_mini:
    workers: 4
    memory_gigabytes_required: [20, 40]
    time_minutes: [120, 240]
  elastic_multi_cores:
    workers: 4
    memory_gigabytes_required: [20, 40]
    time_minutes: [240, 480]
  elastic_big_mem:
    workers: 2
    memory_gigabytes_required: [80]
    time_minutes: [240, 480]
```

Historical Phase 2C pilots retain intentional `cpus_per_task: 2` on `elastic_multi_cores`.

---

## 3. Host selection

**File:** `functions/crew_listen_host.R` → `resolve_crew_listen_host(site)`.

**Historical justification (Phase 2C):** default `nanonext::ip_addr()[1]` selected link-local `169.254.*`; Slurm workers could not connect. Selecting InfiniBand / Phoenix `10.34.*` fixed dial connectivity.

| Site | Behaviour |
|------|-----------|
| Phoenix | Prefer `^ib*` NIC, else `10.34.41.*` / `10.34.33.*` / `10.34.*` |
| Pawsey / other | `NULL` → crew default |
| Any | `POSTERIOR_HCA_CREW_HOST` override |

Resolved when generated `_targets.R` is evaluated with crew enabled (master node), not baked in during config load on a different machine. Removed from `load_pipeline_config.R`.

---

## 4. Before / after parameter flow

**Before (Phase 2G):**

```text
YAML controllers (full duplicate defaults)
  → .ctrl_mini / .ctrl_multi / .ctrl_big
  → CTRL_* via substitute()
  → workers_mini / mem_mini / cpus_* / time_*
  → crew_controller_slurm(...)
+ crew_listen_host() at config-generation time → CREW_HOST constant
```

**After (Phase 2H):**

```text
YAML paths + script_lines + optional controllers overrides
  → RESOURCES (one list) + SITE + SLURM_LINES via substitute()
  → resources$… %||% defaults inline in each controller
  → crew_host resolved on master via resolve_crew_listen_host(site)
```

---

## 5. Effective controller resources (unchanged)

| Controller | Setting | Phoenix production before | After | Pilot 2D before | After |
|------------|---------|---------------------------|-------|-----------------|-------|
| elastic_mini | workers | 500 | 500 | 4 | 4 |
| | cpus | 1 | 1 | 1 | 1 (R default) |
| | memory GB | 20,40,80,160 | same | 20,40 | 20,40 |
| | time min | 240×4,1440×2 | same | 120,240 | 120,240 |
| | tasks_max / idle / crashes | 200 / 600 / 7 | same | same | same |
| elastic_multi_cores | workers | 256 | 256 | 4 | 4 |
| | cpus | 8 | 8 | 8 | 8 (R default) |
| | memory GB | 20,40,80,160 | same | 20,40 | 20,40 |
| | time min | 240×4,1440×2 | same | 240,480 | 240,480 |
| | tasks_max / idle / crashes | 25 / 300 / 7 | same | same | same |
| elastic_big_mem | workers | 4 | 4 | 2 | 2 |
| | cpus | 2 | 2 | 2 | 2 (R default) |
| | memory GB | 80,160 | same | 80 | 80 |
| | time min | 240×4,1440×2 | same | 240,480 | 240,480 |
| | tasks_max / idle / crashes | 5 / 30 / 5 | same | same | same |

Architecture change only; effective allocations preserved.

---

## 6. Removed variables / functions / duplicated fields

| Removed | Replacement |
|---------|-------------|
| `.ctrl_mini` / `.ctrl_multi` / `.ctrl_big` | single `resources` list |
| `CTRL_MINI` / `CTRL_MULTI` / `CTRL_BIG` | `RESOURCES` |
| `workers_*`, `mem_*`, `cpus_*`, `time_*` | inline `resources$… %||%` |
| Mandatory YAML controllers for all three | optional overrides |
| Loader requirement that each controller define `workers` | absent → R default |
| `crew_listen_host()` in loader | `resolve_crew_listen_host()` in `functions/crew_listen_host.R` |
| Duplicated production controller blocks in `phoenix.yml` / `pawsey.yml` | omitted |
| Pilot YAML `cpus_per_task` when equal to production | omitted (2D) |

Pilot safety: absent `elastic_multi_cores.workers` **fails** pilot validation (cannot silently use production 256).

---

## 7. Static validation and remaining runtime limits

**Performed**

- R `parse()` of active scripts — OK  
- `tests/test_phase01.R` — passed  
- Production YAML loads with empty controllers — OK  
- Pilot validation: explicit ≤4 workers required — OK  
- Isolated preflight prod + pilot (`NEW_CELL_TYPE_V2A_PHASE2H_STATIC`) — graph 10/14; three `crew_controller_slurm`; no `CTRL_*` / `workers_mini`  
- Constructed three controllers without launching workers; Phoenix host resolved (`10.34.41.2` on this node); Pawsey host `NULL`  

**Not claimed / remaining**

- Nested crew worker connectivity on authorised pilot  
- Production Slurm partition behaviour without `-p icelake`  
- Actual worker count / CPU utilisation under Slurm  
- No model fitting, store writes, or push  

Scientific targets (`pseudobulk_sample` through five downstream analyses) were not modified.

---

## 8. Git diff summary (vs `8f7c29a`, uncommitted)

```text
README.md, docs/environment/phoenix.md
config/phoenix.yml, pawsey.yml, phoenix_pilot*.yml
dynamic_tar_script.R
functions/load_pipeline_config.R
functions/crew_listen_host.R   (new)
reports/phase_02h_crew_configuration_simplification.md
```

Approx. net: fewer lines in config/loader; controller readability improved by deleting forwarding layers.

**Stop.** Awaiting human approval before pilot or push.
