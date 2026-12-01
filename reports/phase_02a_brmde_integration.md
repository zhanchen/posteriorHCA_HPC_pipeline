# Phase 2A — brmDE integration, updated model, environment preparation

Date: 2026-12-02  
Repository: local checkout of `https://github.com/zhanchen/posteriorHCA_HPC_pipeline`  
Working tree: `/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS`  
Baseline: Phase 1 commit `2c9a998`  
brmDE pin: `stemangiola/brmDE` @ `492fc89c7c13f15e6cd02ac54a3377d0eded327b` (local `/home/a1237163/lab/chen/brmDE`, DESCRIPTION 0.1.3)  
posteriorHCA inspected (not modified): `/home/a1237163/lab/chen/posteriorHCA` @ `fdda4e3`

**Status: code + documentation ready for internal human review. No Bayesian fitting, Stan compilation, production `tar_make`, or Slurm jobs were launched in this phase.**

---

## A. Executive summary

Phase 2A replaces the manually maintained per-gene `brms::brm()` path with `brmDE::estimate_gene()`, implements the agreed abundance formula (tissue **fixed** effects; no disease term; assay FE; dataset RE; tissue-specific age/sex/ethnicity interactions) and intercept-only `shape ~ 1`, and isolates the campaign under `NEW_CELL_TYPE_V2A` with the intended v2 H5AD path.

Hypothesis and adjustment code no longer assume tissue random slopes; they use population-level `posterior_linpred` contrasts and `brmDE::adjust_gene()`. Priors, MCMC profiles, optional dispersion prior, and offset convention are explicit in `functions/model_spec.R` / YAML and marked **PROPOSED** where the group has not yet decided.

**Principal blockers before runtime testing:** (1) R ≥ 4.6 environment for brmDE 0.1.3 (current `use_R_env` is 4.5.3); (2) final v2 H5AD delivery/validation; (3) approval of prior scale, MCMC profile, offset convention, dispersion-prior design, and changed `adjust_age` semantics.

**Readiness:** reviewable implementation and documentation — **not** runtime-validated.

---

## B. Code implementation

### Modified / new files

| Path | Change |
|------|--------|
| `dynamic_tar_script.R` | `estimates_chunk` → `fit_gene_brmde()`; optional `estimate_dispersion_prior`; inject model helpers; net **−312 lines** vs Phase 1 (`103`+/`415`−) |
| `functions/model_spec.R` | **New** — formulas, priors, MCMC, offset, `fit_gene_brmde` |
| `functions/adjust_expression.R` | **New** — `adjust_tissue`, `adjust_age_effect`, tissue FE hypotheses |
| `functions/design_diagnostics.R` | **New** — design/coverage helpers for later validation |
| `functions/fit_to_age_monotonic_changes.R` | Prediction contrasts (no tissue RE) |
| `functions/fit_to_sex_differ_at_decades.R` | Prediction contrasts (no tissue RE) |
| `functions/load_pipeline_config.R` | Model keys + helper paths |
| `config/phoenix.yml` | v2 H5AD, `NEW_CELL_TYPE_V2A`, model block |
| `config/pawsey.yml` | Aligned placeholders |
| `batch_run.R` | Non-zero exit if any cell type fails |
| `docs/input_contract.md` | Input contract |
| `docs/environment/*` | Requirements, Phoenix, Pawsey, versions CSV |
| `README.md` | Phase 2A |
| `reports/phase_02a_brmde_integration.md` | This report |

Preserved: `edit_covariates.R`, crew controller names, watchdog, `tar_cue(mode = "never")`, target names, single-cell-type CLI, cell-type manifest (34 published types).

### Before / after (modelling core)

**Before (Phase 1, conceptual):** large inline `brms::brm()` call with hand-built formula, priors, inits, Stan data plumbing inside `estimates_chunk`.

**After:**

```r
fit_gene_brmde(
  se_one_gene,
  prior_cfg = default_model_priors(coefficient_prior_scale = 1.4, use_brmde_defaults = TRUE),
  mcmc = mcmc_settings("pilot"),
  use_dispersion_prior = FALSE
)
# → brmDE::estimate_gene(
#     formula_abundance = ~ 1 + assay_groups_altered + (1 | dataset_id_altered) +
#       tissue_groups + age_decade:tissue_groups + sex:tissue_groups +
#       age_decade:sex:tissue_groups + ethnicity_groups:tissue_groups,
#     formula_dispersion = ~ 1,
#     offset_column = "offset",
#     family = zero_inflated_negbinomial(),
#     …)
```

