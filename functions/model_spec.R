# Statistical specification for posteriorHCA (Phase 2D).
# Formulas and MCMC defaults are intentional human-editable knobs.

`%||%` <- function(a, b) if (!is.null(a)) a else b

# ---------------------------------------------------------------------------
# Approved abundance / dispersion formulas
# ---------------------------------------------------------------------------
# Abundance is ONE-SIDED. brmDE::estimate_gene() appends offset(<column>).

formula_abundance_onesided <- ~ 1 +
  assay_groups_altered +
  (1 | dataset_id_altered) +
  tissue_groups +
  age_decade:tissue_groups +
  sex:tissue_groups +
  age_decade:sex:tissue_groups +
  ethnicity_groups:tissue_groups

formula_dispersion_onesided <- ~ 1

# Collapse tidybulk "___altered" names to single underscores so formulas match.
sanitize_se_colnames <- function(se) {
  cd <- SummarizedExperiment::colData(se)
  names(cd) <- gsub("_+", "_", names(cd))
  SummarizedExperiment::colData(se) <- cd
  rd <- SummarizedExperiment::rowData(se)
  if (!is.null(rd) && ncol(rd)) {
    names(rd) <- gsub("_+", "_", names(rd))
    SummarizedExperiment::rowData(se) <- rd
  }
  se
}

# Default MCMC / prior knobs (Phase 2D balanced candidate).
# Override via YAML model.* — do not invent additional profiles here.
default_mcmc <- function(
    chains = 2L,
    cores = 8L,
    draws_warmup = 400L,
    draws_sampling = 500L,
    adapt_delta = 0.8,
    max_treedepth = 10L
) {
  list(
    chains = as.integer(chains),
    cores = as.integer(cores),
    draws_warmup = as.integer(draws_warmup),
    draws_sampling = as.integer(draws_sampling),
    adapt_delta = adapt_delta,
    max_treedepth = as.integer(max_treedepth),
    backend = "cmdstanr"
  )
}
