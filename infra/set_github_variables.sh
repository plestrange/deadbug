#!/usr/bin/env bash
# Give the GitHub Actions deploys their settings, as repository variables (not secrets: none
# of them is a credential). Run after a Terraform apply that changes the outputs, or after
# rebuilding app/prod.json. Needs gh (signed in) and terraform (initialised here).
set -euo pipefail
cd "$(dirname "$0")"

out() { terraform output -raw "$1"; }
repository=$(out image_repository)
prod_config=../app/prod.json
[[ -f $prod_config ]] || ../app/tool/make_prod_config.sh

gh variable set WIF_PROVIDER --body "$(out github_workload_identity_provider)"
gh variable set DEPLOYER --body "$(out github_deployer)"
gh variable set IMAGE_REPOSITORY --body "$repository"
gh variable set GCP_PROJECT --body "$(cut -d/ -f2 <<<"$repository")"
gh variable set API_URL --body "$(out api_url)"
gh variable set BACKUP_BUCKET --body "$(out backup_bucket)"
gh variable set PROD_CONFIG < "$prod_config"
