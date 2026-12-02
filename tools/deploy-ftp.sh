#!/usr/bin/env bash
# Upload the site to the web host described in .secrets/ftp.conf.
# The config is parsed as data, never sourced, so a password containing
# characters like $ } ^ ) = cannot break the script or leak through a shell.
#
#   ./tools/deploy-ftp.sh --list    show what would be uploaded, connect to nothing
#   ./tools/deploy-ftp.sh           upload
set -euo pipefail
cd "$(dirname "$0")/.."

CONF=".secrets/ftp.conf"

conf_get() {
  local key="$1" line
  [[ -f "$CONF" ]] || return 0
  line="$(grep -m1 -E "^[[:space:]]*${key}=" "$CONF" || true)"
  printf '%s' "${line#*=}" | tr -d '\r'
}

# Site files only: no git plumbing, no local secrets, no build output.
mapfile -t FILES < <(
  find . \( -path ./.git -o -path ./.secrets -o -path ./dist -o -path ./src \
            -o -path ./tools -o -path ./.freebuff \) -prune -o -type f -print \
  | sed 's|^\./||' \
  | grep -v -E '^(CNAME|\.nojekyll|\.gitignore|README\.md|allowed-origins\.txt|contact-token\.txt|mail-from\.txt|mail-to\.txt|resend-key\.txt)$' \
  | sort
)

if [[ "${1:-}" == "--list" ]]; then
  printf '%s\n' "${FILES[@]}"
  exit 0
fi

if [[ ! -f "$CONF" ]]; then
  echo "Missing $CONF — copy .secrets/ftp.conf.example to $CONF and fill it in." >&2
  exit 1
fi

HOST="$(conf_get HOST)"
FTP_USER="$(conf_get FTP_USER)"
FTP_PASS="$(conf_get FTP_PASS)"
REMOTE="$(conf_get REMOTE)";   REMOTE="${REMOTE:-/public_html}"
PORT="$(conf_get PORT)";       PORT="${PORT:-21}"
PROTOCOL="$(conf_get PROTOCOL)"; PROTOCOL="${PROTOCOL:-ftps}"
KEY="$(conf_get KEY)";         KEY="${KEY:-.secrets/id_ed25519}"

: "${HOST:?HOST is not set in $CONF}"
: "${FTP_USER:?FTP_USER is not set in $CONF}"
REMOTE="${REMOTE%/}"

[[ ${#FILES[@]} -gt 0 ]] || { echo "Nothing to upload." >&2; exit 1; }
echo "Uploading ${#FILES[@]} files to ${PROTOCOL}://${HOST}:${PORT}${REMOTE}"

case "$PROTOCOL" in
  sftp)
    [[ -f "$KEY" ]] || { echo "SFTP uses key auth: expected $KEY (or set KEY=)." >&2; exit 1; }
    BATCH="$(mktemp)"
    trap 'rm -f "$BATCH"' EXIT
    for f in "${FILES[@]}"; do
      d="$(dirname "$f")"
      [[ "$d" == "." ]] || echo "-mkdir \"$REMOTE/$d\"" >>"$BATCH"
      echo "put \"$f\" \"$REMOTE/$f\"" >>"$BATCH"
    done
    sftp -i "$KEY" -P "$PORT" -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
      -b "$BATCH" "${FTP_USER}@${HOST}"
    ;;
  ftps|ftp)
    : "${FTP_PASS:?FTP_PASS is not set in $CONF}"
    NETRC="$(mktemp)"
    trap 'rm -f "$NETRC"' EXIT
    printf 'machine %s login %s password %s\n' "$HOST" "$FTP_USER" "$FTP_PASS" >"$NETRC"
    chmod 600 "$NETRC" 2>/dev/null || true
    SSL=()
    [[ "$PROTOCOL" == "ftps" ]] && SSL=(--ssl-reqd)
    for f in "${FILES[@]}"; do
      curl -sS --fail --ftp-create-dirs --netrc-file "$NETRC" ${SSL[@]+"${SSL[@]}"} \
        -T "$f" "ftp://${HOST}:${PORT}${REMOTE}/${f}"
      printf '  %s\n' "$f"
    done
    ;;
  *)
    echo "PROTOCOL must be sftp, ftps or ftp (got: $PROTOCOL)" >&2
    exit 1
    ;;
esac

echo "Upload complete."
