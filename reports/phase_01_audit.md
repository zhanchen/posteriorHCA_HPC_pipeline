# Phase 1 audit — posteriorHCA HPC pipeline baseline

Date: 2026-12-01  
Repository: local checkout of `https://github.com/zhanchen/posteriorHCA_HPC_pipeline`  
Working tree: `/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS` (GPFS via `/scratchdata1/...`)

## 1. Existing architecture and Git baseline

| Item | Value |
|------|-------|
| Branch | `main` (tracks `origin/main`) |
| HEAD | `27f34fc` — *Initial commit: posteriorHCA HPC targets pipeline scripts.* |
| Uncommitted (preserved) | `functions/edit_covariates.R` — expanded tissue / ethnicity / assay harmonisation for HCA 2025 labels; **not discarded** |
| Scope of Phase 1 edits | Config YAML, CLI `batch_run.R`, portable `dynamic_tar_script.R`, helper loaders, audit/manifest/env scripts, README, this report |

### Pipeline structure (unchanged scientifically)

```text
batch_run.R
  └─ per cell type: V{n}_{make.names(ct)}/
       └─ source(dynamic_tar_script.R) → _targets.R
            └─ tar_make_with_crew_watchdog()
                 targets:
                   pseudobulk_sample          (crew: elastic_big_mem)
                   pseudobulk_sample_id       (deployment = main)
                   feature_df                 (deployment = main)
                   estimates_chunk            (crew: elastic_multi_cores; ZINB brms)
                   hypothesis_age_monotonic_and_adjust_tissue  (elastic_mini)
                   hypothesis_sex_differ_at_decades            (elastic_mini)
                   adjust_age                                  (elastic_mini)
```

**Preserved:** abundance/dispersion formulas, ZINB family, priors/inits (v0-style), hypothesis helpers, `remove_unwanted_effect`, crew controller **names**, watchdog restart behaviour.

### Hard-coded paths removed / externalised

| Former hard-code | Now |
|------------------|-----|
| Phoenix H5AD under `Mangiola_ImmuneAtlas/zenodo/pseudobulk_se.h5ad` | `config/*.yml` → `input.h5ad` |
| Absolute `TAR_SCRIPTS/functions/*.R` sources | Resolved from `pipeline_root` |
| `#SBATCH -A saigencir003` | `slurm.account` (+ optional partition) |
| `NEW_CELL_TYPE` output root | `output.root` = `.../NEW_CELL_TYPE_V2` |

### Portability issues identified

1. Login node `crew`/`nanonext` requires newer GLIBC than `p2-log-2` provides → production master should run on compute/workflow-capable nodes.
2. Slurm controller was unreachable from this session (`squeue` connect failure) — scheduler checks are environment-dependent.
3. Watchdog counts **user-wide** `crew-worker` jobs (concurrency hazard for multiple campaigns).
4. `deployment = "main"` for `feature_df` builds the full gene grouping on the master process — may exceed login/workflow memory/CPU policy.
5. Pawsey values are placeholders only; **no Setonix runtime test** in Phase 1.

## 2. Input dataset audit

Primary file (unchanged; not modified):

`/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/HCA_2024_2025/hca2024_2025_pseudobulk_se.h5ad`

| Check | Result |
|-------|--------|
| Exists | Yes |
| Size | 13,744,124,277 bytes (**13.74 GB**) — matches merge report |
| SHA256 | **Not computed on login node** — use `sbatch scripts/audit_input_h5ad.slurm` |
| Dimensions | 14,063 genes × 303,136 pseudobulk profiles |
| Assays via zellkonverter | `counts` (from `X`); **`/layers` empty** |
| `X` dtype | FLOAT (values look integer-valued in a tiny DelayedArray slice) |
| Gene IDs | All `ENSG…`; no `_X` suffix |
| Atlases | `hca_2024/0.5.0` 218,293; `hca_2025/0.2.0` 84,843 |
| sample_id overlap 2024↔2025 | **0** |
| dataset_id+donor_id overlap | **0** |
| `cell_type_unified_ensemble` | 62 labels; all 34 published types present |
| L3 / immune_tree leaves | 29/29 leaves present in data |

### Missingness (model covariates)

| Column | n missing |
|--------|-----------|
| tissue / assay / disease / self_reported_ethnicity | 82 each |
| age_days | 8,285 |
| sex / sample_id / donor_id / dataset_id / cell_type | 0 |

### Scientific decisions required (not silently fixed)

