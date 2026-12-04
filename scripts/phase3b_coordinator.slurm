#!/bin/bash
#SBATCH -A saigencir003
#SBATCH --job-name=p3b_coord_deprecated
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=1G
#SBATCH --time=00:05:00
#SBATCH -p icelake
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase3b_coord_deprecated_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase3b_coord_deprecated_%j.err

# DEPRECATED (Phase 3B.1): coordinators must run on a GitHub-enabled control node.
# Use: bash scripts/phase3b_prepare_and_submit.sh
# Offline compute jobs: scripts/phase3b_dummy_compute.slurm (submitted by distributed_run.R)

echo "ERROR: phase3b_coordinator.slurm is deprecated under control/compute separation." >&2
echo "Run distributed_run.R on a login/workflow node with GitHub egress." >&2
exit 2
