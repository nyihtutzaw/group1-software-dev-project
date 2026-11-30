# Deployment — hosted class demo on Google Cloud

> Runbook for people and AI agents. **Owner:** Nyi Htut Zaw (lead), Put Thitisawat (helps).
> Decision record: [ADR 0008](decisions/0008-cloud-run-class-demo.md).

> **Status: torn down on 2026-11-30** after the class presentation. Nothing CRVR runs on
> Google Cloud and nothing is billed; `crvr.zaw27.com` no longer resolves to the app. CI skips
> the deploy job while the `GCP_WIF_PROVIDER` repository variable is unset. To bring it back,
> see [Bring it back](#bring-it-back--or-take-it-down-again). Everything below describes the demo
> as it ran.

There is **one environment**: a public demo for the class presentation and for the professor to
test online. It runs as production (Secure cookie, strong JWT secret, no auto-reload) with
`DEMO_MODE=true`, so the demo accounts and sample data exist — but with a **private** demo
password, not the public `crvr-demo`.

## What runs where

```
push to main ─► CI: backend · frontend · agent-skills ─► deploy job (keyless sign-in, main only)
                         1. build infra/cloudrun/Dockerfile → Artifact Registry (tag = git SHA)
                         2. start the database if it is stopped
                         3. Cloud Run job "crvr-tasks": alembic upgrade + demo seed
                         4. Cloud Run service "crvr": the new image
                         5. stop the database again if it is closing time

Browser ─► Cloud Run "crvr" (FastAPI: /api/* + the built React app on the same origin)
              ├─► Cloud SQL "crvr-db" (PostgreSQL 17 + PostGIS, db-f1-micro)
              └─► gs://zaw-personal-project-crvr-evidence (mounted at /data/evidence)
Secrets (Secret Manager): crvr-database-url · crvr-jwt-secret · crvr-demo-password ·
                          crvr-openrouter-api-key (System › Assistant)
```

The deploy is the last job of CI (`ci.yml` calls `deploy.yml`), so the commit on `main` is only
fully green once the new version is live: a yellow `deploy / deploy` check means it is still
rolling out (~3 min after the tests). On `main` a newer push waits for the running CI instead of
cancelling it, so a deploy is never cut off halfway.

| | Setting | Why |
|---|---|---|
| Project / region | `zaw-personal-project` / `asia-southeast1` (Singapore) | nearest to Thailand |
| Cloud Run | 0–1 instances, 1 vCPU, 512 MiB, CPU only during requests | ~free; first visit after idle takes a few seconds |
| Cloud SQL | `db-f1-micro`, 10 GB SSD, 3 backups, deletion protection | the only real cost |
| Overnight | database **stopped 23:00–06:00 Bangkok time** (Cloud Scheduler) | saves ~30% of the database cost |
| Images | keep the newest 3 | stays inside the free 0.5 GB |
| Budget alert | ฿500/month, e-mails at 50/90/100% | alerts only — it does not stop spending |

All names are in `infra/gcp/config.sh`.

## Cost (estimate)

About **฿300–370 / US$9–11 a month**, almost all Cloud SQL (≈ ฿300 running 17 h/day + ≈ ฿70
storage). Cloud Run, the bucket, Artifact Registry, Secret Manager and Scheduler stay within
their free tiers at class-demo traffic. The *System › Assistant* page pays OpenRouter per question
(~US$0.004 each, capped by the key's own spending limit on openrouter.ai). GitHub Actions is free (public repo). A stopped Cloud SQL
instance may still be billed a little for its IP address — check **Billing → Reports** after the
first week.

## Everyday use

| I want to… | GitHub (browser/phone) | Terminal |
|---|---|---|
| Deploy | merge to `main`; live when the commit's `deploy / deploy` check is green (~7 min). Redeploy: Actions → **Deploy** → Run | — |
| See if it is on | Actions → **Demo power** → `status` | `sh infra/gcp/power.sh status` |
| Turn the database on now | **Demo power** → `on` | `sh infra/gcp/power.sh on` |
| Turn it off now | **Demo power** → `off` | `sh infra/gcp/power.sh off` |
| Keep it on all night (late demo/grading) | **Demo power** → `hold`, later `auto` | `power.sh hold` / `power.sh auto` |
| Keep it off for days (holidays) | `off`, then `hold` | `power.sh off && power.sh hold` |
| Start the live demo from scratch | In the app as admin: **System › Demo data** → *Reset to live demo start*, type `RESET` | — |
| Restore clean sample data | **System › Demo data** → *Reset to full sample data* (or Actions → **Reset demo data**, type `reset`) | — |
| Get the demo password | — | `gcloud secrets versions access latest --secret=crvr-demo-password` |
| Change the Assistant's OpenRouter key | — | `printf %s "$KEY" \| gcloud secrets versions add crvr-openrouter-api-key --data-file=-`, then redeploy |

- The 06:00 start also undoes a manual `off`; use `hold` to keep it off.
- While the database is stopped the site still loads but every action shows *"CRVR is closed
  from 23:00 to 06:00 (Bangkok time)…"* (HTTP 503).
- Terminal commands need gcloud signed in as a project member (`gcloud config configurations
  activate <your config>`); the scripts always target `zaw-personal-project` regardless.

## Giving the professor access

Send the URL. The hosted sign-in page lists the demo accounts (`developer@`, `developer2@`,
`verifier@`, `staff@`, `buyer@`, `admin@crvr.local`) with one-click sign-in, so no password needs
to be handed out. Mention the 23:00–06:00 closed hours, or run `hold` during the grading week.

Changing the password: add a new version of `crvr-demo-password` in Secret Manager, then run
**Reset demo data** (existing accounts keep the password they were created with).

## One-time setup (already done once — for reference or a new project)

1. A Google account that owns a project with billing, and a separate gcloud configuration:
   `gcloud config configurations create crvr && gcloud auth login && gcloud config set project …`
2. Edit `infra/gcp/config.sh` if the project, region or repository differ.
3. `sh infra/gcp/bootstrap.sh` (~10 min, mostly Cloud SQL). Re-runnable.
4. Set the two repository variables it prints (`GCP_WIF_PROVIDER`, `GCP_DEPLOYER_SA`) with
   `gh variable set …` or GitHub → Settings → Secrets and variables → Actions → Variables.
5. Run Actions → **Deploy**.

No service-account keys exist: GitHub Actions signs in through Workload Identity Federation,
which only trusts workflows running on `main` of `nyihtutzaw/group1-software-dev-project`.

## Custom domain — https://crvr.zaw27.com

Set up 2026-11-19 (free Cloud Run domain mapping, Google-managed HTTPS certificate). The service
also stays reachable at https://crvr-icik34im6a-as.a.run.app.

| Where | Record |
|---|---|
| Namecheap → `zaw27.com` → Advanced DNS | TXT `@` = `google-site-verification=…` (keeps the domain verified — do not delete) |
| | CNAME `crvr` → `ghs.googlehosted.com.` |
| Google Search Console | `zaw27.com` verified by the project owner's Google account |

To recreate the mapping (the `gcloud beta run domain-mappings` command does the same, but needs the
beta component):

```bash
curl -X POST -H "Authorization: Bearer $(gcloud auth print-access-token)" \
  -H "Content-Type: application/json" \
  https://asia-southeast1-run.googleapis.com/apis/domains.cloudrun.com/v1/namespaces/zaw-personal-project/domainmappings \
  -d '{"apiVersion":"domains.cloudrun.com/v1","kind":"DomainMapping",
       "metadata":{"name":"crvr.zaw27.com","namespace":"zaw-personal-project"},
       "spec":{"routeName":"crvr","certificateMode":"AUTOMATIC"}}'
```

## Bring it back — or take it down again

- **Down:** `CONFIRM_TEARDOWN=delete-crvr sh infra/gcp/teardown.sh`, then
  `gh variable delete GCP_WIF_PROVIDER && gh variable delete GCP_DEPLOYER_SA`. Deletes the
  database (demo data only), service, job, images, evidence bucket, secrets, schedule, domain
  mapping, service accounts, keyless sign-in and budget; other resources in the project are kept.
- **Up (~15 min):** recreate the OpenRouter secret by hand (see bootstrap.sh), run
  `sh infra/gcp/bootstrap.sh`, set the two repository variables it prints, run Actions →
  **Deploy**, then recreate the domain mapping (above). The Namecheap CNAME can stay.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Site says "closed" in the daytime | database starting (wait 2 min) or stopped: **Demo power** → `status` / `on` |
| Deploy fails at "Job crvr-tasks" | Cloud Run → Jobs → crvr-tasks → logs (usually a migration) |
| Deploy fails at sign-in to Google | repository variables missing/wrong, or the run was not on `main` |
| Can't sign in with a demo account | click the account on the sign-in page (the password is the private one, not `crvr-demo`); after 5 failures wait 15 min |

## Progress log

### 2026-11-19 · chore/deploy-cloud-run
- Decided with the team lead (Zaw): cheapest setup, one environment with sample data, Cloud SQL
  stopped overnight, private demo password, deploy on every merge to `main`, domain later.
- App: `DEMO_MODE`, private `DEMO_PASSWORD`, `FORWARDED_IP_HOPS` for the real client IP behind
  Cloud Run, FastAPI serves the built frontend (`STATIC_DIR`), 503 when the database is down.
- Infra: production Dockerfile, migrate/seed/reset job, bootstrap/deploy/power scripts, Deploy /
  Demo power / Reset demo data workflows. Production image tested locally against PostGIS.
- Bootstrap run on `zaw-personal-project`; repository variables set. Fixed two issues found on
  the way: Cloud Scheduler cannot send PATCH (now POST + `X-HTTP-Method-Override`), and the
  generated demo password had a trailing newline (stripped; Settings also strips it).
- First deploy done from a laptop (the workflow only runs from `main`): live at
  https://crvr-icik34im6a-as.a.run.app. Smoke-tested: all six demo accounts sign in with the
  private password and `crvr-demo` is rejected; evidence upload lands in the bucket and downloads
  intact; the security log records the real client IP and ignores a forged one; the reset job
  works on Cloud SQL; the 06:00 start job returns 200.
- Domain: verified `zaw27.com`, added the TXT + CNAME records in Namecheap, mapped
  `crvr.zaw27.com` to the service.
- Next: merge this PR so later deploys run from GitHub Actions.

### 2026-11-19 · chore/deploy-in-ci
- The green check on a `main` commit only covered CI, while the deploy ran as a separate
  workflow 3 minutes later, so "green" looked like "deployed" when it was not. The deploy is now
  the last job of CI (`deploy.yml` became a reusable workflow, still runnable by hand), and CI on
  `main` queues instead of cancelling so a rollout is never interrupted.

### 2026-11-30 · chore/teardown-cloud-demo
- Presentation done: Zaw asked to take the demo down. Ran `infra/gcp/teardown.sh` (new) on
  `zaw-personal-project`; verified no CRVR service, job, database, bucket, image repository,
  secret, schedule or service account remains, and both URLs return 404. The project's unrelated
  resources were left alone. Removed the two repository variables; the CI deploy job now skips
  when they are missing.
