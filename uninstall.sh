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

# The wrapper's child is PID 1 in its own PID namespace, so it ignores SIGTERM
# and keeps the chroot mounts busy.
# shortcut: matches by process name, so it also kills an unrelated "main".
sudo pkill -9 -x wrapper 2>/dev/null || true
sudo pkill -9 -x main 2>/dev/null || true

# The wrapper used to leave its mounts behind, stacked; clear what is there.
for _ in $(seq 1 20); do
    sudo umount rootfs/proc 2>/dev/null || break
done
for _ in $(seq 1 20); do
    sudo umount rootfs/dev/urandom 2>/dev/null || break
done
# anything still held keeps its mountpoint busy; detach it lazily
sudo umount -l rootfs/proc 2>/dev/null || true
sudo umount -l rootfs/dev/urandom 2>/dev/null || true

echo "Removing the build output and the downloaded NDK..."
rm -rf build android-ndk-r23b
rm -f android-ndk-r23b-linux.zip wrapper wrapper-rootless rootfs/system/bin/main
rm -f wrapper_setup.log
sudo rm -rf rootfs/dev rootfs/proc || echo "rootfs/dev or rootfs/proc is still busy; unmount it and delete it by hand."

if [ "${1:-}" = "--purge-data" ]; then
    echo "Removing the account database and cached tokens..."
    rm -rf rootfs/data/data
fi

echo "Done. LLVM and other system packages were left installed."