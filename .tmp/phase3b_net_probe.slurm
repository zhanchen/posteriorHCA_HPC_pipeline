#!/bin/bash
#SBATCH -A saigencir003
#SBATCH --job-name=p3b_net
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=1G
#SBATCH --time=00:10:00
#SBATCH -p icelake
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase3b_net_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase3b_net_%j.err
set -x
hostname
date
echo '--- ssh :22 ---'
timeout 15 ssh -o BatchMode=yes -o ConnectTimeout=10 -T git@github.com 2>&1 | head -5 || true
echo '--- ssh :443 ---'
timeout 15 ssh -o BatchMode=yes -o ConnectTimeout=10 -p 443 -T git@ssh.github.com 2>&1 | head -5 || true
echo '--- https ---'
timeout 15 curl -sI https://github.com 2>&1 | head -5 || true
echo '--- git ls-remote via 443 config ---'
export GIT_SSH_COMMAND='ssh -o BatchMode=yes -p 443 -o ConnectTimeout=10'
timeout 20 git ls-remote git@ssh.github.com:zhanchen/posteriorHCA_registry.git HEAD 2>&1 | head -5 || true
echo DONE
