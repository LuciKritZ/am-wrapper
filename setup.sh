#!/bin/bash
set -e

# Colors for output
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# home directory of the invoking user: setup.sh is sometimes run with sudo,
# where $HOME points at /root instead of the cache we mean
if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
    user_home="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
else
    user_home="$HOME"
fi
NDK_CACHE="$user_home/.cache/am-wrapper/android-ndk-r23b-linux.zip"

TOTAL_STEPS=6
CURRENT_STEP=1

print_step() {
    echo -e "\n${BLUE}[${CURRENT_STEP}/${TOTAL_STEPS}]${NC} ${GREEN}$1${NC}"
    CURRENT_STEP=$((CURRENT_STEP + 1))
}

echo -e "${BLUE}This script requires superuser permissions (sudo) to install dependencies and configure the systemd service.${NC}"
# Clear any cached sudo credentials to ensure the user is explicitly prompted
sudo -k
# Prompt for sudo password upfront
sudo -v
# Keep sudo alive in the background while the script runs (prevents timeout during long builds)
while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &

print_step "Installing dependencies..."
MISSING_DEPS=""
if ! command -v gcc >/dev/null 2>&1; then MISSING_DEPS="$MISSING_DEPS build-essential"; fi
if ! command -v cmake >/dev/null 2>&1; then MISSING_DEPS="$MISSING_DEPS cmake"; fi
if ! command -v curl >/dev/null 2>&1; then MISSING_DEPS="$MISSING_DEPS curl"; fi
if ! command -v unzip >/dev/null 2>&1; then MISSING_DEPS="$MISSING_DEPS unzip"; fi
if ! command -v git >/dev/null 2>&1; then MISSING_DEPS="$MISSING_DEPS git"; fi

if [ -n "$MISSING_DEPS" ]; then
    echo "Missing dependencies:$MISSING_DEPS"
    
    update_apt=""
    while [[ ! "$update_apt" =~ ^[YyNn]$ ]]; do
        echo "Do you want to run 'sudo apt update' before installing? (y/n):"
        read -r update_apt </dev/tty
    done
    
    if [[ "$update_apt" =~ ^[Yy]$ ]]; then
        sudo apt update
    fi
    
    sudo apt install -y $MISSING_DEPS
else
    echo "Dependencies are already installed. Skipping..."
fi

print_step "Installing LLVM..."
if command -v clang >/dev/null 2>&1 || command -v llvm-config >/dev/null 2>&1 || ls /usr/bin/clang-* >/dev/null 2>&1; then
    install_llvm=""
    while [[ ! "$install_llvm" =~ ^[YyNn]$ ]]; do
        echo "A version of LLVM/Clang is already installed on your system."
        echo "Do you still want to run the official LLVM installation script? (y/n):"
        read -r install_llvm </dev/tty
    done
    if [[ "$install_llvm" =~ ^[Yy]$ ]]; then
        sudo bash -c "$(wget -O - https://apt.llvm.org/llvm.sh)"
    else
        echo "Skipping LLVM installation..."
    fi
else
    install_llvm=""
    while [[ ! "$install_llvm" =~ ^[YyNn]$ ]]; do
        echo "LLVM/Clang was not detected in your PATH. Do you want to install it using the official script? (y/n):"
        read -r install_llvm </dev/tty
    done
    if [[ "$install_llvm" =~ ^[Yy]$ ]]; then
        sudo bash -c "$(wget -O - https://apt.llvm.org/llvm.sh)"
    else
        echo "Skipping LLVM installation..."
    fi
fi

print_step "Downloading and extracting Android NDK..."
if [ ! -d "android-ndk-r23b" ]; then
    ndk_zip="android-ndk-r23b-linux.zip"
    if [ -f "$NDK_CACHE" ]; then
        echo "Using the cached NDK download at $NDK_CACHE"
        ndk_zip="$NDK_CACHE"
    else
        cache_ndk=""
        while [[ ! "$cache_ndk" =~ ^[YyNn]$ ]]; do
            echo "Keep the 691 MB NDK download in $NDK_CACHE so future installs skip it? (y/n):"
            read -r cache_ndk </dev/tty
        done
        if [ ! -f "$ndk_zip" ]; then
            echo "Downloading Android NDK..."
            curl -fL -o "$ndk_zip" https://dl.google.com/android/repository/android-ndk-r23b-linux.zip
        fi
        if [[ "$cache_ndk" =~ ^[Yy]$ ]]; then
            mkdir -p "$(dirname "$NDK_CACHE")"
            mv "$ndk_zip" "$NDK_CACHE"
            ndk_zip="$NDK_CACHE"
            echo "Cached at $NDK_CACHE"
        fi
    fi
    echo "Extracting..."
    unzip -q -d . "$ndk_zip"
