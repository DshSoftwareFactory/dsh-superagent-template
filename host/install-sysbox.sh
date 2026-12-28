#!/usr/bin/env bash
# One-time setup of the host (run by hand, not by CI): installs Sysbox CE and
# registers the `sysbox-runc` runtime in Docker. Its package refuses to install
# while any container exists, so run it before the first deploy, or after
# `docker compose down` (never with -v) in every stack.
# Follows docs/sysbox-docker.md of DshSoftwareFactory/dsh-software-factory.
#
#   sudo ./host/install-sysbox.sh
set -euo pipefail

SYSBOX_VER=0.7.2
SYSBOX_SHA256_AMD64=50cde0e1124c2f028792ca66ab6b3949730ec38768dca1ef93d669802275ddd9
SYSBOX_SHA256_ARM64=b565c1ae4fbd4df4892e771edf121e4308db5b4699402b45768d00cda52ea2e9

[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)" >&2; exit 1; }
[ "$(printf '%s\n' 5.19 "$(uname -r)" | sort -V | head -1)" = 5.19 ] || { echo "needs Linux 5.19 or later" >&2; exit 1; }
case "$(stat -f -c %T /var/lib/docker)" in
  ext2/ext3|xfs) ;;  # ext4 shows as ext2/ext3
  *) echo "/var/lib/docker must be on ext4 or xfs" >&2; exit 1 ;;
esac
[ -z "$(docker ps -aq)" ] || { echo "containers exist: remove them first (docker compose down in every stack, never with -v)" >&2; exit 1; }

arch="$(dpkg --print-architecture)"
case "${arch}" in
  amd64) sha=$SYSBOX_SHA256_AMD64 ;;
  arm64) sha=$SYSBOX_SHA256_ARM64 ;;
  *) echo "unsupported architecture" >&2; exit 1 ;;
esac

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
chmod 755 "$work"  # apt reads the package as its own user
deb="sysbox-ce_${SYSBOX_VER}.linux_${arch}.deb"
curl -fsSL --retry 5 -o "$work/$deb" \
  "https://github.com/nestybox/sysbox/releases/download/v${SYSBOX_VER}/${deb}"
echo "${sha}  $work/$deb" | sha256sum --check --strict -

[ ! -s /etc/docker/daemon.json ] || cp -a /etc/docker/daemon.json "/etc/docker/daemon.json.bak-$(date +%Y%m%d%H%M%S)"
apt-get update
apt-get install -y jq "$work/$deb"

# Ubuntu 25.04 and later: the fusermount3 AppArmor profile blocks sysbox-fs.
local_profile=/etc/apparmor.d/local/fusermount3
if [ -f /etc/apparmor.d/fusermount3 ] && ! grep -qs sysboxfs "${local_profile}"; then
  cat >> "${local_profile}" <<'AA'
mount fstype=fuse options=(nosuid,nodev) options in (rw) sysboxfs -> /var/lib/sysboxfs/*/,
umount /var/lib/sysboxfs/*/,
AA
  apparmor_parser -r /etc/apparmor.d/fusermount3
fi

docker run --rm --runtime=sysbox-runc hello-world >/dev/null
echo "sysbox runtime OK"
