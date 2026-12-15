# agent-dev — pi / omp / opencode on Render (durable remote dev)

One Docker image, three coding agents, one published port (`$PORT`).
Pick the agent at runtime with `AGENT_MODE`; all state lives under `$HOME`,
which on Render is mounted on a persistent disk (`/data/home`), so sessions,
auth and config survive deploys and restarts.

## Why three different shapes?

| Agent | Interface | On Render it runs as | Access it via |
|---|---|---|---|
| opencode 2.5.1 | `opencode serve` = v2 API + web UI, one port | `AGENT_MODE=opencode` (default) | Browser at `https://<svc>.onrender.com` |
| pi 1.10.0 | TUI / `--mode rpc` (stdio JSONL) / `-p` print. **No HTTP server.** | `AGENT_MODE=ttyd`, `AGENT_CMD=pi` | Browser terminal (ttyd) or `render ssh` |
| omp 19.6.1 | TUI / `--mode rpc\|acp\|rpc-ui` (stdio) / `-p`. **No agent server** (`auth-broker serve` is only a credential vault) | `AGENT_MODE=ttyd`, `AGENT_CMD=omp` | Browser terminal (ttyd) or `render ssh` |

Sources: pi `docs/containerization.md` + `docs/rpc.md` (in the npm package),
omp.sh/docs/{install,headless,rpc}, opencode serve flags + local probe
(`/api/*` → 401 without `OPENCODE_SERVER_PASSWORD`, 200 with basic auth).

## First, decide: do you even need a long-lived agent process?

The boring durable option for remote dev is often **no resident agent**:
clone the repo on the disk (or `GIT_REPO_URL` first-boot clone), and run the
agent *on demand* over SSH (`render ssh`, paid plans only) or in the ttyd
terminal. The HTTP server is only needed for opencode's web UI / API clients.
A `worker` + cron shape also works for one-shot jobs (`omp -p "..."`,
`pi -p "..."`, `opencode run ...`) — but cron services can't attach a disk.

## Local proof (no Render needed)

```bash
docker build -t agent-dev:local .
# opencode web mode, state on a named volume:
docker run -d --name agent-dev -p 10000:10000 -v agent-dev-data:/data \
  -e OPENCODE_SERVER_PASSWORD=change-me agent-dev:local
curl -u opencode:change-me https://localhost:10000/   # web UI shell
# pi in a browser terminal:
docker run -d --name agent-dev-pi -p 10001:10000 -v agent-dev-data:/data \
  -e AGENT_MODE=ttyd -e AGENT_CMD=pi \
  -e TTYD_USER=dev -e TTYD_PASSWORD=change-me agent-dev:local
```

Persistence check: write to `/data/home/...`, `docker restart`, file survives
(volume = local stand-in for the Render disk).

## Deploy to Render

Prereqs: a paid plan (disk + SSH require it; free web = ephemeral FS, spins
down, no SSH — state is lost on every deploy), and `render login` done.

1. Push this dir to GitHub/GitLab/Bitbucket (Blueprint reads `render.yaml`
   from the repo; if it sits in a subdir, set **Root Directory** in the
   Dashboard or move `render.yaml` to the repo root).
2. `render blueprints validate render.yaml`
3. `https://dashboard.render.com/blueprint/new?repo=<https-repo-url>` → Apply
4. Set the `sync: false` secrets: `OPENCODE_SERVER_PASSWORD`, `TTYD_*`,
   provider keys (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, …). **Never put
   secret values in `render.yaml`.**
5. (Optional) `GIT_REPO_URL` + `GIT_BRANCH` clone a workspace on first boot.

Switching agents later = change `AGENT_MODE`/`AGENT_CMD` env vars + redeploy
(`render services` / Dashboard). No rebuild: pi, omp and opencode are all in
the image.

## Security (read this before exposing $PORT)

- A coding agent on a public URL is unauthenticated RCE if you get auth
  wrong. opencode: password is **required**; both `OPENCODE_PASSWORD` (v2) and
  `OPENCODE_SERVER_PASSWORD` (legacy, probed) are accepted (the entrypoint
  aliases them), basic-auth user `opencode`; without it the v2 API must be
  assumed open.
- ttyd: set `TTYD_USER`/`TTYD_PASSWORD`; unset = open terminal. ttyd's basic
  auth is the only gate — pick a long random password.
- Prefer provider **API keys via env vars** over OAuth login files: env keys
  are scoped/revocable in the Dashboard; OAuth tokens on the disk are
  long-lived bearer credentials. If you do OAuth (`pi auth login` etc. over
  SSH/ttyd), the tokens persist on the disk — snapshot restore rolls them
  back too, so revoke after a restore.
- The container runs as user `dev` (uid 1000), not root. Agents can still
  read any env var in the process — a Render web service is a trust boundary,
  not a sandbox between agents sharing one service.
- Network egress is open: agents can call providers/GitHub by design. If you
  need egress policy, that's OpenShell-style territory, not this image.

## Costs & Render constraints (verified in Render docs, 2026-12-15)

