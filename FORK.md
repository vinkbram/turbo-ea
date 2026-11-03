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
| MCP | Tag tools: `list_tag_groups`, `assign_card_tags`, `create_tag_group`, `create_tags` | `mcp-server/turbo_ea_mcp/server.py`, `tests/test_tag_tools.py` |
| MCP | Azure Blob document tools: `list_documents`, `read_document`, `upload_document` | `mcp-server/turbo_ea_mcp/blob_storage.py`, `server.py` |
| Docs | The seven tools above in the tool tables and totals | `docs/admin/mcp.md` |

## Upgrading to a new upstream release

1. `git fetch upstream && git switch -c upgrade/<version> && git merge upstream/main`.
2. Resolve conflicts against the table above. Keep upstream's shape and re-apply
   the fork's change on top of it. Upstream's guard tests (MCP batch rule, tool
   counts in `docs/admin/mcp.md`, nginx header sets) point at anything missed.
3. `cd mcp-server && pytest`, `cd backend && ruff check . && ruff format --check .`;
   the database suites run in CI.
4. Compare `deploy/azure-container-apps/main.bicep` with
   `deploy/azure-container-apps/fork/containerapp.yaml` and port changes to
   containers, env, probes or volumes.
5. Fast-forward `main` and push. *Publish Docker images to GHCR* builds
   `ghcr.io/vinkbram/turbo-ea/{backend,frontend,nginx,mcp-server}:sha-<short>`,
   then *Deploy to Azure Container Apps* rolls the app and waits for
   `/api/health` to report the new version.
6. If step 4 changed the spec, run
   `IMAGE_TAG=sha-<short> deploy/azure-container-apps/fork/apply.sh` once the
   images exist. It keeps the running secrets unless they are given in the
   environment.

## Known limits

- MCP OAuth tokens are held in memory (upstream design), so every new revision
  signs MCP clients out. Reconnect the connector in claude.ai afterwards.
  Client registrations survive a restart now, because client ids are signed.
- Upstream's scheduled maintenance workflows (DAST, dependency bump, nightly
  mutation, GHCR stats) need upstream's secrets and fail on this fork. Disable
  them in the Actions tab if the failure mails get in the way.
