# Stage 1: Build the React application from the frontend repo
FROM --platform=$BUILDPLATFORM node:25-alpine AS build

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
COPY scripts/build-frontend.sh /usr/local/bin/build-frontend.sh
RUN sh /usr/local/bin/build-frontend.sh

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
