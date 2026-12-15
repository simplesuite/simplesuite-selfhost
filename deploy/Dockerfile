# Stage 1: Build the React application from the frontend repo
FROM node:22-alpine AS build

RUN apk add --no-cache git

WORKDIR /app

# Choose which SimpleSuite frontend to build
ARG FRONTEND_APP=simplebudget
ARG SIMPLEHOME_GIT_REF

# Clone the appropriate frontend source
RUN case "$FRONTEND_APP" in \
      simplebudget|simpletracker) git clone --depth 1 "https://github.com/simplesuite/$FRONTEND_APP.git" . ;; \
      simplehome) \
        if [ -n "$SIMPLEHOME_GIT_REF" ]; then set -- --branch "$SIMPLEHOME_GIT_REF"; else set --; fi; \
        git clone --depth 1 "$@" https://github.com/simplesuite/simplehome.git . ;; \
      *) echo "Unknown frontend: $FRONTEND_APP" >&2; exit 1 ;; \
    esac

# Install dependencies and build
RUN npm ci
RUN npm run build

# Stage 2: Serve with Caddy
FROM caddy:2-alpine

# Copy built assets to Caddy's serving directory
COPY --from=build /app/dist /usr/share/caddy

# Copy Caddy configuration
COPY Caddyfile /etc/caddy/Caddyfile

# Copy config writer script and make it executable
COPY scripts/write-config.sh /usr/local/bin/write-config.sh
RUN chmod +x /usr/local/bin/write-config.sh

# Generate config.js at startup, then start Caddy
CMD ["sh", "-c", "/usr/local/bin/write-config.sh && caddy run --config /etc/caddy/Caddyfile"]
