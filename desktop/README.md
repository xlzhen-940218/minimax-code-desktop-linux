# MiniMax Code for Linux

Unofficial Linux build of the MiniMax Code desktop client. The official desktop
app ships only for Windows and macOS, so this directory contains a reproducible
repackaging pipeline that turns the official Windows installer into a Linux
application and a Debian package.

<p align="center">
  <img src="screenshots/workspace.png" alt="MiniMax Code running on Linux" width="900">
</p>

<p align="center">
  <img src="screenshots/login.png" alt="MiniMax Code login window on Linux" width="300">
</p>

## Status

- Verified on Debian 13 (trixie), arm64, with MiniMax Code 3.1.27 and Electron 42.11.16.
- Login, the task workspace, the embedded terminal, and native modules were tested.
- The `x64` package is cross built from the same arm64 host; see
  [Cross building](#cross-building).
- Also verified on Zorin OS 18.1 (Ubuntu 24.04 base), x64, with MiniMax Code 3.1.14 and
  Electron 42.11.16: build, login and the model list were tested.
- The build is not published or supported by MiniMax. MiniMax Code itself stays
  proprietary and is subject to MiniMax's terms of service.

## Requirements

- Linux on the CPU architecture you build for (`arm64` or `x64`). Cross builds are
  supported with `--cross` and a matching cross compiler.
- Node.js 20 or newer, npm, python3, g++, make.
- `7z` (`p7zip-full`), `curl`, `tar`, `dpkg-deb`.
- The official Windows installer for the same release. It is not included in this
  repository; download it from MiniMax and place it in the repository root, in
  `$BUILD_DIR/installers`, or pass `--installer`. MiniMax publishes one installer
  per architecture, for example `MiniMax Code Setup 3.1.27-arm64.exe` and
  `MiniMax Code Setup 3.1.27-x64.exe`; the build picks the one that matches
  `--arch`.
- Network access to npm (defaults to the npmmirror registry) and to the Electron mirror.

On Debian/Ubuntu:

```bash
sudo apt install nodejs npm p7zip-full build-essential python3 curl dpkg-dev
```

For a cross build, add the cross compiler and a sysroot, see
[Cross building](#cross-building).

## Build

From the repository root:

```bash
./desktop/build-linux.sh --installer "/path/to/MiniMax Code Setup 3.1.27-arm64.exe" --portable
```

The script detects the architecture from `uname -m`. Outputs:

- `desktop/dist/minimax-code_<version>_<arch>.deb` — installable Debian package.
- `desktop/dist/MiniMaxCode-<version>-linux-<arch>.tar.gz` — portable archive
  (only with `--portable`).
- `$BUILD_DIR/work/pkg/MiniMaxCode-<version>-linux-<arch>/` — the assembled
  application directory. `BUILD_DIR` defaults to
  `${XDG_CACHE_HOME:-$HOME/.cache}/minimax-code-linux-build`, so the multi-gigabyte
  intermediate tree stays outside the repository.

Options:

| Option | Description |
| --- | --- |
| `--installer <path>` | Official `MiniMax Code Setup <version>.exe`. |
| `--arch <arm64\|x64>` | Target architecture. Defaults to the host architecture. |
| `--electron-version <ver>` | Electron version bundled by the installer. Default `42.11.16`. |
| `--registry <url>` | npm registry. Default `https://registry.npmmirror.com`. |
| `--sysroot <dir>` | Build the native modules against this sysroot. |
| `--cross` | Allow building for an architecture other than the host one. |
| `--portable` | Also produce a `.tar.gz` archive. |

Environment variables with the same names (`INSTALLER`, `ARCH`, `ELECTRON_VERSION`,
`NPM_REGISTRY`, `ELECTRON_MIRROR`, `SYSROOT`) are also accepted, plus `BUILD_DIR`
(intermediate output location) and `DEB_COMPRESS` (Debian compression, default `xz`).
Setting `DEB_COMPRESS=zstd` produces the package faster on hosts whose `dpkg`
supports zstd; the default `xz` keeps the package installable on older releases
such as Ubuntu 22.04.

### Compatibility

The Electron runtime itself is built against an old C library and only needs
`GLIBC_2.25`. The native modules are the part that sets the floor of the
package, because they are compiled on the build host: a module compiled on
Debian 13 needs `GLIBC_2.38` and does not start on Ubuntu 22.04 or Debian 12.

Compiling them against a sysroot fixes that. A sysroot is a directory that holds
the headers, startup files and libraries of an older distribution, for example
Debian 11 with `GLIBC_2.31`:

```bash
./desktop/build-linux.sh --arch arm64 --sysroot /path/to/bullseye-arm64
```

The build then compiles `better-sqlite3` and `node-pty` against `GLIBC_2.31`,
links the C++ runtime statically, and checks the result: a module built for the
wrong architecture, or one that needs a newer C library than the baseline, fails
the build instead of failing at runtime.

The Debian control file lists every shared library the application needs, and
`desktop/scripts/check-package-deps.mjs` audits the packaged binaries against it,
so a dependency that is missing on a fresh system is found during the build.

### Cross building

`--arch x64` on an arm64 host (or the other way round) compiles the native
modules with a cross compiler and downloads the Electron runtime of the target
architecture:

```bash
sudo apt install gcc-x86-64-linux-gnu g++-x86-64-linux-gnu
./desktop/build-linux.sh --arch x64 --cross --sysroot /path/to/bullseye-amd64
```

The cross compiler is taken from the target triple (`x86_64-linux-gnu-g++`), and
`CC`, `CXX` or `TOOL_PREFIX` override the choice. Everything else, including the
Electron runtime and the platform packages, is downloaded for the target
architecture.

### Verified build from official sources

`desktop/build-linux-verified.sh` fetches every input itself and checks it before
building, for anyone who wants an auditable build without mirrors:

- the MiniMax installer from `file.cdn.minimax.io`, checked against the sha512 in
  MiniMax's own update feed (`latest.yml`);
- the Electron runtime and headers from the official GitHub release and
  `artifacts.electronjs.org`, checked against Electron's `SHASUMS256.txt`;
- npm packages from `registry.npmjs.org`, with `ELECTRON_MIRROR` set to an invalid
  host so no mirror is used.

```bash
./desktop/build-linux-verified.sh --portable
```

It stops on any checksum mismatch, refuses to run as root, picks the architecture
from the host, and writes `desktop/dist/SHA256SUMS-<version>.txt` for the outputs.
Pass `--installer <path>` to reuse an installer you already downloaded; it is still
checked against the current feed.

### Automated release builds

`.github/workflows/desktop-linux-package.yml` builds the Chinese release for
`amd64` and `arm64` on GitHub runners and publishes both packages as a GitHub
release. It runs once a day and builds only when MiniMax publishes a version that
has no release yet; a manual run (`workflow_dispatch`) can build a specific
version and skip publishing.

A push that changes the packaging (`desktop/build-linux.sh`, `desktop/debian/**`
or `desktop/scripts/**`) rebuilds the current version and replaces the packages
on its release, which is how a build fix reaches the published `.deb` files. A
manual run with `force` does the same for any commit.

The workflow calls `desktop/scripts/prepare-sysroot.sh`, which downloads the
packages of the pinned suite from the Debian archive and unpacks them into a
sysroot. It works the same locally:

```bash
./desktop/scripts/prepare-sysroot.sh --arch arm64
```

### Updating to a new MiniMax Code release

1. Download the matching official Windows installer.
2. Check which Electron version it bundles and pass it explicitly when it differs
   from the default, for example `--electron-version 43.1.0`.
3. Run the build again. Native module and platform package versions are read from
   the extracted app, so they follow the release automatically.

## Install

```bash
sudo apt install ./desktop/dist/minimax-code_3.1.27_arm64.deb
minimax-code
```

The package installs to `/opt/minimax-code`, adds `/usr/bin/minimax-code`, the
desktop entry, the icon, and the `minimax-cn://` / `minimax://` URL handlers. The
post-install script marks Chromium's `chrome-sandbox` helper as setuid root.

For the portable archive:

```bash
tar -xzf MiniMaxCode-3.1.27-linux-arm64.tar.gz
cd MiniMaxCode-3.1.27-linux-arm64
./minimax-code
```

Run the portable build with `--no-sandbox` if the kernel does not allow
unprivileged user namespaces for unconfined applications.

## What the build does

1. Extracts the NSIS installer and selects its architecture-specific payload
   (`app-arm64.7z` or `app-64.7z`).
2. Downloads the matching official Electron Linux runtime and Electron headers.
3. Extracts `app.asar`, restoring the unpacked native modules.
4. Applies the Linux-only tray patch. Electron does not emit `click` or
   `right-click` events for tray icons on Linux, so the upstream code that builds
   the context menu on right-click leaves an empty menu; the patch attaches the
   same menu with `setContextMenu()` instead. The patch covers both shapes the
   upstream build ships: since 3.1.27 the main process is a single bundle that
   inlines the tray code, while older releases keep it in
   `dist/main/modules/tray/index.js`. It then verifies that every file carrying
   the tray behaviour ends up with the menu, and fails the build when one does
   not, so a renamed anchor cannot ship an empty tray menu again.
5. Installs the Linux builds of every optional platform package declared by the
   app (`@vscode/ripgrep`, `@napi-rs/keyring`, clipboard, screenshots, computer-use
   driver, browser runtime, and so on).
6. Rebuilds `better-sqlite3` and `node-pty` against the Electron ABI with
   `node-gyp`, using the host compiler or a cross compiler, optionally against
   a sysroot that pins the C library version.
7. Verifies the compiled modules: the architecture and the required C library
   version are read from the ELF headers, and a mismatch fails the build.
8. Repacks `app.asar` with `node_modules` unpacked, assembles the runtime, and
   creates the `.deb` (or portable archive). The launcher exports
   `ELECTRON_FORCE_IS_PACKAGED=true`: without it Electron reports
   `app.isPackaged === false` when the app is started from the application menu,
   and the desktop UI then takes its source-checkout paths, so the local service
   fails with `utility runtime initialization handshake failed`.

Apart from that tray patch, no application code is changed: the desktop code
already contains Linux branches for windows, the sandbox and the terminal. The
patch is anchored on the shipped source and skips itself with a warning when a new
app release changes that code. The verification step after the patch turns that
case into a build failure, because a silently skipped patch means an empty tray
menu on Linux.

## Known limitations

- Windows-only extras are unavailable: browser profile import (`session-transfer`),
  `abe-broker`, the packaged `computer-use` payload, and Windows-only `mcode-tools`
  helpers. The related features disable themselves.
- Auto-update is disabled on Linux; upgrade by installing a newly built package.
- The first login attempt can fail with `登录失败，请重试` if a previous login was
  interrupted and its authorization lease is still active. Start the login again
  to obtain a fresh device code, or remove the stale state and restart:
  `rm ~/.minimax/auth/prod/cn/mcode-public/auth-state.json`.
- GPU acceleration depends on the host driver. If the window stays blank, start
  the app with `--disable-gpu`.
- If Chromium reports a sandbox helper error, run `minimax-code --no-sandbox`
  (portable builds) or reinstall the `.deb` so the setuid helper is restored.

Logs are written to `~/.config/MiniMax/logs/`.

## Layout

```text
desktop/
├── build-linux.sh              # build entry point
├── build-linux-verified.sh     # official-sources-only wrapper with checksum checks
├── dist/                       # generated packages (not committed)
├── assets/
│   ├── icon.png                # 256x256 application icon
│   └── launcher.sh             # portable launcher
├── debian/
│   ├── control.in              # Debian control template
│   ├── copyright
│   ├── minimax-code.desktop
│   ├── postinst
│   └── postrm
├── screenshots/
└── scripts/
    ├── asar-placeholders.mjs
    ├── check-native-modules.mjs   # architecture and C library check
    ├── check-package-deps.mjs     # runtime dependency audit
    ├── install-platform-packages.mjs
    ├── lib/elf.mjs                # ELF reader used by the checks
    └── patch-app.mjs
```
