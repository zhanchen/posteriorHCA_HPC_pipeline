# Phase 2C — Phoenix Runtime Validation and First End-to-End brmDE Pilot

**Date:** 2026-12-03  
**Pipeline:** `posteriorHCA_HPC_pipeline` (local TAR_SCRIPTS)  
**Baseline reviewed commit:** `98a934603b46547a716cb9bf04b5cb8be81f6318`

## Verdict

The bounded Phoenix plasma pilot **demonstrates end-to-end operability** for both the **1-gene** and **5-gene** campaigns: v2 H5AD → preprocessing → brmDE ZINB fits → age/sex/tissue hypotheses → `adjust_age`. Smoke tests for packages, CmdStan, local targets, and Slurm crew (with corrected InfiniBand host selection) **passed**.

**Ready for a larger controlled benchmark?** **Yes, conditionally** — for a **small multi-gene / few-cell-type** campaign with longer MCMC. Treat pilot Rhat/ESS as preliminary. **Not** ready for full-transcriptome / 34 cell-type production without longer chains, `qs`/store-format hardening, and upstream duplicate-`sample_id` remediation.

---

## Passed tests

| Test | Evidence |
|------|----------|
| Mapping sync vs composition @ `bf27f3c` | `only_comp=0`, `only_hpc=0`, `conflicts=0`; must-have tissues present |
| R ≥ 4.6 isolated env | R **4.6.2** (`R46_brmDE`) |
| brmDE 0.1.3 @ `492fc89…` | Verified in smoke / pilot workers |
| CmdStan 2.39.0 (group FS) | `SMOKE_CMDSTAN_OK` |
| Local targets graph | `SMOKE_TARGETS_LOCAL_OK` |
| Slurm crew 1-worker (icelake) | `SMOKE_CREW_SLURM_OK host=p2-cpu-42`; worker libs/CmdStan/brmDE OK |
| Worker activation | `source activate_R46_phoenix.sh` in `script_lines`; `R_PROFILE_USER=/dev/null` |
| v2 input present | `hca2024_2025_pseudobulk_se_v2.h5ad` (Ensembl IDs; no symbol rowData) |
| Plasma preprocess | **3968** profiles, **7298** genes, **2470** donors, **112** datasets, **28** tissues |
| Single-gene E2E | Job `17176240` COMPLETED; all 7 targets OK |
| Five-gene E2E | Job `17176499` COMPLETED; 5/5 fits + all downstream stages `ok` |
| Pilot guards | Explicit gene list + limit; plasma-only; independent store |

### Single-gene runtime (MZB1)

| Stage | Wall time (approx.) |
|-------|---------------------|
| `pseudobulk_sample` | 22.6 min (prior successful build reused) |
| `estimates_chunk` (2 ch × 400 warm + 200 samp) | 9.2 min |
| `hypothesis_sex_differ_at_decades` | 55 s |
| `hypothesis_age_monotonic_and_adjust_tissue` | 2.9 min |
| `adjust_age` | 10 s |
| Master job `17176240` | 18.5 min elapsed; MaxRSS ~2.0 GB (master) |

**Fit diagnostics (pilot MCMC — preliminary):** max Rhat ≈ **1.12**; n_fit_rows = 3968; status `ok`. Short chains → ESS capped warnings on some tissue Rhat summaries.

**Offset:** legacy `log(1/multiplier)`; median ≈ −3.31 (mean ≈ −3.19). No silent switch to alternate convention.

**Estimand labelling:** `adjust_age` = tissue- and demographic-structure-preserved adjusted expression (Estimand A), **not** tissue-independent ageing.

---

## Failed tests (diagnosed and fixed during Phase 2C)

| Failure | Cause | Fix |
|---------|-------|-----|
| Crew worker exit in ~4s | `R --version \| head` under `set -o pipefail` (SIGPIPE) | Activate script uses `Rscript` version print |
| Crew dial “connection refused” | `nanonext::ip_addr()[1]` = link-local `169.254.*`; IB named `ibs1` | `crew_listen_host()` prefers `^ib*` / `10.34.41.*` |
| `crew_listen_host` missing in `_targets.R` | Function called inside generated script | Inject resolved `CREW_HOST` constant |
| `edit_covariates` missing on worker | Pipe-only use + globals | Named call + `source()` inside target |
| `colData` on `tbl_df` | `dplyr::inner_join` stripped SE class | Explicit `colData` DataFrame join |
| Duplicate `sample_id` join fail | **1 duplicate in raw v2 plasma colData** (5257 rows / 5256 IDs) | Explicit keep-first QC + report |
| `sanitize_se_colnames` missing | model_spec not on worker | `source(MODEL_SPEC_ABS)` in target |
| `GENE_LIMIT` cli glue | Symbol inside string not substituted | Bind to local `gene_limit` |

