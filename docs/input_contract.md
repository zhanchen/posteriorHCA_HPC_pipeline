# Input dataset contract (Phase 2A)

Intended Phoenix path (configured in `config/phoenix.yml`):

`/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/HCA_2024_2025/hca2024_2025_pseudobulk_se_v2.h5ad`

Final dimensions, checksum, sample coverage and metadata validation are owned by a separate agent and are **required before runtime testing**. This phase does not re-audit or modify the H5AD.

## Required assays

| Assay / layer | Requirement |
|---------------|-------------|
| `counts` (or AnnData `X` mapping to counts) | Non-negative count-like values; gene × pseudobulk sample |
| Other layers | Not required by this pipeline |

Reads use `zellkonverter` → `SummarizedExperiment` / `HDF5Array`. Do not realise the full matrix on login nodes.

## Gene identifiers

| Field | Requirement |
|-------|-------------|
| `rownames` / `var` index | Stable gene IDs (Ensembl `ENSG…` preferred, matching Phase 1 audit) |
| Unavailable genes | Genes absent from a cell-type subset simply do not appear in that cell-type `feature_df`; no imputation |
| Failed per-gene fits | Handled by targets `error` policy (`continue` / downstream `null`); do not invent counts |

## Sample and donor identifiers

| Column (or equivalent after `edit_covariates`) | Role |
|------------------------------------------------|------|
| `sample_id` / `pseudobulk_sample_id` | Unique pseudobulk column identity |
| `donor_id` | Donor (used in covariate editing / confounding checks as present) |
| `dataset_id` → `dataset_id_altered` | Study/dataset grouping for `(1 \| dataset_id_altered)` |

## Cell-type annotations

| Column | Requirement |
|--------|-------------|
| `cell_type_unified_ensemble` (or pipeline-equivalent) | Must cover all **34** published gene-expression cell types in `config/cell_type_manifest.csv` with `include_in_v2=TRUE` |
| Scope | Do not auto-add extra types; do not drop published immune/non-immune/aggregate models |

## Modelling covariates (post–`edit_covariates`)

| Variable | Role in Phase 2A abundance model |
|----------|----------------------------------|
| `assay_groups_altered` | Global fixed effect |
| `dataset_id_altered` | Random intercept |
| `tissue_groups` | Fixed effect (replaces tissue RE) |
| `age_decade` | Only via interactions with tissue (and sex×tissue) |
| `sex` | Only via interactions with tissue (and age×tissue) |
| `ethnicity_groups` | Only via `ethnicity_groups:tissue_groups` |
| `offset` | Built as `log(1/multiplier)` after TMMwsp (legacy convention; configurable) |
| `disease_groups` / `disease_groups_altered` | **Not** in abundance formula; may still appear in preprocessing / confounder resolution |

Reference levels (current preprocessing): ethnicity `European`; assay `10x Genomics 3`; disease `Normal` (metadata only); `age_decade` `"5"`.

## Missing values

| Case | Expected handling |
|------|-------------------|
| Missing sex `"unknown"` | Filtered out in `pseudobulk_sample` |
| Missing ethnicity | Mapped to `"Other/Unknown"` |
| Missing age_bin / incomplete age | Filtered where preprocessing requires finite age |
| NA counts in a gene×sample | Warning in `estimates_chunk`; `estimate_gene` will error if NAs remain — gene fit fails rather than silent imputation |
| Missing factor combinations within a tissue | May yield non-estimable / aliased coefficients; see design diagnostics — do not auto-merge tissues |

## Campaign isolation

Any change to input file identity or model specification requires a **new** output campaign directory and targets store (e.g. `NEW_CELL_TYPE_V2B`). Never overwrite historical `Nectar/V1` or prior `NEW_CELL_TYPE*` stores. `tar_cue(mode = "never")` remains intentional within a campaign.
