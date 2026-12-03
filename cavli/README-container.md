# Cavli container: image + a ready bundle, nothing downloaded

One image builds cqm220-0, cqm220-3, cqm211, cqm212 and aq62. It holds the OS and light host tools only. The tools
(Qualcomm, kernel tools, compilers, caches) are a **bundle** directory that someone copies or mounts on your PC.
`cavli-container` joins the two. It downloads nothing.

## Two steps

1. **Get the bundle directory** (a copy of a `CAVLI_ROOT`): `qcom_common qcom_211 qcom_212 qcom_220 openwrt openwrt212
   kprebuilts212 yocto`, each `<name>/1.1.0/...`. Copy it from a colleague, or fill one with `cavli-setup`
   (see [README.md](README.md)). About 70 GB.
2. **Create the container**, with your own source directory:

```bash
wget https://raw.githubusercontent.com/cavli-wireless/docker/feature/cavli-setup/cavli/cavli-container && chmod +x cavli-container
./cavli-container --bundle /path/to/bundle --src /path/to/src
docker exec -it --user $(id -un) -e HOME=$HOME cavli_$(whoami) bash -l      # the command it prints
```

Options: `--name x` (container `cavli_<user>_x`, to have several), `--image <tag>` (default
`ghcr.io/cavli-wireless-public/cavli-buildenv:1.2.0`). Needs Docker and your user in the `docker` group.

## What you get

| In the container | From | Access |
|---|---|---|
| `/pkg/qct/...`, `/pkg/sectools`, `/pkg/prebuilts`, `/pkg/openwrt-prebuilt-backup`, `/pkg/prebuilts-kobuk`, ... | bundle | read-only |
| `/pkg/yocto/downloads` | overlay on the bundle's `yocto/*/downloads`; your writes go to `<src>/.cavli/dl-up` | read-write, bundle untouched |
| your `--src` directory (same path as on the host) | host | read-write |
| `$HOME` (same path as on the host), ccache, OpenWrt cache | `<src>/.cavli/` | read-write |
| `~/.ssh` | host | read-only |

You run as your own user and uid, so files you create in `--src` are yours. Set your git identity once inside
(`git config --global user.name/user.email`, `color.ui false`) before `repo init`; it is kept in `<src>/.cavli/home`.
Source sync and build commands per product: [README.md, Build](README.md#build). Check the tools: `cqm-doctor cqm220`
(or `cqm212`, `cqm211`, `aq62`).

Run the command again: if the image and arguments are the same, the container is kept (started if stopped); if not, it
is recreated and anything running in it stops. A container with this name that the script did not make is never touched.

## Build the image

```bash
docker build -f cavli/Dockerfile --build-arg IMAGE_VERSION=1.2.0 -t cavli-buildenv:1.2.0 cqm22x
docker tag cavli-buildenv:1.2.0 ghcr.io/cavli-wireless-public/cavli-buildenv:1.2.0 && docker push ghcr.io/cavli-wireless-public/cavli-buildenv:1.2.0
```

About 30 minutes (Python is built from source); the context is `cqm22x/` (entrypoint, doctor, vendored sources).
Never push over an old tag; use a new one.

## Limits

- cqm220 `build.sh` uses `sudo` for the modem and meta steps (`-m all`), which can leave root-owned files in the tree:
  `sudo chown -R -h $(id -un): <tree>` on the host.
- Keep the source path short (cqm220-0: at most 76 characters), see README.md.
- aq62 (Yocto) fetches the SELinux sources from a mirror whose branch was renamed upstream; `cavli-setup` seeds that
  into its downloads (`seed_downloads`). Check the bundle's `yocto/*/downloads` has it before an aq62 build.
- The image on ghcr.io is private until the package is made public in GitHub (package settings).
