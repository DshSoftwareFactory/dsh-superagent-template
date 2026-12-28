#!/usr/bin/env bash
# Downloads the scripts of the Docker add-ons (compose.docker-*.yaml) into
# dind/, from the DSH Software Factory release that compose.yaml's image comes
# from. They are the firewall between the agents' containers and this stack, so
# they are pinned by commit and always match the image.
set -euo pipefail
cd "$(dirname "$0")/.."

# renovate: datasource=github-tags depName=DshSoftwareFactory/dsh-software-factory
FACTORY_TAG=0.4.0-rc.1-r2-augmented.1
FACTORY_COMMIT=00216b48524d61926aaf9163849fb2f0931c569b

if [ "${1:-}" = --pin ]; then echo "${FACTORY_TAG} ${FACTORY_COMMIT}"; exit; fi

mkdir -p dind
for f in dind-guard.sh dind-kata-entrypoint.sh; do
  curl -fsSL --retry 5 --retry-all-errors -o "dind/$f" \
    "https://raw.githubusercontent.com/DshSoftwareFactory/dsh-software-factory/${FACTORY_COMMIT}/dind/$f"
done
