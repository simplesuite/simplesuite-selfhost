#!/bin/bash
# One-command first-time setup for a self-hosted SimpleSuite.
#
#   ./setup.sh                       interactive
#   ./setup.sh --apps all -y         non-interactive, all three apps
#   ./setup.sh --apps backend        backend only (use the hosted frontends)
#   ./setup.sh --apps budget,home --url https://suite.example.com:8000 -y
#
# Options:
#   --apps LIST   backend | all | comma-separated budget,tracker,home
#   --url URL     public URL of the API gateway (default http://localhost:8000)
#   --build       build the frontends from source instead of pulling images
#   --no-start    write the configuration but do not start the containers
#   -y, --yes     accept defaults without prompting
#   -h, --help    show this help
set -euo pipefail

cd "$(dirname "$0")"
DEPLOY_DIR="deploy"
ENV_FILE="$DEPLOY_DIR/.env"

apps=""
url=""
start=1
build=0
assume_yes=0

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; }
die() { echo "Error: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --apps) [ $# -ge 2 ] || die "--apps needs a value"; apps="$2"; shift 2 ;;
    --url) [ $# -ge 2 ] || die "--url needs a value"; url="$2"; shift 2 ;;
    --build) build=1; shift ;;
    --no-start) start=0; shift ;;
    -y|--yes) assume_yes=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1 (try --help)" ;;
  esac
done

# --- Prerequisites ---

command -v docker >/dev/null 2>&1 || die "Docker is not installed. See https://docs.docker.com/get-docker/"
docker compose version >/dev/null 2>&1 || die "Docker Compose v2 is required ('docker compose version' failed)."
command -v openssl >/dev/null 2>&1 || die "openssl is required to generate secrets."
docker info >/dev/null 2>&1 || die "Cannot reach the Docker daemon. Is it running, and is your user allowed to use it?"

# --- Helpers ---

interactive() { [ "$assume_yes" -eq 0 ] && [ -t 0 ]; }

ask() { # ask "prompt" "default"
  local reply
  if ! interactive; then echo "$2"; return; fi
  read -r -p "$1 [$2]: " reply
  echo "${reply:-$2}"
}

env_get() { grep -E "^$1=" "$ENV_FILE" | tail -1 | cut -d= -f2- || true; }

env_set() { # env_set KEY VALUE
  if grep -qE "^$1=" "$ENV_FILE"; then
    awk -v k="$1" -v v="$2" 'BEGIN{FS=OFS="="} $1==k{print k "=" v; next} {print}' "$ENV_FILE" > "$ENV_FILE.tmp" \
      && mv "$ENV_FILE.tmp" "$ENV_FILE"
  else
    echo "$1=$2" >> "$ENV_FILE"
  fi
}

port_in_use() {
  if command -v ss >/dev/null 2>&1; then
    grep -qE "[:.]$1$" <<< "$(ss -ltn 2>/dev/null | awk '{print $4}')"
  elif command -v lsof >/dev/null 2>&1; then
    lsof -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1
  else
    return 1
  fi
}

# --- Choose apps ---

if [ -z "$apps" ]; then
  echo "Which apps do you want to host?"
  echo "  all      simpleBudget, simpleTracker and simpleHome"
  echo "  backend  database and API only (use the hosted frontends)"
  echo "  or a comma-separated list: budget,tracker,home"
  apps=$(ask "Apps" "all")
fi

selected=()
case "$apps" in
  backend|none) ;;
  all) selected=(simplebudget simpletracker simplehome) ;;
  *)
    IFS=',' read -ra parts <<< "$apps"
    for p in "${parts[@]}"; do
      case "$(echo "$p" | tr -d ' ' | tr '[:upper:]' '[:lower:]')" in
        budget|simplebudget) selected+=(simplebudget) ;;
        tracker|simpletracker) selected+=(simpletracker) ;;
        home|simplehome) selected+=(simplehome) ;;
        *) die "unknown app '$p' (use budget, tracker, home, all or backend)" ;;
      esac
    done
    ;;
esac

# --- Environment file ---

if [ ! -f "$ENV_FILE" ]; then
  cp "$DEPLOY_DIR/.env.example" "$ENV_FILE"
  echo "Created $ENV_FILE"
