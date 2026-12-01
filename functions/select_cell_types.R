# Resolve which cell types to run from CLI args + optional manifest.

load_cell_type_manifest <- function(path) {
  if (!file.exists(path)) {
    stop("Manifest not found: ", path, call. = FALSE)
  }
  utils::read.csv(path, stringsAsFactors = FALSE, check.names = FALSE)
}

#' Select cell types for a run.
#'
#' @param cell_types character vector from --cell-type (may be empty)
#' @param from_manifest if TRUE, take rows with include_in_v2 == TRUE
#' @param manifest_path path to cell_type_manifest.csv
#' @param allow_storage_names if TRUE, accept make.names() forms as input
select_cell_types <- function(cell_types = character(),
                              from_manifest = FALSE,
                              manifest_path = NULL,
                              allow_storage_names = TRUE) {
  manifest <- NULL
  if (!is.null(manifest_path) && file.exists(manifest_path)) {
    manifest <- load_cell_type_manifest(manifest_path)
  }

  resolve_one <- function(x) {
    x <- trimws(as.character(x))
    if (!nzchar(x)) return(NA_character_)
    if (is.null(manifest)) return(x)

    # Exact raw label
    hit <- manifest$cell_type[manifest$cell_type == x]
    if (length(hit) == 1L) return(hit)

    # Storage / make.names form
    if (isTRUE(allow_storage_names) && "storage_cell_type" %in% names(manifest)) {
      hit2 <- manifest$cell_type[manifest$storage_cell_type == x |
        manifest$storage_cell_type == make.names(x)]
      if (length(hit2) == 1L) return(hit2[[1]])
      if (length(unique(hit2)) == 1L) return(unique(hit2)[[1]])
      if (length(hit2) > 1L) {
        stop(
          "Ambiguous storage name '", x, "' maps to: ",
          paste(unique(hit2), collapse = ", "),
          call. = FALSE
        )
      }
    }

    # make.names of raw labels
    if (isTRUE(allow_storage_names)) {
      hit3 <- manifest$cell_type[make.names(manifest$cell_type) == make.names(x)]
      if (length(unique(hit3)) == 1L) return(unique(hit3)[[1]])
      if (length(unique(hit3)) > 1L) {
        stop(
          "Ambiguous make.names('", x, "') maps to: ",
          paste(unique(hit3), collapse = ", "),
          call. = FALSE
        )
      }
    }

    # Not in manifest: keep raw string (may still exist in data)
    x
  }

  if (isTRUE(from_manifest)) {
    if (is.null(manifest)) {
      stop("from_manifest=TRUE requires a readable manifest_path", call. = FALSE)
    }
    if (!"include_in_v2" %in% names(manifest)) {
      stop("Manifest lacks include_in_v2 column", call. = FALSE)
    }
    flag <- manifest$include_in_v2
    if (is.character(flag)) {
      flag <- tolower(flag) %in% c("true", "t", "1", "yes", "y")
    }
    selected <- manifest$cell_type[isTRUE(flag) | flag == TRUE]
    return(unique(as.character(selected)))
  }

  if (!length(cell_types)) {
    stop(
      "No cell types selected. Pass --cell-type, or --from-manifest.",
      call. = FALSE
    )
  }

  unique(vapply(cell_types, resolve_one, character(1)))
}

parse_batch_args <- function(args = commandArgs(trailingOnly = TRUE)) {
  out <- list(
    config = NULL,
    cell_types = character(),
    from_manifest = FALSE,
    dry_run = FALSE,
    preflight = FALSE,
    help = FALSE
  )

  i <- 1L
  while (i <= length(args)) {
    a <- args[[i]]
    if (a %in% c("-h", "--help")) {
      out$help <- TRUE
    } else if (a %in% c("--config", "-c")) {
      i <- i + 1L
      out$config <- args[[i]]
    } else if (a %in% c("--cell-type", "--cell_type", "-t")) {
      i <- i + 1L
      # allow comma-separated or repeated flags
      vals <- strsplit(args[[i]], ",", fixed = TRUE)[[1]]
      out$cell_types <- c(out$cell_types, vals)
    } else if (a %in% c("--from-manifest", "--manifest-include")) {
      out$from_manifest <- TRUE
    } else if (a %in% c("--dry-run", "--dry_run")) {
      out$dry_run <- TRUE
    } else if (a %in% c("--preflight")) {
      out$preflight <- TRUE
      out$dry_run <- TRUE
    } else if (startsWith(a, "--config=")) {
      out$config <- sub("^--config=", "", a)
    } else if (startsWith(a, "--cell-type=")) {
      vals <- strsplit(sub("^--cell-type=", "", a), ",", fixed = TRUE)[[1]]
      out$cell_types <- c(out$cell_types, vals)
    } else {
      stop("Unknown argument: ", a, call. = FALSE)
    }
    i <- i + 1L
  }
  out
}

print_batch_help <- function() {
  cat(
    "Usage:\n",
    "  Rscript batch_run.R --config config/phoenix.yml --cell-type plasma\n",
    "  Rscript batch_run.R --config config/phoenix.yml --cell-type nk --dry-run\n",
    "  Rscript batch_run.R --config config/phoenix.yml --from-manifest --preflight\n",
    "\n",
    "Options:\n",
    "  --config, -c          YAML config (Phoenix or Pawsey template)\n",
    "  --cell-type, -t       One cell type, or comma-separated list\n",
    "  --from-manifest       Run rows with include_in_v2=TRUE\n",
    "  --dry-run             Resolve config/paths/cell types; do not sample\n",
    "  --preflight           Dry-run + write/inspect targets graph only\n",
    "  --help, -h            Show this help\n",
    sep = ""
  )
}
