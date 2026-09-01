# posteriorHCA HPC pipeline

HPC workflow scripts for running posteriorHCA `targets` pipelines on the Adelaide HPC cluster.

## Contents

- `dynamic_tar_script.R` — main targets pipeline definition (per cell type)
- `batch_run.R` — batch submission driver
- `functions/` — helper scripts for covariate editing, brms/tar fitting, and watchdog monitoring

## Usage

Source `batch_run.R` or `dynamic_tar_script.R` from your HPC job driver after setting `cur_ct` (current cell type) in the global environment.
