#!/usr/bin/env bash
# Copy lftp (and createrepo metadata) onto server2's HTTP repo from a RHEL 10 full DVD.
# Does not remaster or overwrite vendor media. Run on server2 with the DVD mounted,
# or from the hypervisor with the guest's /var/www/html/repo mounted — this script
# only reads the DVD and writes under REPO_DIR.
set -euo pipefail
DVD=${DVD:-/mnt/dvd}
REPO_DIR=${REPO_DIR:-/var/www/html/repo}
if [[ ! -f ${DVD}/.treeinfo ]]; then
  echo "Mount a RHEL 10 full DVD at ${DVD} (not a Boot ISO)" >&2
  exit 1
fi
rel=$(python3 - "${DVD}/.treeinfo" <<'PY'
import configparser, sys
c = configparser.ConfigParser(interpolation=None)
c.read(sys.argv[1])
print(c["general"]["version"].strip())
PY
)
case "${rel}" in
  10.*) ;;
  *) echo "Expected RHEL 10 treeinfo, got: ${rel}" >&2; exit 1 ;;
esac
install -d -m 0755 "${REPO_DIR}"
shopt -s nullglob
rpms=("${DVD}"/AppStream/Packages/lftp-*.rpm "${DVD}"/BaseOS/Packages/lftp-*.rpm)
if ((${#rpms[@]} == 0)); then
  echo "lftp RPM not found under ${DVD}" >&2
  exit 1
fi
cp -n -- "${rpms[@]}" "${REPO_DIR}/"
createrepo_c "${REPO_DIR}"
echo "Repo seeded at ${REPO_DIR} from ${rpms[*]}"
