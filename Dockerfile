# Durable remote-dev image: pi + omp + opencode behind one $PORT.
# State (sessions, auth, config) lives under $HOME; on Render, point HOME
# at the persistent disk mount (/data/home) so everything survives deploys.
#
# Pinned to the versions verified locally 2026-12-15:
#   pi       @earendil-works/pi-coding-agent@1.10.0   (npm, needs Node >=22.19)
#   omp      v19.6.1 binary via omp.sh/install        (326 MB Bun-compiled ELF)
#   opencode @opencode/cli@2.5.1                      (npm; native serve+web)
FROM node:24-bookworm-slim

ARG PI_VERSION=1.10.0
ARG OPENCODE_VERSION=2.5.1
ARG OMP_VERSION=v19.6.1
ARG TTYD_VERSION=1.7.7

# Runtime tools the agents shell out to + ttyd (browser terminal for the
# TUI-only agents) + tmux (survive browser disconnects inside ttyd).
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
 bash ca-certificates curl git ripgrep tmux \
 && rm -rf /var/lib/apt/lists/*

# ttyd (browser terminal; not packaged in bookworm, so grab the static binary)
RUN curl -fsSL -o /usr/local/bin/ttyd \
 "https://github.com/tsl0922/ttyd/releases/download/${TTYD_VERSION}/ttyd.x86_64" \
 && chmod +x /usr/local/bin/ttyd \
 && ttyd --version

# pi (official container recipe: docs/containerization.md in the package)
RUN npm install -g --ignore-scripts "@earendil-works/pi-coding-agent@${PI_VERSION}" \
 && npm cache clean --force

# opencode (v2 line: `opencode serve` = API + web UI on one port)
# postinstall materializes the native launcher (the stub errors without it)
RUN npm install -g "@opencode/cli@${OPENCODE_VERSION}" \
 && npm cache clean --force \
 && opencode --version

# omp (single static binary; no Node needed at runtime)
ENV PI_INSTALL_DIR=/usr/local/bin
RUN curl -fsSL https://omp.sh/install | sh -s -- --binary --ref "${OMP_VERSION}" \
 && omp --version

# Unprivileged user; HOME is the persistence knob.
RUN groupadd dev \
 && useradd -m -g dev -s /bin/bash dev
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh \
 && mkdir -p /data/workspace /data/home \
 && chown -R dev:dev /data /home/dev

ENV HOME=/data/home \
 AGENT_MODE=opencode \
 PORT=10000
WORKDIR /data/workspace
USER dev
EXPOSE 10000
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
