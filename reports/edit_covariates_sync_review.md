# Review: `edit_covariates()` synchronisation with composition pipeline

**Date:** 2026-05-03  
**Target repo:** `posteriorHCA_HPC_pipeline` @ `d79bdfb6b98eccd8dbc27830a28f49813dc960cb` (working tree; not pushed)  
**Updated file:** `functions/edit_covariates.R`  
**Upstream source of truth:** [MangiolaLaboratory/immuneBodyMap](https://github.com/MangiolaLaboratory/immuneBodyMap)  
`vignettes/R/composition_sccomp_pipeline.R` @ **`bf27f3c78195881c9a920f2b9899d6a06bef3a92`**

## Upstream revision check

GitHub history for `vignettes/R/composition_sccomp_pipeline.R` was queried before editing. The newest commit that touches this file is **`bf27f3c`** (“add back sccomp tidytargets pipeline”, 2026-11-01). No newer upstream revision of `edit_covariates()` was available; synchronisation used that commit.

## Scope

Biological covariate mapping only (tissue, ethnicity, assay, disease, age bins, sex). No model-formula, deduplication, healthy-only filter, gene mapping, brmDE, targets/crew, H5AD, or Slurm changes. Disease CSV resource left unchanged.

## Before → after effective mapping comparison

Effective tables include base `tribble` rows plus subsequent `bind_rows()` / `anti_join()` / tissue `unique(c(...))` extensions (and disease further-CSV remaps using the local resource).

| Covariate | Before (missing / conflict / HPC-only) | After |
|---|---|---|
| Tissue | 0 / 0 / 0 (405 keys each) | 0 / 0 / 0 |
| Ethnicity | **5 missing / 1 conflict** / 0 | **0 / 0 / 0** (46 keys) |
| Assay | **9 missing / 0 conflict** / 0 | **0 / 0 / 0** (37 keys) |
| Disease | 0 / 0 / 0 (255 keys each) | 0 / 0 / 0 |

### Ethnicity — resolved discrepancies

| Raw annotation | Before (HPC) | After / composition |
|---|---|---|
| Australian | *(missing)* | Other/Unknown |
| Canadian | *(missing)* | Other/Unknown |
| Southeast Asian | *(missing)* | East Asian |
| Brazilian | *(missing)* | Hispanic/Latin American |
| Hispanic or Latin \|\| Native American | *(missing)* | Hispanic/Latin American |
| Thai | Other/Unknown (**conflict**) | East Asian |

Implementation now mirrors composition: base tribble + `bind_rows()` extensions + `distinct(self_reported_ethnicity, .keep_all = TRUE)`.

### Assay — resolved discrepancies

| Raw annotation | Before (HPC) | After / composition |
|---|---|---|
| mCT-seq | *(missing)* | Other Technologies |
| SORT-seq | *(missing)* | Plate based Technologies |
| Parse Evercode Whole Transcriptome v2 | *(missing)* | Other Technologies |
| particle-templated instant partition sequencing | *(missing)* | Drop based Technologies |
| Asteria scRNA-seq kit | *(missing)* | Other Technologies |
| HIVE CLX Single-Cell RNAseq Solution | *(missing)* | Microwell Technologies |
| 10x gene expression flex | *(missing)* | 10x Genomics 3 |
| Smart-seq | *(missing)* | Smart seq |
| sci-RNA-seq3 | *(missing)* | Other Technologies |

Implementation now mirrors composition: base tribble + `bind_rows()` extensions + `distinct(assay, .keep_all = TRUE)`.

### Tissue / disease / age bins / sex

- **Tissue:** Already aligned at Phase 2C (including HCA2025 extensions and conflict resolutions for `cerebral subcortex`, `diencephalon`, `ventral part of telencephalon`). No further mapping changes in this pass.
- **Disease:** Inline + `new_disease_data_grouped` + `anti_join` already matched composition (255 keys). No code change.
- **Age bins / decades:** Identical `case_when` cut-points to composition; unchanged.
- **Sex:** Identical `NA → "unknown"`; unchanged.

## Disease further-mapping CSV

Composition loads `box_adelaide:/minh_immune_map_disease/disease_data_grouped_further.csv` via rclone. HPC keeps offline local resolution (`DISEASE_GROUPS_FURTHER_CSV` / `config/resources/...` / ImmuneAtlas fallback).

| Path | MD5 |
|---|---|
| `config/resources/disease_data_grouped_further.csv` | `d708d8f7a60538286c44c1b0b19789e9` |
| `/hpcfs/groups/.../Mangiola_ImmuneAtlas/disease_data_grouped_further.csv` | `d708d8f7a60538286c44c1b0b19789e9` (identical) |

**Box rclone remote was not re-fetched in this task** (intentionally offline). Equivalence to the live Box object at composition runtime is therefore **not freshly verified against Box**; local HPC and ImmuneAtlas shared copies match each other. No CSV update was required for mapping-table alignment of the inline disease tribble.

## Intentionally retained gene-expression differences

| Topic | Composition | HPC (retained) |
|---|---|---|
| Age filter | Applied later in composition pipeline (`filter(age_days > 365)` outside `edit_covariates`) | Kept **inside** `edit_covariates()` |
| Age scaling | DuckDB-style centred / sd formula (`age_days_centred`, …) | `scale(age_days, center = 50*365)` |
| Ethnicity NA | Post-join: `ethnicity_groups = if_else(is.na(self_reported_ethnicity), "Other/Unknown", …)` | Pre-join: NA → `"unknown"` then join (same effective Other/Unknown) |
| Disease further CSV | rclone from Box | Local CSV discovery only |
| Output columns | Selects composition cell-level columns incl. `cell_id`, `is_immune` | Keeps pseudobulk / SummarizedExperiment-compatible columns (`as_tibble()` without that select) |
| Tissue list layout | Slimmer base list + extensions | Base list already embeds many HCA synonyms; extensions + conflict `setdiff` retained — **effective tissue map identical** |

## Verification performed

1. `parse()` on `functions/edit_covariates.R` — OK.
2. Effective tissue / ethnicity / assay / disease table comparison vs composition @ `bf27f3c` — all zero missing/conflict after sync.
3. Known ethnicity (6) and assay (9) discrepancy checklist — all pass.
4. Smoke probe: Thai→East Asian, Australian→Other/Unknown, mCT-seq / Smart-seq assays, sex NA→unknown, `age_days > 365` filter drops infant row.

Artifacts: `.tmp/mapping_compare/compare_{before,after}.rds` and companion CSVs (local scratch; not for commit unless requested).

## Deliverable status

- [x] `functions/edit_covariates.R` updated (ethnicity + assay bind_rows sync)
- [x] Disease CSV unchanged (not necessary)
- [x] Review report written
- [ ] **Stopped for human review** — no commit, no push, no Slurm / model runs
