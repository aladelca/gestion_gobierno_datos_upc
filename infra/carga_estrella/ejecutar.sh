#!/bin/sh
# Terraform inicia el job y registra la carga solo cuando Glue confirma su éxito.
set -eu
run_id=$(aws glue start-job-run --job-name "$GLUE_JOB" --query JobRunId --output text)
echo "$GLUE_JOB ($run_id)"
while true; do
  estado=$(aws glue get-job-run --job-name "$GLUE_JOB" --run-id "$run_id" \
    --query JobRun.JobRunState --output text)
  case "$estado" in
    SUCCEEDED) exit 0 ;;
    STARTING|RUNNING|WAITING|STOPPING) sleep 20 ;;
    *)
      echo "$GLUE_JOB terminó en $estado" >&2
      aws glue get-job-run --job-name "$GLUE_JOB" --run-id "$run_id" \
        --query JobRun.ErrorMessage --output text >&2
      exit 1 ;;
  esac
done