Offset is **not** duplicated in the one-sided formula; brmDE appends `offset(offset)`.

### Code reduction

- `dynamic_tar_script.R`: 931 → 619 lines (−312).
- Duplicated Stan/init/prior/`brm()` scaffolding removed in favour of brmDE (~400 lines of fitting path deleted from the targets script).
- New shared specification: ~270 lines in `model_spec.R` (explicit, reviewable — not a dump of the old fit loop).

---

## C. Statistical model specification

### Likelihood

For gene \(g\), sample \(i\):

\[
y_{gi} \sim \mathrm{ZINB}(\mu_{gi},\, \phi_g,\, \pi_g)
\]

with log link on the mean, gene-specific NB shape \(\phi_g\) (brms `shape`), and zero-inflation probability \(\pi_g\) (`zi`).

### Abundance linear predictor

\[
\log \mu_{gi} = \eta_{gi} + o_i
\]

\[
\begin{aligned}
\eta_{gi} &= \beta_0
  + \boldsymbol{\beta}_{\mathrm{assay}}^\top \mathbf{x}^{\mathrm{assay}}_i
  + u_{\mathrm{dataset}(i)}
  + \boldsymbol{\beta}_{\mathrm{tissue}}^\top \mathbf{x}^{\mathrm{tissue}}_i \\
  &\quad + \text{terms for } \texttt{age\_decade:tissue\_groups},\;
    \texttt{sex:tissue\_groups},\;
    \texttt{age\_decade:sex:tissue\_groups},\;
    \texttt{ethnicity\_groups:tissue\_groups}.
\end{aligned}
\]

- \(u_d \sim \mathcal{N}(0, \sigma^2_{\mathrm{dataset}})\).
- No tissue random effect; no disease term; no global age/sex/ethnicity main effects outside tissue interactions (as specified — **do not expand with `*`**).

### Dispersion

\[
\log(\mathrm{shape}_g) = \gamma_0 \quad (+\; \text{optional offset from dispersion prior})
\]

### Offset (primary / legacy)

\[
o_i = \log(1 / m_i) = \log(\ell_i^{\mathrm{eff}}) - \log(\ell_{\mathrm{ref}}^{\mathrm{eff}})
\]

where \(m_i\) is the tidybulk TMMwsp `multiplier`. Differs from brmDE-recommended \(\log(\ell_i^{\mathrm{eff}})\) by a **global** constant. Contrasts unchanged; intercept and response-scale absolute levels shift. **PROPOSED:** retain legacy until approved (`offset_convention`).

### Priors (proposed; see §E–G table)

See Section G and `default_model_priors()` / `build_explicit_priors()`. Default path: `prior = NULL` so brmDE sets dynamic intercept location from \(\log(\overline{y/\mathrm{e}^{o}})\) and Student-t on `b` with configurable scale (proposed **1.4**).

### Consequence of tissue FE vs RE

- No hierarchical partial pooling across tissues → sparse tissues more sensitive to prior scale on `b`.
- Tissue-specific biology lives in FE coefficients / linear combinations, not `r_tissue_*` draws.
- Rank deficiency / missing age×sex×ethnicity cells within a tissue are possible; diagnostics prepared, no auto-dropping.

---

## D. Model matrix and identifiability

R/`brms` use treatment contrasts by default. With reference tissue \(T_0\), age \(A_0\), sex \(S_0\), ethnicity \(E_0\), assay \(G_0\):

| Quantity | Typically involves |
|----------|-------------------|
| Baseline at refs | `Intercept` |
| Tissue \(T\) at refs | `tissue_groupsT` |
| Age \(A\) in tissue \(T\) | interaction `age_decadeA:tissue_groupsT` (plus structure relative to \(T_0\)) |
| Sex in tissue \(T\) at age \(A\) | `sexS:tissue_groupsT` + `age_decadeA:sexS:tissue_groupsT` |
| Ethnicity in tissue \(T\) | `ethnicity_groupsE:tissue_groupsT` |

**Do not treat a single coefficient as the full biological effect.** Prefer newdata/`posterior_linpred` contrasts (`fit_to_*`).

Illustrative tiny matrix: `illustrative_design_example()` in `functions/design_diagnostics.R`. Coverage: `tissue_covariate_coverage()`; rank: `summarise_design_matrix()`.