fi

print_step "Building wrapper..."
rm -rf build
mkdir build
cd build

echo "Configuring build with CMake..."
cmake -DMYRELEASE=ON .. > cmake.log 2>&1 || { echo -e "\nCMake failed! See build/cmake.log"; exit 1; }

echo "Compiling wrapper..."
make -j$(nproc) 2>&1 | awk '
/\[ *[0-9]+%\]/ {
    match($0, /\[ *[0-9]+%\]/);
    pstr = substr($0, RSTART+1, RLENGTH-3);
    gsub(/ /, "", pstr);
    p = pstr + 0;
    bars = int(p / 2);
    printf "\r\033[K\033[0;34m[\033[0;32m";
    for(i=0;i<bars;i++) printf "━";
    printf "\033[0;37m";
    for(i=bars;i<50;i++) printf "━";
    printf "\033[0;34m] \033[0;32m%d%%\033[0m", p;
}
END { print "" }'
if [ ${PIPESTATUS[0]} -ne 0 ]; then
    echo -e "\nCompilation failed! Try running '\''make'\'' manually in the build folder."
    exit 1
fi
cd ../

chmod +x wrapper

print_step "Initial login..."
am_username=""
am_password=""

# Load credentials from .env if the file exists
if [ -f ".env" ]; then
    source .env
    am_username="$USERNAME"
    am_password="$PASSWORD"
fi

while [[ -z "$am_username" ]]; do
    echo "Please enter your Apple Music username:"
    read -r am_username </dev/tty
done

while [[ -z "$am_password" ]]; do
    echo "Please enter your Apple Music password:"
    read -rs am_password </dev/tty
    echo
done

echo "Starting wrapper..."
touch wrapper_setup.log
sudo ./wrapper -L "${am_username}:${am_password}" -F > wrapper_setup.log 2>&1 &
WRAPPER_PID=$!

echo "Waiting for wrapper to initialize..."
NEEDS_2FA=0
LOGGED_IN=0

# Monitor the wrapper output to see if 2FA is needed or if login succeeded
while read -r line; do
    echo "$line"
    if [[ "$line" == *"Please enter your 2FA code:"* ]]; then
        NEEDS_2FA=1
        break
    elif [[ "$line" == *"listening "* ]]; then
        LOGGED_IN=1
        break
    elif [[ "$line" == *"login failed"* ]]; then
        echo "Login failed. Please check your credentials."
        sudo pkill -f "./wrapper" 2>/dev/null || true
        exit 1
    fi
done < <(timeout 30s tail -f wrapper_setup.log)

if [ "$NEEDS_2FA" -eq 0 ] && [ "$LOGGED_IN" -eq 0 ]; then
    echo -e "\nWrapper did not report listening within 30s. Output so far:"
    cat wrapper_setup.log
    sudo pkill -f "./wrapper" 2>/dev/null || true
    exit 1
fi

if [ "$NEEDS_2FA" -eq 1 ]; then
    mfa_code=""
    while [[ -z "$mfa_code" ]]; do
        echo "Please enter your 2FA code:"
        read -r mfa_code </dev/tty
    done
    mkdir -p rootfs/data/data/com.apple.android.music/files
    echo -n "$mfa_code" > rootfs/data/data/com.apple.android.music/files/2fa.txt

    echo "Waiting for login to complete..."
    while [ -f "rootfs/data/data/com.apple.android.music/files/2fa.txt" ]; do
        sleep 1
    done
    sleep 5
else
    echo "Login successful without manual 2FA!"
    sleep 2
fi

sudo pkill -f "./wrapper" 2>/dev/null || true
rm -f wrapper_setup.log

print_step "Setting up systemd service..."

if [ -f "/etc/systemd/system/am-wrapper.service" ]; then
    echo "Existing service found. Stopping and updating..."
    sudo systemctl stop am-wrapper || true
fi

echo "Writing service file..."
cat <<EOF | sudo tee /etc/systemd/system/am-wrapper.service > /dev/null
[Unit]
Description=Apple Music Wrapper
After=network.target

[Service]
Type=simple
WorkingDirectory=$PWD
ExecStart=$PWD/wrapper -H 0.0.0.0
# the child is PID 1 in its own PID namespace and ignores SIGTERM; the wrapper
# forwards it on SIGTERM, this bounds stop time if it ever does not
KillMode=mixed
TimeoutStopSec=15
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
echo "Enabling am-wrapper service..."
sudo systemctl daemon-reload
sudo systemctl enable am-wrapper

