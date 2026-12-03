#' Retrieve a fitted gene model from a targets store by Ensembl gene ID.
#'
#' Relies on the intentional warning marker emitted at the start of each
#' `estimates_chunk` branch:
#'   ***** Gene:___ENSG...___*****
#'
#' Prefers `targets::tar_meta()` / `tar_read_raw()` over hard-coded qs paths.
#'
#' @param cell_type Cell-type label (matched against campaign directory names).
#' @param gene_id Ensembl gene ID.
#' @param store Explicit `_targets` store path (preferred).
#' @param base_path Campaign output root containing `<version>_<cell_type>/`
#'   directories. Used only when `store` is NULL. Set via argument or
#'   `POSTERIOR_HCA_OUTPUT_ROOT` — no hard-coded site default.
get_brms_tar <- function(
    cell_type,
    gene_id,
    store = NULL,
    base_path = Sys.getenv("POSTERIOR_HCA_OUTPUT_ROOT", unset = "")
) {
  if (!is.null(store) && nzchar(store)) {
    targets_path <- normalizePath(store, winslash = "/", mustWork = TRUE)
  } else {
    if (!nzchar(base_path)) {
      stop(
        "Provide `store` or `base_path` / POSTERIOR_HCA_OUTPUT_ROOT ",
        "(campaign output root).",
        call. = FALSE
      )
    }
    cli::cli_alert_info("Locating cell type `{cell_type}` under {base_path} ...")
    ct_dirs <- list.dirs(base_path, recursive = FALSE, full.names = TRUE)
    ct_base <- basename(ct_dirs)
    ct_token <- make.names(cell_type)
    hit <- grepl(paste0("(^|_)", ct_token, "$"), ct_base)
    if (!any(hit)) {
      stop("Cell type '", cell_type, "' not found under ", base_path, call. = FALSE)
    }
    cand <- ct_dirs[hit]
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

  meta$gene <- stringr::str_extract(
    as.character(meta$warnings),
    "(?<=Gene:___)ENSG\\d+(?=___)"
  )
  hits <- which(!is.na(meta$gene) & meta$gene == gene_id)
  if (!length(hits)) {
    stop("Gene ID '", gene_id, "' not found in estimates_chunk warnings.", call. = FALSE)
  }
  if (length(hits) != 1L) {
    stop(
      "Expected 1 target for gene '", gene_id, "', found ", length(hits),
      call. = FALSE
    )
  }
  target_name <- as.character(meta$name[[hits]])

  cli::cli_alert_success("Reading `{target_name}` for gene '{gene_id}'.")
  targets::tar_read_raw(target_name, store = targets_path)
}