Missing combinations → aliased columns / large posterior uncertainty. Scientific approval required before merging tissues or dropping terms.

---

## E. Dispersion-prior integration

### What brmDE estimates

- `estimate_dispersion_prior()` runs edgeR on a **fixed-effect** design (errors if `|` present).
- Writes `dispersion_prior_log_mean` = trended **dispersion** \(\phi_{\mathrm{trend}}\) (NB variance \(\mu+\phi\mu^2\)).
- Writes `dispersion_prior_log_sd` = Laplace width on \(\log\phi\).
- In `estimate_gene()`, mean enters shape as `offset(log(1/φ))` so the shape intercept centres near \(1/\phi\); SD widens the Student-t on the shape intercept. Likelihood can still move shape.
- Uses **trended** (shared) dispersion, not tagwise posterior — mitigates double use of the same gene’s counts (see brmDE vignette).

### Pipeline integration

- Config: `model.use_dispersion_prior` (default **`false`**).
- When true, `feature_df` upstream `pseudobulk_sample` calls `estimate_dispersion_prior(..., formula_abundance = formula_dispersion_design)`.
- Proposed FE design includes `dataset_id_altered` as a **fixed** effect — **not** equivalent to `(1|dataset)`; marked for review.
- Gene IDs match via `rowData` on the same SE passed to `estimate_gene`.
- Failed/NA dispersion: brmDE documents NA when design fails; `fit_gene_brmde` warns and proceeds without prior columns if missing.

### Open decisions

1. Enable empirical dispersion prior in production?  
2. Approve `formula_dispersion_design` (esp. dataset as FE)?  
3. Offset used for dispersion estimation must match abundance offset (brmDE requirement).

---

## F. Hypothesis testing and covariate adjustment

### Age monotonic (`fit_to_age_monotonic_changes`)

| | Legacy | Phase 2A |
|--|--------|----------|
| Estimand | Tissue-specific age slope via RE `scope="coef"` | \(\Delta(t)=\overline{\eta}(t,\mathrm{older})-\overline{\eta}(t,\mathrm{younger})\) at ref sex/ethnicity/assay |
| Method | `brms::hypothesis` on RE coefs | `posterior_linpred(..., re_formula=NA)` |
| Output | Tibble with tissue, split, estimate, CI, `post_prob` | Same spirit; `component="fixed"` |

### Sex at decades (`fit_to_sex_differ_at_decades`)

| | Legacy | Phase 2A |
|--|--------|----------|
| Estimand | Tissue RE sex / age:sex | \(\Delta(t,d)=\eta(t,d,\mathrm{male})-\eta(t,d,\mathrm{female})\) |
| Method | hypothesis on RE | linpred contrast |

### Tissue summary

`hypothesis_tissue_fixed_effects()` — leave-one-out contrasts among `b_tissue_groups*` via `brmDE::hypothesis_gene()` when ≥2 tissue FE coefs exist.

### Adjustment

| Target | Keep | Remove / nullify | API |
|--------|------|------------------|-----|
| Tissue-adjusted | Tissue FE (+ interactions unless nullified) | assay, ethnicity, age, sex; dataset RE (`re_formula=NA`); offset→0 | `adjust_tissue` → `brmDE::adjust_gene` |
| Age-adjusted (**CHANGED**) | Tissue + age/sex structure | assay, ethnicity; dataset RE; offset→0 | `adjust_age_effect` |

**`adjust_age` semantics changed:** legacy removed tissue and kept global age; new model has no global age. Interim proposal retains tissue+demographic interactions while nullifying assay/ethnicity. **Requires approval** — may need tissue-marginalised age contrasts instead.

Scale: brmDE adjustment uses residual construction with offset reference (pipeline sets `offset_reference = 0` to match legacy newdata). Output columns: `adjusted___Estimate` (+ `sample_id`).

Disease: not in model; nullify lists include `disease_groups_altered` if present in `fit$data` (usually absent).

---

## G. Legacy versus updated model