echo "Restarting am-wrapper service..."
sudo systemctl restart am-wrapper

echo -e "\nVerifying the service..."
verify_ok=1
verify_warn=0

# Ask systemd which process is running instead of reading a unit file path, so
# drop-in overrides and a relocated unit are handled. The wrapper execs main
# with the same argv, so these are the options actually in effect.
service_pid="$(systemctl show am-wrapper -p MainPID --value 2>/dev/null || true)"
service_arg() {
    local pid="$1"; shift
    [ -r "/proc/$pid/cmdline" ] || return 0
    local -a argv=()
    mapfile -d '' -t argv < "/proc/$pid/cmdline"
    local i name
    for ((i = 0; i < ${#argv[@]}; i++)); do
        for name in "$@"; do
            case "${argv[i]}" in
                "$name") printf '%s\n' "${argv[i+1]}"; return 0;;
                "$name"=*) printf '%s\n' "${argv[i]#*=}"; return 0;;
            esac
        done
    done
}
probe_host="$(service_arg "${service_pid:-0}" -H --host || true)"
probe_host="${probe_host:-127.0.0.1}"
if [ "$probe_host" = "0.0.0.0" ]; then probe_host="127.0.0.1"; fi
decrypt_port="$(service_arg "${service_pid:-0}" -D --decrypt-port || true)"
decrypt_port="${decrypt_port:-10020}"
m3u8_port="$(service_arg "${service_pid:-0}" -M --m3u8-port || true)"
m3u8_port="${m3u8_port:-20020}"
probe_port="$(service_arg "${service_pid:-0}" -A --account-port || true)"
probe_port="${probe_port:-30020}"
key_port="$(service_arg "${service_pid:-0}" -K --key-port || true)"
key_port="${key_port:-40020}"

# an address this machine does not have can never be connected to
if [ "$probe_host" != "127.0.0.1" ] && command -v ip >/dev/null 2>&1 \
   && ! ip -o -4 addr show 2>/dev/null | grep -q " $probe_host/"; then
    echo "  [FAIL] the service is bound to $probe_host, which this machine does not have"
    verify_ok=0
fi

# a loaded machine can take a while to restore the cached login and start
VERIFY_TIMEOUT="${VERIFY_TIMEOUT:-60}"
account_response=""
for _ in $(seq 1 "$VERIFY_TIMEOUT"); do
    systemctl is-active --quiet am-wrapper || break
    account_response="$(curl -s --max-time 3 "http://$probe_host:$probe_port/" 2>/dev/null || true)"
    if [[ "$account_response" == *storefront_id* ]]; then
        break
    fi
    sleep 1
done

if systemctl is-active --quiet am-wrapper; then
    echo "  [ok] am-wrapper is active"
else
    echo "  [FAIL] am-wrapper is $(systemctl is-active am-wrapper)"
    verify_ok=0
fi

if command -v ss >/dev/null 2>&1; then
    for port in "$decrypt_port" "$m3u8_port" "$probe_port" "$key_port"; do
        if ss -ltn 2>/dev/null | grep -q ":$port "; then
            echo "  [ok] port $port is listening"
        else
            echo "  [FAIL] nothing listening on port $port"
            verify_ok=0
        fi
    done
else
    echo "  [skip] ss is not installed, so only the API probe ran"
fi

if [[ "$account_response" == *storefront_id* ]]; then
    echo "  [ok] account API answered on $probe_host:$probe_port: $account_response"
elif systemctl is-active --quiet am-wrapper; then
    echo "  [warn] the account API on $probe_host:$probe_port had not answered after ${VERIFY_TIMEOUT}s."
    echo "         The service is running, so this is likely just a slow start; re-check with:"
    echo "         curl -s http://$probe_host:$probe_port/"
    verify_warn=1
else
    echo "  [FAIL] the account API did not answer and the unit is not running"
    verify_ok=0
fi

if [ "$verify_ok" -eq 1 ] && [ "$verify_warn" -eq 0 ]; then
    echo -e "\n${GREEN}Setup complete! The service is running and verified.${NC}"
elif [ "$verify_ok" -eq 1 ]; then
    echo -e "\n${GREEN}Setup complete! The service is running, but see the warning above.${NC}"
else
    echo -e "\nSetup finished, but verification failed. Check: sudo journalctl -u am-wrapper -n 30"
    exit 1
fi