---

## Five-gene completion summary

Job `17176499` — **COMPLETED** (50 min wall; pipeline ~49.5 min). Genes (all `ok`, 3968 rows each):

| Ensembl | Symbol | max Rhat (pilot) | min Bulk_ESS (pilot) |
|---------|--------|------------------|----------------------|
| ENSG00000170476 | MZB1 | 1.12 | 62 |
| ENSG00000100219 | XBP1 | 1.11 | 52 |
| ENSG00000048462 | TNFRSF17 | 1.09 | 53 |
| ENSG00000057657 | PRDM1 | 1.16 | 10 |
| ENSG00000115884 | SDC1 | 1.10 | 23 |

Downstream (all 5/5 `ok`): `hypothesis_age`, `hypothesis_tissue`, `adjust_tissue`, `hypothesis_sex`, `adjust_age`. No NULL `adjust_age` outputs.

## Unexecuted

| Item | Status |
|------|--------|
| Full prior / dispersion / CPU-threading benchmark | Deferred (Phase 3) |
| Pawsey / Gadi | Out of scope |
| Production-length MCMC convergence proof | Not claimed from pilot chains |

---

## Scientific uncertainties

- Pilot Rhat/ESS are **not** production-quality evidence.
- One duplicate `sample_id` in delivered v2 plasma input needs upstream QC ownership.
- `qs` package unavailable on R 4.6.2 → targets warned; storage still worked (fallback). Prefer installing compatible `qs` or switching `format` for Phase 3.
- Empirical dispersion prior remains **off** (as required).
- Offset ↔ brmDE library-size interpretation retained as legacy reciprocal; no silent substitution.

---

## Remaining environment issues

- Fairshare/priority can delay icelake starts by minutes–hours.
- Nested crew workers need explicit partition (`icelake`) and IB host.
- Do not use user-quota CmdStan path (PCH quota); group `cmdstan-2.39.0` is correct.
- Optional: install R-4.6-compatible `qs` or set `format = "rds"`.

---

## Necessary implementation changes (this phase)

1. `functions/edit_covariates.R` — composition mapping sync (HCA2025 tissues).
2. `functions/load_pipeline_config.R` — `crew_listen_host()`, activation lines, pilot validation.
3. `dynamic_tar_script.R` — CREW_HOST inject; SE-safe metadata join; input dedup QC; in-target `source()` of helpers; gene_limit cli fix.
4. `scripts/env/activate_R46_phoenix.sh` — SIGPIPE-safe version echo; `R_PROFILE_USER`.
5. Pilot configs `phoenix_pilot_1gene.yml` / `_5gene.yml` — Ensembl IDs; `partition: icelake`.
6. Docs `docs/environment/phoenix.md` — working commands + pitfalls.

---

## Recommendations for Phase 3

1. Upstream fix for duplicate `sample_id` in v2 H5AD (or documented keep-first policy).
2. Harden store format (`qs` or `rds`); `qs` unavailable on R 4.6.2 CRAN build used here.
3. Controlled benchmark: longer chains, a few cell types, prior/dispersion/thread grid — still bounded.
4. Keep formula frozen until scientific review of Estimand B (`age_associated_contrast`).
5. Watch PRDM1-like genes with very low pilot ESS under short chains.

---

## Plasma preprocessing summary (1-gene store)

| Metric | Value |
|--------|-------|
| Pseudobulk profiles (after QC) | 3968 |
| Genes after abundance filter | 7298 |
| Donors | 2470 |
| Datasets | 112 |
| Tissues | 28 |
| Duplicate sample_id after QC | false |
| Gene selected | `ENSG00000170476` (MZB1) |

Diagnostics directory:  
`.../NEW_CELL_TYPE_V2A_PILOT_1GENE/V2A_PILOT_1GENE_plasma/phase2c_diagnostics/`

## Reproducible commands

```bash
source /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/scripts/env/activate_R46_phoenix.sh
cd /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS

sbatch -p icelake scripts/phase2c_smoke_only.slurm
sbatch -p icelake scripts/phase2c_1gene_only.slurm
sbatch -p icelake scripts/phase2c_5gene_only.slurm
```

## Session / accounting notes

- Targets master hosted on **icelake** compute nodes (e.g. `p2-cpu-3`, `p3-cpu-88`), not login nodes.
- Crew workers on icelake with account `saigencir003`.
- Slurm exit 15 on some workers after successful task = normal crew terminate signal.
