#!/usr/bin/env bash
# Builds every Lambda and ships its code.
#
#   scripts/deploy-lambdas.sh                 build, then update the code of the deployed functions
#   scripts/deploy-lambdas.sh --upload <bkt>  build, then only upload <service>.zip files to an S3 bucket
#                                             (needed once, before the first `terraform apply`)
#   scripts/deploy-lambdas.sh --package       only build the zips into .artifacts/; touches nothing in AWS
#
# With LAMBDA_PREBUILT=1 the first two modes ship the zips that --package left in .artifacts/ instead of
# building again. CI uses this so that no dependency code runs while the AWS credentials are present.
#
# Uses whatever AWS credentials are active in the shell or the CI job.
set -euo pipefail

prefix="${LAMBDA_PREFIX:-event-quest-production}"
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/.artifacts"
mode="deploy"
upload_bucket=""
case "${1:-}" in
  --upload) mode="upload"; upload_bucket="${2:?Usage: deploy-lambdas.sh --upload <bucket>}" ;;
  --package) mode="package" ;;
  "") ;;
  *) echo "Unknown option: $1" >&2; exit 1 ;;
esac

cd "$root"
if [ "${LAMBDA_PREBUILT:-}" != "1" ] || [ "$mode" = "package" ]; then
  pnpm install --frozen-lockfile
  # The trailing dots also build the workspace packages the services depend on.
  pnpm --filter "./services/*..." build

  rm -rf "$out"
  mkdir -p "$out"
  for bundle in services/*/dist/index.js; do
    name="$(basename "$(dirname "$(dirname "$bundle")")")"
    zip --junk-paths --quiet "$out/$name.zip" "$bundle"
  done
fi
[ "$mode" = "package" ] && { echo "packaged $(ls "$out" | wc -l | tr -d ' ') functions into .artifacts/"; exit 0; }

shopt -s nullglob
archives=("$out"/*.zip)
[ "${#archives[@]}" -gt 0 ] || { echo "No Lambda zips in $out. Run scripts/deploy-lambdas.sh --package first." >&2; exit 1; }

for archive in "${archives[@]}"; do
  name="$(basename "$archive" .zip)"
  if [ "$mode" = "upload" ]; then
    aws s3 cp --only-show-errors "$archive" "s3://$upload_bucket/$name.zip"
    echo "uploaded $name.zip"
  else
    aws lambda update-function-code --function-name "$prefix-$name" --zip-file "fileb://$archive" --query LastModified --output text
    aws lambda wait function-updated --function-name "$prefix-$name"
    echo "deployed $prefix-$name"
  fi
done
