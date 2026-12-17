# The image Vetra Labs runs a project's environments from: the project's cli
# host (its Switchboard and the Connect that proxies it), as
# <registry>/<project>/cli:<version>.
#
# Built by the release workflow from the project's folder, after it built the
# project on the runner (Connect's build needs more memory than a Docker build
# on a runner has):
#
#   docker build -f <this file> --build-context shared=<this folder> \
#     --build-arg PACKAGE_MANAGER=pnpm|npm [--build-arg PNPM_VERSION=<v>] <project>
#
# The ignore file beside it (cli.Dockerfile.dockerignore) lets the runner's
# dist/ and .ph/connect-build into the context and keeps installs, local stores
# and secrets out.
ARG NODE_VERSION=24
FROM node:${NODE_VERSION}-bookworm-slim AS base
ENV CI=true
WORKDIR /app

FROM base AS build
ARG PACKAGE_MANAGER=pnpm
# Empty: the version package.json names (packageManager).
ARG PNPM_VERSION=
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 make g++ ca-certificates \
 && rm -rf /var/lib/apt/lists/*
COPY package.json pnpm-lock.yaml* pnpm-workspace.yaml* package-lock.json* .npmrc* ./
RUN case "$PACKAGE_MANAGER" in \
      pnpm) \
        spec=${PNPM_VERSION:+pnpm@$PNPM_VERSION}; \
        [ -n "$spec" ] || spec=$(node -p "(require('./package.json').packageManager || '').split('+')[0]"); \
        case "$spec" in pnpm@*) ;; *) echo "No pnpm version: set PNPM_VERSION or packageManager." >&2; exit 1 ;; esac; \
        npm install -g "$spec" && npm cache clean --force \
        && pnpm install --frozen-lockfile ;; \
      npm) npm ci ;; \
      *) echo "PACKAGE_MANAGER is pnpm or npm, not '$PACKAGE_MANAGER'." >&2; exit 1 ;; \
    esac
COPY . .
RUN if [ -d .ph/connect-build ] && [ -d dist/node ]; then \
      echo "prebuilt: dist/ and .ph/connect-build taken from the context"; \
    else \
      NODE_ENV=production node_modules/.bin/ph-cli run cli build; \
    fi

FROM base AS runtime
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates tini \
 && rm -rf /var/lib/apt/lists/*
COPY --from=build --chown=node:node /app /app
# PH_USER_DATA_DIR moves what the Switchboard keeps outside its database (its
# identity key pair) onto the volume.
ENV NODE_ENV=production \
    PH_HOST=cli \
    PH_USER_DATA_DIR=/data
RUN mkdir -p /data && chown node:node /data
VOLUME ["/data"]
USER node
EXPOSE 6540
# tini forwards SIGTERM to ph-cli, which stops the members in order.
COPY --from=shared --chmod=755 docker-entrypoint.sh /usr/local/bin/env-host
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/env-host"]