| Topic | Legacy (Phase 1 / V1) | Phase 2A |
|-------|----------------------|----------|
| Abundance | Tissue RE; global age/sex/ethnicity/disease terms (historical) | Tissue FE; age/sex/ethnicity only via tissue interactions; **no disease** |
| Dispersion | Covariate-dependent (historical) | `shape ~ 1` |
| Family | ZINB | ZINB |
| Fit engine | Direct `brms::brm` | `brmDE::estimate_gene` |
| Offset | `log(1/multiplier)` | Same default; alt `log(eff_lib)` configurable |
| Init / Stan prep | Hand-rolled | brmDE |
| `b` prior | student_t(3,0,5) historically | Proposed student_t(3,0,**1.4**); brmDE default 0.7 |
| Intercept prior | Hand / static | brmDE dynamic location |
| Dataset `sd` | brms default-ish | Explicit student_t(3,0,2.5) when custom priors |
| Shape prior | Historical | brmDE Student-t on log-shape; optional φ offset |
| zi | Often unspecified | beta(1,1) when explicit |
| MCMC | 2 ch × 400 warm + 200 samp | Profiles: pilot≈legacy draws; production 500 samp, adapt_delta 0.9 |
| Hypotheses | Tissue RE coef hypotheses | Linpred / FE contrasts |
| Adjust | `re_formula = ~(1\|tissue)` | FE retain + `adjust_gene` |
| Downstream | posteriorHCA assumes older formula pieces | Compatibility review § below — package **not** modified |
| Caching | `cue=never` + new store | Same; campaign **V2A** |

---

## H. Environment specification

### Platform-independent

See `docs/environment/requirements.md`. Pin brmDE @ `492fc89`. R **≥ 4.6.0**. CmdStan via cmdstanr. Snapshot of current `use_R_env` (R 4.5.3) in `package_versions.csv` — **insufficient** for 0.1.3.

### Phoenix

See `docs/environment/phoenix.md`.

| Item | Finding |
|------|---------|
| `use_R_env` | R 4.5.3; installed brmDE **0.1.0** |
| Needed | R ≥ 4.6 + brmDE 0.1.3 from pin |
| CmdStan | 2.39.0 present under user `.cmdstan` |
| GLIBC / nanonext | Login node fragile for crew |
| Activation in YAML | `<PENDING_R46_ACTIVATION>` |
| Do not | Modify shared production libs / install during this phase |

### Pawsey

Preliminary checklist only: `docs/environment/pawsey.md`. Transfer package pins; fill Setonix-specific modules/paths/accounts later. No install/test in Phase 2A. Gadi out of scope.

### Transferable to Pawsey

Formulas, campaign layout, CLI, package source pins, MCMC/prior config structure. Not transferable without re-bind: filesystem paths, Slurm account, modules, containers.

---

## I. Outstanding scientific and technical decisions

### Already approved (group)

- Abundance / dispersion formulas as written (no `*` expansion).
- ZINB family unless incompatibility found.
- All 34 published cell types retained.
- `tar_cue(mode = "never")` + new campaign stores.
- v2 H5AD as intended input path.
- Phoenix first, then Setonix; Gadi later.

### Proposed (need approval)

1. `coefficient_prior_scale = 1.4` (vs brmDE 0.7 / legacy 5).  
2. MCMC: pilot vs production profiles (`adapt_delta` 0.9 / 500 sampling for production).  
3. Keep legacy offset `log(1/multiplier)`.  
4. `use_dispersion_prior: false` until design approved.  
5. Dispersion FE design including dataset as fixed effect.  
6. Interim `adjust_age_effect` semantics.  
7. Age/sex estimands via linpred profile contrasts (vs pure coefficient strings).

### Unresolved / deferred

- Final v2 H5AD checksum, dims, coverage.  
- R ≥ 4.6 Phoenix environment choice (conda vs container).  
- Whether posteriorHCA needs a follow-on release for FE tissue / no-disease fits.  
- Empirical Bayes / double-use sensitivity for dispersion prior.  
- Resource sizing for FE model (CPU/mem/time) — Phase 2B profiling.

### Environment blockers

- R 4.5.3 vs Depends R ≥ 4.6.  
- Login GLIBC / nanonext for crew master.

---

## J. Human review checklist

- [ ] Approve abundance + dispersion formulas as implemented in `model_spec.R`  
- [ ] Approve or revise `coefficient_prior_scale` and remaining priors  
- [ ] Approve MCMC pilot vs production settings  
- [ ] Approve offset convention (legacy vs `log(effective_library_size)`)  
- [ ] Approve enabling/disabling dispersion prior + FE design for edgeR  
- [ ] Approve age/sex hypothesis estimands (linpred contrasts)  
- [ ] Approve changed `adjust_age` semantics or specify alternative  
- [ ] Confirm disease retained only in preprocessing / confounders  
- [ ] Confirm V2A output root and no writes to historical stores  
- [ ] Confirm R ≥ 4.6 deployment plan on Phoenix  
- [ ] Confirm v2 H5AD contract before any fit  
- [ ] Approve staged runtime validation plan (§K)  
- [ ] **No push / no production runs until above signed off**

