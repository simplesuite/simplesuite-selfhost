#!/bin/sh
# Builds a SimpleSuite frontend from the current directory into /out.
# Used by deploy/Dockerfile (clones the source) and deploy/Dockerfile.release
# (source supplied by the app repository's release workflow).
#
# Requires FRONTEND_APP: simplebudget | simpletracker | simplehome
set -eu

case "${FRONTEND_APP:-}" in
  simpletracker)
    # pnpm monorepo; the web app builds to apps/web/dist.
    corepack enable
    pnpm install --frozen-lockfile
    pnpm --filter @simpletracker/web build
    cp -R apps/web/dist /out
    ;;
  simplebudget|simplehome)
    # simpleBudget outputs to build/, simpleHome to dist/. Use whichever package
    # manager the app's lockfile belongs to.
    if [ -f pnpm-lock.yaml ]; then
      corepack enable
      pnpm install --frozen-lockfile
      pnpm run build
    else
      npm ci
      npm run build
    fi
    if [ -d build ]; then cp -R build /out; else cp -R dist /out; fi
    ;;
  *)
    echo "Unknown frontend: ${FRONTEND_APP:-}" >&2
    exit 1
    ;;
esac
