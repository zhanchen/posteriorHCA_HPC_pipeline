#' Retrieve a fitted gene model from a targets store by Ensembl gene ID.
#'
#' Relies on the intentional warning marker emitted at the start of each
#' `estimates_chunk` branch:
#'   ***** Gene:___ENSG...___*****
#'
#' Prefers `targets::tar_meta()` / `tar_read_raw()` over hard-coded qs paths.
get_brms_tar <- function(
    cell_type,
    gene_id,
    base_path = Sys.getenv(
      "POSTERIOR_HCA_OUTPUT_ROOT",
      unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A/"
    )
) {
  cli::cli_alert_info("Locating cell type `{cell_type}` under {base_path} ...")

  ct_dirs <- list.dirs(base_path, recursive = FALSE, full.names = TRUE)
  ct_base <- basename(ct_dirs)
  # Accept V2A_plasma, V2A_PILOT_5GENE_plasma, V1_plasma, etc.
  ct_token <- make.names(cell_type)
  hit <- grepl(paste0("(^|_)", ct_token, "$"), ct_base)
  if (!any(hit)) {
    cli::cli_alert_danger("Cell type '{cell_type}' not found under {base_path}.")
    stop("Cell type not found.", call. = FALSE)
  }
  cand <- ct_dirs[hit]
  # Prefer highest leading version token when comparable; else newest mtime
  ver <- suppressWarnings(as.integer(sub("^V([0-9]+).*", "\\1", basename(cand))))
  if (all(is.finite(ver))) {
    cand <- cand[order(ver, decreasing = TRUE)]
  } else {
    cand <- cand[order(file.info(cand)$mtime, decreasing = TRUE)]
  }
  targets_path <- file.path(cand[[1]], "_targets")
  if (!dir.exists(targets_path)) {
    stop("No _targets store at ", targets_path, call. = FALSE)
  }
  cli::cli_alert_info("Using store {targets_path}")

  meta <- targets::tar_meta(store = targets_path)
  meta <- meta[
    startsWith(as.character(meta$name), "estimates_chunk") &
      meta$type == "branch" &
      is.na(meta$error),
    ,
    drop = FALSE
  ]
  if (!nrow(meta)) {
    stop("No successful estimates_chunk branches in meta.", call. = FALSE)
  }

  extract_gene <- function(warnings_col) {
    stringr::str_extract(
      as.character(warnings_col),
      "(?<=Gene:___)ENSG\\d+(?=___)"
    )
  }
  meta$gene <- extract_gene(meta$warnings)
  if (!gene_id %in% meta$gene) {
    cli::cli_alert_danger("Gene ID '{gene_id}' not found in mapping.")
    stop("Gene ID not found.", call. = FALSE)
  }
  target_name <- meta$name[meta$gene == gene_id]
  if (length(target_name) != 1L) {
    stop(
      "Expected 1 target for gene '", gene_id, "', found ", length(target_name),
      call. = FALSE
    )
  }

  cli::cli_alert_success("Reading `{target_name}` for gene '{gene_id}'.")
  targets::tar_read_raw(as.character(target_name), store = targets_path)
}