---

## K. Proposed runtime validation plan (do not execute yet)

1. Environment and package loading (R ≥ 4.6, brmDE 0.1.3 @ pin).  
2. CmdStan compilation and sampling smoke test (tiny simulated counts).  
3. Minimal targets + crew on compute node (empty/no-op or tiny graph).  
4. Final v2 input validation (checksum, dims, covariates, 34 types).  
5. Cell-type-specific preprocessing for one immune type (e.g. plasma).  
6. Model matrix and identifiability checks (`design_diagnostics.R`).  
7. Single-gene fitting.  
8. Small multi-gene pilot.  
9. Prior and dispersion-prior sensitivity.  
10. MCMC diagnostics / PPC.  
11. Hypothesis and adjustment validation vs expected contrasts.  
12. Downstream posteriorHCA load/predict smoke tests on pilot fits.  
13. CPU, memory, runtime, storage profiling → revise controllers.

---

## Appendix: posteriorHCA compatibility assessment

Inspected local `posteriorHCA` @ `fdda4e3` (not modified).

| Area | Assessment |
|------|------------|
| Loading `brmsfit` | Likely OK if objects remain standard brms fits |
| Newdata grids (`expr-query.R`) | Still accept `age_decade`, `sex`, `tissue_groups`, assay, ethnicity; `disease_groups` aliased but **deprecated/ignored** in places — aligns with no disease in model, but leftover disease columns in grids may confuse if present in old fits only |
| Dataset RE | `NA` = new study — still valid |
| Tissue as RE | **Legacy assumption broken** — any code expecting `r_tissue_groups` or tissue in `re_formula` needs review |
| Global age/sex/ethnicity coefs | **Broken** — effects are interaction FE; prediction via full formula should still work if newdata supplies factors; coefficient extraction by old names will fail |
| Covariate-dependent shape | **Broken** if any helper expects shape submodel covariates |
| Reference normalisation | Depends on offset/intercept convention — review if absolute scales matter |
| Compatible without change | High-level `posterior_linpred` / `epred` given complete newdata; disease-ignored paths |
| Small adaptations | Factor level expectations; drop disease from required metadata; document FE tissue |
| Methodological review | Tissue-marginal predictions formerly using RE; any “remove tissue RE keep age” workflows; composition models are separate (sccomp) |

**Follow-on task:** dedicated posteriorHCA update after V2A pilot fits exist.

---

## Appendix: prior side-by-side detail

| Parameter | Distribution | Hyperparameters | Scale | Source | Proposal |
|-----------|--------------|-----------------|-------|--------|----------|
| Abundance intercept | student_t | df=3, location=dynamic \(\log\overline{y/e^o}\), scale≈1.5 | log μ | brmDE | Retain dynamic |
| Fixed effects `b` | student_t | df=3, 0, **1.4** (alt 0.7 / 5) | log FC | Proposed between brmDE & legacy | **Approve** |
| Tissue FE | same `b` class | — | log FC | No separate tissue prior (was RE) | Regularisation via `b` scale critical |
| Age / sex / ethnicity interactions | same `b` | — | log FC | — | Same |
| Dataset `sd` | student_t⁺ | df=3, 0, 2.5 | log μ SD | brms-like explicit | Retain |
| Shape intercept | student_t on log-shape | df=3; scale from sd target | log shape | brmDE | Retain; optional φ offset |
| zi | beta | 1, 1 | probability | brms default | Explicit when custom prior path |

---

## Appendix: MCMC comparison

| Setting | Legacy | brmDE default | Pipeline pilot | Pipeline production (proposed) |
|---------|--------|---------------|----------------|--------------------------------|
| Chains | 2 | (brms/brmDE) | 2 | 2 |
| Warmup | 400 | 300 | 400 | 400 |
| Sampling | 200 | 500 | 200 | 500 |
| adapt_delta | ~0.8 | — | 0.8 | 0.9 |
| max_treedepth | 10 | — | 10 | 12 |
| Backend | cmdstanr | cmdstanr | cmdstanr | cmdstanr |

CPU per gene task still routed via `elastic_multi_cores` (8 CPUs) — **untested** for FE model cost.