1. **No `gene_presence` layer.** Merge kept the gene intersection only, so cross-atlas gene absence is already dropped; within-atlas missing-vs-zero **cannot** be distinguished. Pipeline historically referenced `assay("gene_presence")` (commented) and still sees occasional NA counts.
2. **`is_immune` vs label semantics:** `immune` flagged FALSE (n=8684); `non immune` flagged TRUE (n=2503); `Unknown` flagged TRUE (n=4353). Review encoding / QC rules.
3. **FLOAT counts:** confirm integer casts in `estimates_chunk` remain acceptable.
4. A newer `hca2024_2025_pseudobulk_se_v2.h5ad` (~10 GB, 2026-12-01) exists beside v1; Phase 1 config points at the **user-specified v1** path. Decide which becomes the modelling input before production.

### Covariate harmonisation vs immuneBodyMap

- Manuscript `immuneHealthyBodyMap/.../edit_covariates.R` (530 lines) is the older portable copy.
- Local uncommitted `functions/edit_covariates.R` (576 lines) adds HCA 2025 tissue terms, ethnicity aliases (`Hispanic or Latin`, `Indian`, multi-ancestry `||` strings), assay aliases (`10x multiome`, `CEL-seq`, …), and NA→`"unknown"` ethnicity handling.
- Retain the local expanded map for the merged atlas; do not replace with the manuscript copy.

Audit artefacts: `reports/audit_scratch/`.

## 3. Cell-type manifest

Sources cross-referenced:

1. **Nectar catalog** — live download 2026-12-01 from object store (`reports/catalog_snapshots/nectar_*_live_2026-12-01.csv`); 34 published gene-expression models. (`posteriorHCA` R package not installed in `R_env`; catalog retrieved via the same public object-store URLs used by `get_nectar_catalog()`.)
2. **Historical HPC** — `batch_run.R` comment lists + `NEW_CELL_TYPE_ops/status/*.csv` + `Nectar/V1/` directories.
3. **New H5AD** — `cell_type_unified_ensemble` coverage table.

Manifest: `config/cell_type_manifest.csv` (62 rows).

| Metric | Count |
|--------|-------|
| Previously published (`include_in_v2=TRUE`) | **34** |
| Published missing from new data | **0** |
| Extra eligible L3 immune leaves not auto-included | 2 (`erythrocyte`, `non immune`) |

Naming: `cd4 th1/th17 em` ↔ `cd4.th1.th17.em` verified 1:1. Selection accepts either form.

`cytotoxic` remains `include_in_v2=TRUE` because it is published, despite later batch comments marking it “drop” — flagged in `notes` for scientific review.

## 4. Code modifications and rationale

| Change | Rationale |
|--------|-----------|
| `config/phoenix.yml`, `config/pawsey.yml` | Externalise HPC paths/resources; Pawsey as documented placeholders |
| `functions/load_pipeline_config.R` | YAML load, path/helper resolution, controller defaults |
| `functions/select_cell_types.R` | CLI parsing + manifest / `make.names` resolution |
| `batch_run.R` | `--config`, `--cell-type`, `--from-manifest`, `--dry-run`, `--preflight`; V2 root guard; watchdog preserved |
| `dynamic_tar_script.R` | Inject config paths/controllers/cue; conditional `library(crew)`; **model code untouched** |
| `functions/get_brms_tar.R` | Default base → `NEW_CELL_TYPE_V2` / env override |
| `scripts/audit_input_h5ad.R(.slurm)` | Reproducible input audit; expensive work off login node |
| `scripts/build_cell_type_manifest.R` | Manifest builder from three sources |
| `scripts/check_environment.R` | R/CmdStan/Slurm/fs/GitHub/brmDE inventory |
| README + this report | Operator documentation |

### Before → after (execution)

**Before:** edit `cell_type_list` in `batch_run.R`; hard-coded Phoenix paths; write under `NEW_CELL_TYPE/V1_*`.

**After:**

```bash
Rscript batch_run.R --config config/phoenix.yml --cell-type plasma
```

writes `NEW_CELL_TYPE_V2/V2_plasma/_targets` using merged H5AD. Same scientific targets graph.

### Stale-fit protection

- New output root + `V2_` prefix + independent `_targets` stores.
- Driver refuses legacy bare `NEW_CELL_TYPE` root.
- `tar_cue(mode="never")` retained for resume-within-store behaviour; **isolation from V1 is by path**, not by flipping cue to `thorough`.

## 5. HPC execution / network

