#!/usr/bin/env bash
# Starts or updates the stack. Runs on the host, called by deploy.yml, which
# sends the secrets on stdin as NAME=BASE64 lines (never on a command line).
#
#   deploy-remote.sh --secret-names   lists the secrets the enabled add-ons need
#
# A secret `foo_bar` of the Compose files is the GitHub secret FOO_BAR and the
# file secrets/foo_bar.
#
# Compose does not notice that a mounted file or a secret changed. So this
# script labels every service with a hash of the files it uses, and Compose
# recreates the services whose label differs from the running container's.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077

fail() { echo "deploy: $*" >&2; exit 1; }
stack_config() { docker compose --env-file stack.env config --format json; }

optional=" BACKUP_HEALTHCHECK_URL "  # may be empty

config="$(stack_config)"
names="$(jq -r '.secrets // {} | keys[] | ascii_upcase' <<<"${config}")"
if [ "${1:-}" = --secret-names ]; then echo "${names}"; exit; fi

[ "$(id -u)" = 1000 ] || fail "run as the user with uid 1000: the containers read the secrets as that user (this is uid $(id -u))"

# Everything is checked before anything is written.
declare -A value=()
while IFS='=' read -r name b64; do
  [ -z "${name}" ] || value[$name]="${b64}"
done
for name in ${names}; do
  [ -n "${value[$name]+set}" ] || fail "missing secret: ${name}"
  [ -n "${value[$name]}" ] || [[ "${optional}" == *" ${name} "* ]] || fail "empty secret: ${name}"
done

mkdir -p secrets
for name in ${names}; do
  file="secrets/${name,,}"
  tmp="$(mktemp secrets/.new.XXXXXX)"
  base64 -d <<<"${value[$name]}" > "${tmp}"
  # `gh secret set` drops the last newline, and ssh refuses a key without it.
  if [ "$(wc -l < "${tmp}")" -gt 0 ] && [ -n "$(tail -c1 "${tmp}")" ]; then echo >> "${tmp}"; fi
  if cmp -s "${tmp}" "${file}"; then rm "${tmp}"; else mv "${tmp}" "${file}"; echo "secret updated: ${name}"; fi
done
# Secrets of add-ons that were turned off.
for file in secrets/*; do
  name="${file#secrets/}"
  grep -qx "${name^^}" <<<"${names}" || rm -f "${file}"
done

hash_of() {
  local path
  for path in "$@"; do
    [ -e "${path}" ] || fail "${path} is missing"
    find "${path}" -type f -print0 | LC_ALL=C sort -z | xargs -0r sha256sum
  done | sha256sum | cut -c1-16
}
{
  echo "# Written by scripts/deploy-remote.sh at every deploy."
  echo "services:"
  jq -r --arg here "${PWD}/" '
    .secrets as $secrets | .configs as $configs | .services | to_entries[]
    | [ .value.volumes[]? | select(.type == "bind").source ]
      + [ .value.secrets[]? | $secrets[.source].file ]
      + [ .value.configs[]? | $configs[.source].file // empty ] as $files
    | [ .key ] + ($files | map(select(startswith($here))) | unique)
    | select(length > 1) | @tsv' <<<"${config}" |
    while IFS=$'\t' read -r -a row; do
      hash="$(hash_of "${row[@]:1}")"
      printf '  %s:\n    labels:\n      config-hash: "%s"\n' "${row[0]}" "${hash}"
    done
} > compose.hashes.yaml.new
mv compose.hashes.yaml.new compose.hashes.yaml
# Compose reads .env by itself, so a `docker compose` command typed on the host
# sees the same stack.
sed -E 's/^(COMPOSE_FILE=[^[:space:]]+)/\1:compose.hashes.yaml/' stack.env > .env.new
mv .env.new .env

before="$(docker compose images --quiet | sort -u)"
# Images are pinned by digest: one that is already here is the right one.
docker compose pull --quiet --policy missing
# No logs on failure: the Harness prints its sign-in token there.
docker compose up -d --remove-orphans --wait --wait-timeout 300 \
  || { docker compose ps -a; fail "a service did not start: read its log on the host, in ${PWD}: docker compose logs <service>"; }

# A name already taken in the tailnet becomes <name>-1, and a wrong TAILNET or a
# tailnet without HTTPS certificates gives a page that never opens.
want="$(jq -r '.services.harness.environment.DSH_GITHUB_AUTH_PUBLIC_URL | ltrimstr("https://")' <<<"${config}")"
status="$(docker compose exec -T tailscale tailscale --socket=/tmp/tailscaled.sock status --json)"
got="$(jq -r '.Self.DNSName | rtrimstr(".")' <<<"${status}")"
[ "${got}" = "${want}" ] \
  || fail "the web node is ${got}, not ${want}: correct NODE_NAME and TAILNET in stack.env, or remove the old machine called ${want%%.*} from the tailnet"
jq -e --arg want "${want}" '.CertDomains // [] | index($want) != null' <<<"${status}" >/dev/null \
  || fail "the tailnet gives no HTTPS certificates: turn on MagicDNS and HTTPS Certificates (admin console, DNS)"

docker compose ps
# Only the images this stack no longer uses: other stacks may share the host.
for image in $(comm -23 <(echo "${before}") <(docker compose images --quiet | sort -u)); do
  docker image rm "${image}" >/dev/null 2>&1 || true
done
echo "deployed: https://${want}"
