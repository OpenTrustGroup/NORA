<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/nora-logo-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/nora-logo-light.png">
    <img alt="NORA: Nebula OS Reference Architecture" src="docs/images/nora-logo-light.png" width="560">
  </picture>
</p>

# NORA

NORA (Nebula OS Reference Architecture): the open sources of the Nebula
hypervisor with the hypervisor's kernel, zircon, built from source: Open
Trust Group's zircon, which keeps Nebula's system call interface, so that the
open garnet, HEE and REE build and run on it. It builds and runs the whole
system in QEMU.

## Get it

With [jiri](https://fuchsia.googlesource.com/jiri), Fuchsia's checkout
tool:

```sh
curl -s "https://fuchsia.googlesource.com/jiri/+/HEAD/scripts/bootstrap_jiri?format=TEXT" |
    base64 --decode | bash -s nebula
cd nebula
export PATH=$PWD/.jiri_root/bin:$PATH
cat > .jiri_manifest <<'EOF'
<manifest>
  <imports>
    <import name="NORA" manifest="manifest/NORA" root=""
            remote="https://github.com/OpenTrustGroup/NORA" remotebranch="main"/>
  </imports>
</manifest>
EOF
jiri update
nora/fetch-assets.sh   # toolchains, bazel and its downloads, QEMU's subprojects
```

`manifest/NORA` follows `main` and, for each fork of upstream and for
zircon, its branch `NORA`: `jiri update` brings the latest work. A release
is this repository's tag and, in each fork and in zircon, the tag
`NORA-<version>`, and its locked manifest `manifest/NORA-<version>` pins
every project there: this repository, the forks and zircon at that tag, the
rest at the commits `manifest/NORA` pins. To check out a release (here
v2.1.0), import that manifest at the release's tag instead:

```xml
    <import name="NORA" manifest="manifest/NORA-v2.1.0" root=""
            remote="https://github.com/OpenTrustGroup/NORA"
            revision="refs/tags/NORA-v2.1.0"/>
```

### NORA-dev

NORA-dev is NORA with the Open Trust Group's work in progress: the forks
it changes follow their branch `NORA-dev`, every other project is NORA's.
This repository has one branch, `main`, for both: to check NORA-dev out,
import `manifest/NORA-dev` in `.jiri_manifest` (above) in place of
`manifest/NORA`:

```xml
    <import name="NORA" manifest="manifest/NORA-dev" root=""
            remote="https://github.com/OpenTrustGroup/NORA" remotebranch="main"/>
```

It builds and runs as NORA does: its image, as Nebula's venus-hee, leaves
the work out. `nora/build.sh --ci` builds the test image instead, as
nebula-dev's venus-ci: zircon's venus-ci project, which has the user
pager, and the work's packages and tests. Its guest manager starts no SOS
and leaves the guests to the tests, which `fx ci-run --suite venus_all`
runs. venus_all boots the default image too, for its venus-hee tests:
build it first, then the test image.

```sh
nora/build.sh && nora/build.sh --ci
source scripts/env.sh && fx ci-run --suite venus_all
```

## Run on QEMU

```sh
nora/build.sh
source scripts/env.sh && fx run-venus -z -9 -d
```

builds zircon, the hypervisor image, linux 6.6 and its root file system,
TF-A and QEMU, and boots the hypervisor, which starts the SOS guest. NORA
has no TEE: TF-A is built without one (`--tee none`) and nothing runs in
the secure world. Besides the assets, the host needs the device-tree
compiler, `dtc` (Debian and Ubuntu: `device-tree-compiler`), which
garnet's build runs. In tmux, add `-x` to `fx run-venus`: the serial
consoles open as tmux windows rather than terminal windows.

## What is in here

- `manifest/NORA`: the projects, for jiri; `manifest/NORA-dev`, NORA-dev's;
  `manifest/NORA-<version>`: a release's, locked.
- `docs/images/`: the NORA logo, for GitHub's dark and light themes.
- `nora/`: the build (`build.sh`, which runs `build-zircon.sh` first),
  NORA's packages (`product/default/`), the assets (`fetch-assets.sh`,
  `ASSETS.sha256`, NORA-dev's `ASSETS-dev.sha256`, and `make-assets.sh`,
  which makes them from where their makers publish them), what the GN
  build reads that NORA does not carry (`gn-stubs/`), stand-ins for
  Trusty's user library, as NORA has no TEE (`trusty/`), and what writes
  a release's locked manifest (`lock-manifest.py`).
