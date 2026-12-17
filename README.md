# wrapper

> **Note:** This project is built on top of the amazing work by the original creators and maintainers of the [WorldObservationLog/wrapper](https://github.com/WorldObservationLog/wrapper) fork repository.

A tool to decrypt Apple Music songs. An active subscription is still needed.

Supports only x86_64 and arm64 Linux.

## Installation

Installation methods:

- Prebuilt binaries (from [releases](https://github.com/WorldObservationLog/wrapper/releases) or [actions](https://github.com/WorldObservationLog/wrapper/actions))
- [Build from source](#build-from-source)

### Automated Setup (Recommended)

You can download, build the wrapper, perform the initial login, and configure the systemd service automatically with a single command. 

```bash
curl -fsSL https://raw.githubusercontent.com/LuciKritZ/am-wrapper/main/install.sh | bash
```

This script will clone the repository, install all dependencies (LLVM, Android NDK), compile the wrapper, guide you through the 2FA login, and configure it to run seamlessly in the background as a systemd service.

To reverse that later, run `uninstall.sh` from the clone (`~/.am-wrapper/uninstall.sh`) or from your own checkout. It removes the service, the build output and the downloaded NDK; add `--purge-data` to delete the account database and cached tokens as well.

## Usage

```
Usage: wrapper [OPTION]...

  -h, --help              Print help and exit
  -V, --version           Print version and exit
  -H, --host=STRING         (default=`127.0.0.1')
  -D, --decrypt-port=INT    (default=`10020')
  -M, --m3u8-port=INT       (default=`20020')
  -A, --account-port=INT    (default=`30020')
  -K, --key-port=INT        (default=`40020')
  -P, --proxy=STRING        (default=`')
  -L, --login=STRING        (username:password)
  -F, --code-from-file      (default=off)
```

## Services (4 TCP ports)

| Port | Option | Protocol | Purpose |
|------|--------|----------|---------|
| 10020 | `-D` | Binary | Sample decryption: `[1B len][adamId][1B len][uri]` then loop `[4B size][ciphertext]` → plaintext |
| 20020 | `-M` | Binary | M3U8 stream URL: `[1B len][adamId digits]` → M3U8 URL |
| 30020 | `-A` | HTTP | Account info JSON |
| 40020 | `-K` | HTTP | Key service: `?adamId=&uri=` → `{contentKey, ctx, state, rcx/rax/rdx/r9/rbp}` decryption template |

### 40020 key service

Request any track once to get the complete content decryption template:

```bash
curl "http://127.0.0.1:40020/?adamId=1720704575&uri=skd%3A%2F%2Fitunes.apple.com%2Fp683167092%2Fc6"
# → {"adamId":..., "keyUri":..., "contentKey":..., "ctx":"<base64>", "state":"<base64>",
#    "rcx":"0x..","rax":"0x..","rdx":"0x..","r9":"0x..","rbp":"0x.."}
```

The template is captured by a Dobby hook at the R1 entry (`libCoreLSKD+0x1d5709`) in debug builds.

## Special thanks

- Anonymous, for providing the original version of this project and the legacy Frida decryption method.
- chocomint, for providing support for arm64 arch.