| Topic | Finding |
|-------|---------|
| Control vs compute | Coordinator may sit on Phoenix login/workflow session; Pawsey should prefer workflow nodes. Workers offline. |
| GitHub from this host | Reachable (`https://github.com` OK) |
| `deployment=main` | `pseudobulk_sample_id`, `feature_df` — review against login/workflow limits |
| Watchdog | User-wide `crew-worker` grep; for concurrent pipelines, filter by job name / account / store path (future change; behaviour preserved now) |
| Unresolved policy | Long-running master + large DelayedArray preprocessing on login/workflow nodes — confirm with HPC docs before production |

## 6. brmDE readiness (no integration)

| Item | Detail |
|------|--------|
| Installed (scratch libs) | `brmDE` 0.1.0 |
| Source tree | `/home/a1237163/lab/chen/brmDE` **0.1.3** |
| Depends | **R ≥ 4.6.0**, `tidytargets ≥ 0.0.13` — current Phoenix `use_R_env` is **R 4.5.3** → Phase 2 blocker |
| API present | `estimate_gene`, `hypothesis_gene`, `adjust_gene`, `estimate_dispersion_prior` |

### Mapping to current pipeline (future)

| Current | Candidate brmDE |
|---------|-----------------|
| `estimates_chunk` / `brm(...)` | `estimate_gene()` |
| `fit_to_age_monotonic_changes` / sex hyp / tissue hyp | `hypothesis_gene()` (+ scope helpers) |
| `remove_unwanted_effect` | `adjust_gene()` |
| (none / external) | `estimate_dispersion_prior()` |

### Statistical differences to review in Phase 2 (do not silent-correct now)

1. **Offset:** pipeline uses `offset = log(1/multiplier)`; brmDE docs require TMM `log(effective_library_size)` and warn against the reciprocal-multiplier form.
2. **MCMC:** pipeline `warmup=400`, `iter=600` (200 post-warmup draws/chain); brmDE defaults 300 warmup + 500 sampling.
3. **Coefficient prior scale:** pipeline `student_t(..., 5)` on `b`; brmDE default `coefficient_prior_scale = 0.7` (~1 log2 FC) — affects Bayes factors if used.
4. **Dispersion:** pipeline models free `shape ~ …` without external edgeR prior; brmDE can attach `estimate_dispersion_prior()` offsets.
5. **Hypothesis API:** brmDE emphasises directional ROPE/`pH0` vocabulary vs current `brms::hypothesis` tables.
6. **Return objects:** keep current target names/structures for posteriorHCA downstream until a migration plan exists.

## 7. Validation results

| Test | Status |
|------|--------|
| Parse modified R scripts | Pass |
| Config load (`phoenix.yml`) | Pass |
| Cell-type selection / `make.names` (`cd4 th1/th17 em`) | Pass |
| Path resolution + V2 isolation vs Nectar/V1 & NEW_CELL_TYPE | Pass |
| Manifest 34 published / 0 missing in data | Pass |
| H5AD metadata audit (no full matrix / no SHA256 on login) | Pass |
| Preflight writes `_targets.R` for plasma & `cd4 th1/th17 em` | Pass |
| `tar_network()` on login node | **Fail** — `nanonext.so` needs `GLIBC_2.32` (document; use compute node) |
| Parsed target names from generated script | `pseudobulk_sample`, `pseudobulk_sample_id`, `feature_df`, `estimates_chunk`, `hypothesis_age_monotonic_and_adjust_tissue`, `hypothesis_sex_differ_at_decades`, `adjust_age` |
| Full transcriptome fit | **Not run** (per Phase 1 scope) |
| Pawsey runtime | **Not tested** — template only |

## 8. Recommended next steps (Phase 2)

1. Resolve input version (v1 vs emerging v2 H5AD) and `gene_presence` / `is_immune` scientific questions.
2. Upgrade R env to satisfy `brmDE` (≥4.6) **or** pin a compatible brmDE build; install on compute images with matching GLIBC for `crew`/`nanonext`.
3. Prototype one-gene parity: current `brm` fit vs `estimate_gene` with **identical** priors/MCMC/offset before swapping `estimates_chunk`.
4. Decide offset convention project-wide (multiplier vs effective library size) with statistical sign-off.
5. Scope GitHub task registry for cross-HPC cell-type claims (uses `--cell-type` interface from Phase 1).
6. Harden watchdog for per-pipeline job filters before concurrent Phoenix+Pawsey runs.
7. Fill Pawsey placeholders and run preflight on a Setonix workflow node.

---

Phase 1 stops here. No production batch sampling, no Git push, no Nectar publish, no brmDE production integration.
