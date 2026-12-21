# vinkbram/turbo-ea — fork notes

This fork tracks [vincentmakes/turbo-ea](https://github.com/vincentmakes/turbo-ea)
and runs on Azure Container Apps (resource group `turboea-rg`). `VERSION` is
upstream's version: the fork adds no release numbers of its own, so the
"what's new" dialog keeps reading upstream's changelog.

## What the fork changes

| Area | Change | Files |
|---|---|---|
| Deployment | Container App spec (upstream's Bicep layout: nginx, frontend, backend and MCP sidecars, `/app/data` on Azure Files) with the fork's images and settings, and the script that applies it | `deploy/azure-container-apps/fork/` |
| Deployment | Rolls the four images to each published commit and waits for the new version | `.github/workflows/deploy-azure.yml` |
| Backend | `POSTGRES_SSL=true` makes asyncpg require TLS to the Flexible Server | `backend/app/config.py`, `backend/app/database.py` |
| Backend | Password policy: 8 characters with a letter and a digit (upstream: 10, an uppercase letter and a digit) | `backend/app/schemas/auth.py`, auth pages, `passwordRules.*` in every `auth.json` |
| Backend | The archive purge detaches children inside the purge set too, so a parent and child that expire together no longer block the loop | `backend/app/main.py`, `backend/tests/api/test_purge.py` |
| MCP | Email/password sign-in when the instance has no SSO (`/oauth/local-login`), and the nginx location that lets its redirect reach the client | `mcp-server/turbo_ea_mcp/oauth.py`, `server.py`, `Dockerfile` (edge nginx) |
| MCP | Tags: none of the fork's own any more. Upstream's `list_tag_groups`, `create_tag_groups` and `set_card_tags` (tag ids, not names) replaced them in 2.247.1 | — |
| MCP | Azure Blob document tools: `list_documents`, `read_document`, `upload_document` | `mcp-server/turbo_ea_mcp/blob_storage.py`, `server.py` |
| Docs | The three tools above in the tool tables and totals | `docs/admin/mcp.md` |

## Upgrading to a new upstream release

1. `git fetch upstream && git switch -c upgrade/<version> && git merge upstream/main`.
2. Resolve conflicts against the table above. Keep upstream's shape and re-apply
   the fork's change on top of it. Upstream's guard tests (MCP batch rule, tool
   counts in `docs/admin/mcp.md`, nginx header sets) point at anything missed.
3. `cd mcp-server && ruff check . && ruff format --check . && vulture && pytest`,
   `cd backend && ruff check . && ruff format --check .`; the database suites run
   in CI. The fork's MCP code must pass upstream's MCP lint gate too. On Windows,
   four MCP tests fail on plain upstream as well (child-process kill, HTML
   parser); CI on Linux is the judge.
4. Compare `deploy/azure-container-apps/main.bicep` with
   `deploy/azure-container-apps/fork/containerapp.yaml` and port changes to
   containers, env, probes or volumes.
5. Fast-forward `main` and push. *Publish Docker images to GHCR* builds
   `ghcr.io/vinkbram/turbo-ea/{backend,frontend,nginx,mcp-server}:sha-<short>`,
   then *Deploy to Azure Container Apps* rolls the app and waits for
   `/api/health` to report the new version. Check that the publish run
   started: the push of the 2.186.5 merge (349 upstream commits) created no
   workflow run at all, and the app stayed on 1.70.0 for seven weeks unnoticed.
   If none started, run *Publish Docker images to GHCR* by hand on `main`
   (Actions tab, or `POST /repos/vinkbram/turbo-ea/actions/workflows/docker-publish.yml/dispatches`).
6. If step 4 changed the spec, run
   `IMAGE_TAG=sha-<short> deploy/azure-container-apps/fork/apply.sh` once the
   images exist. It keeps the running secrets unless they are given in the
   environment. On Windows, run it from Git Bash with `PYTHON=python` (the
   `python3` there is the Microsoft Store alias).

## Runs without dedicated machines

The environment `turbo-ea-env` is a workload-profiles environment with only the
serverless **Consumption** profile, and the app runs on it
(`workloadProfileName: Consumption`): no dedicated profile, nothing billed
while idle beyond the one replica. The four sidecars together ask for 2 vCPU /
4 GiB (Consumption allows up to 4 vCPU / 8 GiB per app), what the 1.x single
container used. Keep the sum at a size Consumption offers when changing one
container's resources.

## Known limits

- Since 2.247.1 an MCP connection is a session in the database (upstream
  #1449), so a new revision no longer signs the claude.ai connector out. The
  backend and MCP containers must share the same `SECRET_KEY` (they do, through
  the `secret-key` secret). A sign-in in progress during a roll is still lost.
- Upstream's scheduled maintenance workflows (DAST, dependency bump, nightly
  mutation, GHCR stats) need upstream's secrets and fail on this fork. Disable
  them in the Actions tab if the failure mails get in the way.
