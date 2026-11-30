#!/bin/sh
# Delete everything bootstrap.sh and the deploys created for the hosted CRVR demo, so it costs
# nothing (see docs/deployment.md). Other resources in the project are left alone.
#
#   CONFIRM_TEARDOWN=delete-crvr sh infra/gcp/teardown.sh
#
# Irreversible: the database and the uploaded evidence are deleted. To bring the demo back, run
# bootstrap.sh, set the two repository variables again, and run the Deploy workflow.
set -eu

# shellcheck source=infra/gcp/config.sh
. "$(dirname "$0")/config.sh"

if [ "${CONFIRM_TEARDOWN:-}" != "delete-crvr" ]; then
  echo "This deletes the CRVR demo in ${PROJECT_ID}. Run with CONFIRM_TEARDOWN=delete-crvr." >&2
  exit 1
fi

step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
exists() { "$@" >/dev/null 2>&1; }
PROJECT_NUMBER=$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')

step "Database schedule"
for job in crvr-db-stop crvr-db-start; do
  exists gcloud scheduler jobs describe "$job" --location="$REGION" &&
    gcloud scheduler jobs delete "$job" --location="$REGION" --quiet
done

step "Custom domain mappings"
RUN_API="https://${REGION}-run.googleapis.com/apis/domains.cloudrun.com/v1/namespaces/${PROJECT_ID}"
TOKEN=$(gcloud auth print-access-token)
for domain in $(curl -fsS -H "Authorization: Bearer ${TOKEN}" "${RUN_API}/domainmappings" |
  python3 -c 'import json,sys; [print(m["metadata"]["name"]) for m in json.load(sys.stdin).get("items", []) if m["spec"]["routeName"] == sys.argv[1]]' "$SERVICE"); do
  curl -fsS -X DELETE -H "Authorization: Bearer ${TOKEN}" "${RUN_API}/domainmappings/${domain}" >/dev/null
  echo "  ${domain}"
done

step "Cloud Run service and job"
exists gcloud run services describe "$SERVICE" --region="$REGION" &&
  gcloud run services delete "$SERVICE" --region="$REGION" --quiet
exists gcloud run jobs describe "$JOB" --region="$REGION" &&
  gcloud run jobs delete "$JOB" --region="$REGION" --quiet

step "Cloud SQL: ${DB_INSTANCE}"
if exists gcloud sql instances describe "$DB_INSTANCE"; then
  gcloud sql instances patch "$DB_INSTANCE" --no-deletion-protection --quiet >/dev/null
  gcloud sql instances delete "$DB_INSTANCE" --quiet
fi

step "Secrets"
for secret in crvr-database-url crvr-jwt-secret crvr-demo-password crvr-openrouter-api-key; do
  exists gcloud secrets describe "$secret" && gcloud secrets delete "$secret" --quiet
done

step "Evidence bucket: gs://${BUCKET}"
if exists gcloud storage buckets describe "gs://${BUCKET}"; then
  # An unlocked retention policy can be removed; a locked one cannot, and the delete then fails.
  gcloud storage buckets update "gs://${BUCKET}" --clear-retention-period --clear-soft-delete
  gcloud storage rm --recursive "gs://${BUCKET}" --quiet 2>/dev/null ||
    gcloud storage buckets delete "gs://${BUCKET}" --quiet
fi

step "Artifact Registry: ${AR_REPO}"
exists gcloud artifacts repositories describe "$AR_REPO" --location="$REGION" &&
  gcloud artifacts repositories delete "$AR_REPO" --location="$REGION" --quiet

step "GitHub keyless sign-in"
exists gcloud iam workload-identity-pools describe github --location=global &&
  gcloud iam workload-identity-pools delete github --location=global --quiet

step "Service accounts (project roles first, so no dangling bindings remain)"
for sa in "$RUN_SA" "$DEPLOY_SA" "$SCHEDULER_SA"; do
  for role in $(gcloud projects get-iam-policy "$PROJECT_ID" --flatten='bindings[].members' \
    --filter="bindings.members=serviceAccount:${sa}" --format='value(bindings.role)'); do
    gcloud projects remove-iam-policy-binding "$PROJECT_ID" --member="serviceAccount:${sa}" \
      --role="$role" --condition=None --quiet >/dev/null
  done
  exists gcloud iam service-accounts describe "$sa" &&
    gcloud iam service-accounts delete "$sa" --quiet
done

step "Budget alert"
BILLING_ACCOUNT=$(gcloud billing projects describe "$PROJECT_ID" \
  --format='value(billingAccountName)' | sed 's|billingAccounts/||')
for budget in $(gcloud billing budgets list --billing-account="$BILLING_ACCOUNT" \
  --filter="displayName='CRVR demo'" --format='value(name)'); do
  gcloud billing budgets delete "$budget" --quiet
done

step "Done (project ${PROJECT_NUMBER}). Also remove the GitHub repository variables:"
echo "  gh variable delete GCP_WIF_PROVIDER && gh variable delete GCP_DEPLOYER_SA"