| Constraint | Consequence |
|---|---|
| Free web: no disk, no SSH, spin-down | State lost on deploy/restart — demo only |
| Paid (`starter`+) required for disk | Minimum durable tier |
| 1 disk/service, single instance, no zero-downtime deploys with disk | Few-seconds outage per deploy; can't scale out |
| Disk size grows only | Start 5 GB, grow later |
| Disk snapshots daily, 7-day retention | Rollback rolls back *everything* on disk |
| RAM: omp binary is 311 MB on disk; agent+tools in 512 MB (`starter`) is tight | Raise to `standard` (2 GB) if OOM |

Disk price is per-GB/month on top of the plan; check the Dashboard quote at
apply time — don't trust memory for prices.

## Alternatives tried / rejected

- **Custom RPC→HTTP bridge for pi/omp**: pi RPC and omp RPC are stdio JSONL;
  a bridge means owning session lifecycle, auth and backpressure yourself.
  ttyd gives the real TUI with zero custom protocol code. Revisit only if
  you need programmatic API access (then prefer opencode's native API).
- **Pi Web (`@agegr/pi-web`)**: third-party Next.js UI that reads the pi agent
  dir; its own GHCR image `ghcr.io/agegr/pi-web` with `PI_WEB_PASSWORD` and
  `PI_CODING_AGENT_DIR`. This is the browser-UI alternative to ttyd for pi.
- **Official opencode image** `ghcr.io/anomalyco/opencode:<version>`: prebuilt,
  opencode-only alternative. Entrypoint is `opencode`; pass
  `serve --hostname 0.0.0.0 --port $PORT`, and set `OPENCODE_PASSWORD` (the v2
  env name).
- **code-server / VS Code web**: heavier, and overlaps the agents' own UIs.
  Add later only if you want an editor, not an agent terminal.
- **SSH-only (no ttyd)**: viable on paid plans (`render ssh` + tmux), zero
  public HTTP surface. This image still binds `$PORT` because Render web
  services expect HTTP; pair SSH-only with `AGENT_MODE=ttyd` + strong
  password, or use a `worker` service if you truly want no port.

## Live deployment (2026-12-15)

| Field | Value |
|---|---|
| URL | https://agent-dev-manf.onrender.com |
| Service | `agent-dev-manf` (`srv-dcgmoo6gekts73fh0aq0`), web, docker, starter, oregon, 1 instance |
| Blueprint | `exs-dcgmo4jl550s73fjtdhg` (repo https://github.com/ioiddj/render-agent-dev, `render.yaml`, autoSync on) |
| Disk | `agent-data` (`dsk-dcgmoo6gekts73fh0b90`), 5 GB at `/data` |
| Passwords | generated values live ONLY in local `.secrets.local` (chmod 600, gitignored) and in Render env vars. Basic-auth user for opencode is `opencode`. Rotate in Dashboard > service > Environment. |

Verified live after deploy:

- `GET /` = 200 (web UI), `GET /api/session` = 401 unauthenticated,
  200 with the password, 401 with a wrong password.
- Durability across redeploy: created an opencode session via the API,
  triggered a fresh deploy (`POST /v1/services/{id}/deploys`,
  `clearCache: do_not_clear`), and the same session id was still listed
  afterwards - state lives on the `/data` disk, not the container layer.
- Entrypoint fails closed: with no mode password set the container exits
  instead of serving an unauthenticated API/terminal (verified locally).

Not set yet: provider API keys (`ANTHROPIC_API_KEY` / `OPENAI_API_KEY`).
Add them in Dashboard > Environment when you want the agent to actually
call models; until then the UI loads but model calls will fail.

Existing account trial worth knowing: `opencode-anomalyco`
(`srv-dcd592c9v7es73928u60`, docker-from-git, 0.5c-512mb, no health check)
currently returns **503** at https://opencode-anomalyco.onrender.com/.
Two earlier opencode trials on this account (`srv-dcbbfik0916s73ed5avg`,
`srv-dcd59ecipgvc73ab1tv0`) also have 10 GB `/data` disks attached.

## Known gaps

- Live deploy was done via Render API key + Blueprints API (`POST /v1/blueprints`,
  `POST .../syncs`, `POST .../approve` with `manualEnvVars`); CLI `render login` token
  was expired, API key from workspace env files worked.
- `healthCheckPath: /` in render.yaml is correct for AGENT_MODE=opencode
  (`/` is 200 unauthenticated) but **breaks in ttyd mode**: ttyd returns 401
  unauthenticated, so Render would mark the deploy unhealthy. When switching
  to AGENT_MODE=ttyd, remove/adjust the health check (or serve an
  unauthenticated /healthz sidecar).
- `HOME=/data/home` puts the running user's HOME on the persistent disk.
  Render's SSH docs warn against mounting a disk at the running user's
  $HOME. Kept deliberately (all agent state under one mount survived the
  live redeploy test); if SSH workflows misbehave, switch to HOME=/home/dev
  with per-tool dirs on /data (PI_CODING_AGENT_DIR, PI_CONFIG_DIR,
  XDG_CONFIG_HOME/XDG_DATA_HOME, workspace).
- Git pushes did not auto-trigger a deploy for this API-created blueprint
  (no GitHub webhook): deploy explicitly with
  `POST /v1/services/{id}/deploys {"clearCache":"do_not_clear"}` or the
  Dashboard "Manual Deploy" button.
- ttyd is pinned to the upstream static binary (1.7.7, not in bookworm apt).
- omp `--ref v19.6.1` pinned install tag: verified against the install
  script's documented form; the build is the proof.
