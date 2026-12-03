if (!exists("%||%", mode = "function")) {
  `%||%` <- function(a, b) if (!is.null(a)) a else b
}

# Site-aware crew/mirai listen address for the targets master.
# Historical justification (Phase 2C Phoenix): nanonext::ip_addr()[1] selected a
# link-local 169.254.* NIC; remote Slurm workers could not dial the master.
# Prefer InfiniBand / Phoenix 10.34.* ranges. Manual override: POSTERIOR_HCA_CREW_HOST.
#
# Returns NULL to retain crew's package-default host selection (Pawsey / other sites).

resolve_crew_listen_host <- function(site = NULL) {
  env <- Sys.getenv("POSTERIOR_HCA_CREW_HOST", unset = "")
  if (nzchar(env)) {
    return(env)
  }

  site <- tolower(as.character(site %||% NA_character_)[[1]])
  if (!identical(site, "phoenix")) {
    # Pawsey and other HPC: use crew default until a site need is demonstrated.
    return(NULL)
  }

  ips <- tryCatch(nanonext::ip_addr(), error = function(e) character())
  if (!length(ips)) {
    return(NULL)
  }
  nm <- names(ips)
  if (!is.null(nm)) {
    ib <- grep("^ib", nm, value = TRUE)
    if (length(ib) && nzchar(ips[[ib[[1L]]]])) {
      return(unname(ips[[ib[[1L]]]]))
    }
  }
  keep <- !grepl("^169\\.254\\.", as.character(ips))
  ips2 <- ips[keep]
  if (!length(ips2)) {
    return(unname(ips[[1L]]))
  }
  for (pat in c("^10\\.34\\.41\\.", "^10\\.34\\.33\\.", "^10\\.34\\.")) {
    hit <- grepl(pat, as.character(ips2))
    if (any(hit)) {
      return(unname(ips2[[which(hit)[[1L]]]]))
    }
  }
  unname(ips2[[1L]])
}