else
  echo "Using existing $ENV_FILE (existing secrets are kept)"
fi

# --- Public URL ---

if [ -z "$url" ]; then
  url=$(ask "Public URL of the API (use your server's address if other devices connect)" "$(env_get SUPABASE_PUBLIC_URL)")
fi
case "$url" in
  http://*|https://*) ;;
  *) die "URL must start with http:// or https://" ;;
esac
url="${url%/}"
case "$url" in
  *\"*|*\\*|*" "*) die "URL contains characters that are not allowed" ;;
esac
env_set SUPABASE_PUBLIC_URL "$url"

# --- Secrets ---

(cd "$DEPLOY_DIR" && bash scripts/generate-secrets.sh >/dev/null)
echo "Secrets are in place."

# --- Compose files and services ---

compose=(docker compose -f "$DEPLOY_DIR/compose.yml")
services=()
urls=()
ports=(8000)
case ${#selected[@]} in
  0) ;;
  1)
    env_set FRONTEND_APP "${selected[0]}"
    if [ -z "$(env_get FRONTEND_VERSION)" ]; then
      app_version=$(env_get "$(echo "${selected[0]}" | tr '[:lower:]' '[:upper:]')_VERSION")
      env_set FRONTEND_VERSION "${app_version:-latest}"
    fi
    compose+=(-f "$DEPLOY_DIR/compose.frontend.yml")
    [ "$build" -eq 1 ] && compose+=(-f "$DEPLOY_DIR/compose.build.yml")
    port=$(env_get FRONTEND_PORT)
    urls+=("${selected[0]}: http://localhost:${port:-8080}")
    ports+=("${port:-8080}")
    ;;
  *)
    compose+=(-f "$DEPLOY_DIR/compose.allfrontends.yml")
    [ "$build" -eq 1 ] && compose+=(-f "$DEPLOY_DIR/compose.allfrontends.build.yml")
    for app in "${selected[@]}"; do
      services+=("frontend-$app")
      upper=$(echo "$app" | tr '[:lower:]' '[:upper:]')
      port=$(env_get "${upper}_PORT")
      urls+=("$app: http://localhost:$port")
      ports+=("$port")
    done
    ;;
esac

pg_port=$(env_get POSTGRES_PORT)
ports+=("${pg_port:-5432}")

# --- Port checks ---

busy=()
for p in "${ports[@]}"; do
  if port_in_use "$p"; then busy+=("$p"); fi
done
if [ ${#busy[@]} -gt 0 ] && [ "$start" -eq 1 ]; then
  echo "Warning: port(s) ${busy[*]} are already in use on this machine." >&2
  echo "Change them in $ENV_FILE (FRONTEND_PORT, SIMPLE*_PORT, POSTGRES_PORT), or stop the other service." >&2
  if interactive; then
    read -r -p "Continue anyway? [y/N]: " reply
    case "$reply" in y|Y) ;; *) exit 1 ;; esac
  fi
fi

"${compose[@]}" config -q || die "The generated configuration is not valid."

if [ "$start" -eq 0 ]; then
  echo
  echo "Configuration written. Start the stack with:"
  echo "  ${compose[*]} up -d ${services[*]-}"
  exit 0
fi

# --- Start ---

echo
echo "Starting SimpleSuite (the first run downloads images and can take a few minutes)..."
up_args=(up -d --wait --wait-timeout 600)
[ "$build" -eq 1 ] && up_args+=(--build)
if ! "${compose[@]}" "${up_args[@]}" ${services[@]+"${services[@]}"}; then
  echo "Startup failed. Recent logs:" >&2
  "${compose[@]}" logs --tail=40 >&2
  exit 1
fi

echo
echo "SimpleSuite is running."
echo "  API gateway: $url"
for line in ${urls[@]+"${urls[@]}"}; do echo "  $line"; done
if [ ${#selected[@]} -eq 0 ]; then
  echo
  echo "In a hosted frontend, open the backend settings and enter:"
  echo "  URL:      $url"
  echo "  Anon key: $(env_get ANON_KEY)"
fi
echo
echo "Note: anyone who can reach this server can create an account. Set DISABLE_SIGNUP=true"
echo "in $ENV_FILE once your accounts exist, and put the server behind HTTPS before exposing it."
