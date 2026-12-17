# Stage 1: Build the React application from the frontend repo
FROM node:22-alpine AS build

RUN apk add --no-cache git

WORKDIR /app

# Choose which SimpleSuite frontend to build
ARG FRONTEND_APP=simplebudget
# Optional branch or tag to build. Defaults to the repository default branch.
ARG FRONTEND_GIT_REF
# Deprecated alias for FRONTEND_GIT_REF (simpleHome only).
ARG SIMPLEHOME_GIT_REF

# Clone the appropriate frontend source
RUN case "$FRONTEND_APP" in \
      simplebudget|simpletracker|simplehome) ;; \
      *) echo "Unknown frontend: $FRONTEND_APP" >&2; exit 1 ;; \
    esac; \
    ref="${FRONTEND_GIT_REF:-}"; \
    if [ -z "$ref" ] && [ "$FRONTEND_APP" = "simplehome" ]; then ref="${SIMPLEHOME_GIT_REF:-}"; fi; \
    if [ -n "$ref" ]; then set -- --branch "$ref"; else set --; fi; \
    git clone --depth 1 "$@" "https://github.com/simplesuite/$FRONTEND_APP.git" .

# Install dependencies and build into /out.
# simpleTracker is a pnpm monorepo; the other apps use npm. simpleBudget
# outputs to build/, the others to dist/.
RUN if [ "$FRONTEND_APP" = "simpletracker" ]; then \
      corepack enable && \
      pnpm install --frozen-lockfile && \
      pnpm --filter @simpletracker/web build && \
      cp -r apps/web/dist /out; \
    else \
      npm ci && npm run build && \
      if [ -d build ]; then cp -r build /out; else cp -r dist /out; fi; \
    fi

# Stage 2: Serve with Caddy
FROM caddy:2-alpine

# Copy built assets to Caddy's serving directory
COPY --from=build /out /usr/share/caddy

# Copy Caddy configuration
COPY Caddyfile /etc/caddy/Caddyfile

# Copy config writer script and make it executable
COPY scripts/write-config.sh /usr/local/bin/write-config.sh
RUN chmod +x /usr/local/bin/write-config.sh

# Generate config.js at startup, then start Caddy
CMD ["sh", "-c", "/usr/local/bin/write-config.sh && caddy run --config /etc/caddy/Caddyfile"]
