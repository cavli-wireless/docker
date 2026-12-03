# Cavli build container: one download, one `docker run`

One image builds cqm220-0, cqm220-3, cqm211, cqm212 and aq62. All tools and caches live in one host directory that
you mount on `/pkg`.

```bash
IMG=ghcr.io/cavli-wireless-public/cavli-buildenv:1.3.0
```

## 1. Download the bundle (once per PC)

```bash
wget https://raw.githubusercontent.com/cavli-wireless/docker/feature/cavli-setup/cavli/cavli-download
bash cavli-download ~/cavli-pkg
```

- Needs `curl`, `tar`, `zstd`, and for the Qualcomm tools `gh` with an account in `cavli-wireless`
  (it asks for a login if there is none).
- Fewer products: `bash cavli-download ~/cavli-pkg cqm220`. App build only, no Qualcomm tools: add `--no-qcom`
  (`cqm-doctor` then reports the Qualcomm tools as missing).
- Everything is about 70 GB on disk; keep some 20 GB more free while it downloads.
- Stopped or failed: run the same command again, it resumes.
- After PR #2 is merged, replace `feature/cavli-setup` with `main` in the URL.

## 2. Create the container

```bash
mkdir -p ~/src                      # make it yourself, so that it belongs to you
docker run -it --name cavli -v ~/cavli-pkg:/pkg -v ~/src:/work $IMG
```

You are in `/work` (your `~/src`), as user `builder` with your uid, so the files are yours. Leave with `exit`.

| Next time | Command |
|---|---|
| enter again | `docker start -ai cavli` |
| second terminal | `docker exec -it --user builder cavli bash -l` |
| check the tools | `cqm-doctor cqm220` (or `cqm212`, `cqm211`, `aq62`) |

- Need your SSH key inside (`repo sync`): add `-v ~/.ssh:/home/builder/.ssh:ro` to the `docker run`.
- Git identity and ccache stay in the container; `docker rm` drops them.
- Another PC without downloading: copy `~/cavli-pkg` (`rsync -aH`), then step 2. Qualcomm tools are NDA material.
- Source sync and build commands per product: [README.md, Build](README.md#build).

## Build the image

```bash
docker build -f cavli/Dockerfile --build-arg IMAGE_VERSION=1.3.0 -t cavli-buildenv:1.3.0 cqm22x
docker tag cavli-buildenv:1.3.0 ghcr.io/cavli-wireless-public/cavli-buildenv:1.3.0
docker push ghcr.io/cavli-wireless-public/cavli-buildenv:1.3.0
```

The context is `cqm22x/` (entrypoint, doctor, vendored sources). Never push over an old tag.
The download pins (names, sha256) are in `cavli/cavli-download`.

## Limits

- cqm220 `build.sh` uses `sudo` for the modem and meta steps (`-m all`), which can leave root-owned files in the tree:
  `sudo chown -R -h $(id -un): <tree>` on the host.
- aq62 (Yocto) fetches the SELinux sources from a mirror whose branch was renamed upstream; `cavli-download` does not
  seed it (`cavli-setup` does, `seed_downloads`).
- The image on ghcr.io is private until the package is made public in GitHub (package settings).
