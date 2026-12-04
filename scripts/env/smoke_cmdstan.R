#!/usr/bin/env Rscript
# Minimal CmdStan compile + sample smoke (synthetic data). Phase 3B.2.
suppressPackageStartupMessages(library(cmdstanr))
cat("cmdstan_path=", cmdstan_path(), "\n", sep = "")
cat("cmdstan_version=", as.character(cmdstan_version()), "\n", sep = "")
code <- "
data { int<lower=0> N; vector[N] y; }
parameters { real mu; real<lower=0> sigma; }
model { y ~ normal(mu, sigma); }
"
f <- cmdstanr:::write_stan_file(code)
mod <- cmdstan_model(f)
fit <- mod$sample(
  data = list(N = 20L, y = rnorm(20)),
  chains = 2, parallel_chains = 2,
  iter_warmup = 50, iter_sampling = 50,
  refresh = 0, show_messages = FALSE
)
print(fit$summary(variables = c("mu", "sigma")))
cat("SMOKE_CMDSTAN_OK\n")
