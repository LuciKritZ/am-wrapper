#!/bin/bash
set -e

# Removes what setup.sh created in this checkout: the systemd unit, the build
# output, the downloaded NDK and the mounts the wrapper left behind. System
# packages (LLVM, build tools) and the git clone itself are left alone.
# Pass --purge-data to also delete the account database and cached tokens.

cd "$(dirname "$0")"

echo "Stopping and removing the am-wrapper service..."
if [ -f /etc/systemd/system/am-wrapper.service ]; then
    sudo systemctl stop am-wrapper 2>/dev/null || true
    sudo systemctl disable am-wrapper 2>/dev/null || true
    sudo rm -f /etc/systemd/system/am-wrapper.service
    sudo systemctl daemon-reload
fi

# The wrapper used to leave its mounts behind, stacked; clear what is there.
for _ in 1 2 3 4 5; do
    sudo umount rootfs/proc 2>/dev/null || break
done
for _ in 1 2 3 4 5; do
    sudo umount rootfs/dev/urandom 2>/dev/null || break
done

echo "Removing the build output and the downloaded NDK..."
rm -rf build android-ndk-r23b
rm -f android-ndk-r23b-linux.zip wrapper wrapper-rootless rootfs/system/bin/main
rm -f wrapper_setup.log
sudo rm -rf rootfs/dev rootfs/proc

if [ "${1:-}" = "--purge-data" ]; then
    echo "Removing the account database and cached tokens..."
    rm -rf rootfs/data/data
fi

echo "Done. LLVM and other system packages were left installed."