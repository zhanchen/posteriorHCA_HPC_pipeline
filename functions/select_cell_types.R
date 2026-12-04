# Resolve cell-type labels from CLI (optional manifest for storage-name aliases).

load_cell_type_manifest <- function(path) {
  if (!file.exists(path)) {
    stop("Manifest not found: ", path, call. = FALSE)
  }
  utils::read.csv(path, stringsAsFactors = FALSE, check.names = FALSE)
}

#' Map CLI cell-type strings to canonical labels (manifest aliases when present).
select_cell_types <- function(cell_types = character(),
                              manifest_path = NULL,
                              allow_storage_names = TRUE) {
  if (!length(cell_types)) {
    stop("No cell types selected. Pass --cell-type.", call. = FALSE)
  }
  manifest <- NULL
  if (!is.null(manifest_path) && file.exists(manifest_path)) {
    manifest <- load_cell_type_manifest(manifest_path)
  }

  resolve_one <- function(x) {
    x <- trimws(as.character(x))
    if (!nzchar(x)) return(NA_character_)
    if (is.null(manifest)) return(x)

    hit <- manifest$cell_type[manifest$cell_type == x]
    if (length(hit) == 1L) return(hit)

    if (isTRUE(allow_storage_names) && "storage_cell_type" %in% names(manifest)) {
      hit2 <- manifest$cell_type[
        manifest$storage_cell_type == x | manifest$storage_cell_type == make.names(x)
      ]
      if (length(unique(hit2)) == 1L) return(unique(hit2)[[1]])
      if (length(unique(hit2)) > 1L) {
        stop("Ambiguous storage name '", x, "': ", paste(unique(hit2), collapse = ", "),
             call. = FALSE)
      }
    }
    if (isTRUE(allow_storage_names)) {
      hit3 <- manifest$cell_type[make.names(manifest$cell_type) == make.names(x)]
      if (length(unique(hit3)) == 1L) return(unique(hit3)[[1]])
    }
    x
  }

  unique(vapply(cell_types, resolve_one, character(1)))
}

parse_batch_args <- function(args = commandArgs(trailingOnly = TRUE)) {
  out <- list(config = NULL, cell_types = character(), help = FALSE)
  i <- 1L
  while (i <= length(args)) {
    a <- args[[i]]
    if (a %in% c("-h", "--help")) {
      out$help <- TRUE
    } else if (a %in% c("--config", "-c")) {
      i <- i + 1L; out$config <- args[[i]]
    } else if (startsWith(a, "--config=")) {
      out$config <- sub("^--config=", "", a)
    } else if (a %in% c("--cell-type", "--cell_type", "-t")) {
      i <- i + 1L
      out$cell_types <- c(out$cell_types, strsplit(args[[i]], ",", fixed = TRUE)[[1]])
    } else if (startsWith(a, "--cell-type=")) {
      out$cell_types <- c(
        out$cell_types,
        strsplit(sub("^--cell-type=", "", a), ",", fixed = TRUE)[[1]]
      )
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
    "\n",
    "Options:\n",
    "  --config, -c     Site YAML\n",
    "  --cell-type, -t  Cell type (comma-separated list allowed)\n",
    "  --help, -h       Show help\n",
    sep = ""
  )
}
