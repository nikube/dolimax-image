# dolimax

`ghcr.io/nikube/dolimax:<tag>` — Dolibarr from git (any tag or branch) on a PHP + Apache
runtime equivalent to the official `dolibarr/dolibarr` image, made configurable from the environment.
One image, three independent axes:

| Axis | Where | How |
|---|---|---|
| Dolibarr version | image tag | `21.0.4`, `22.0.5`, `23.0.4`, `24.0.4`, majors (`23`), `latest`, `develop` |
| Realistic demo company | runtime | `DOLI_INIT_DEMO_REALISTIC=1` (once, lock file in the documents volume) |
| Custom modules | runtime | `DOLI_EXTRA_MODULES=<spec>,...` installed + activated through DMM on every boot; `DOLI_ACTIVATE_MODULES=modX,modY` for core modules |

DMM (DoliModuleManager) is baked in and does the installing: a spec is a hub name
(`multifilter`, looked up in DMMHub), a GitHub `owner/repo`, a git URL (monorepo
`/tree/branch/dir` works), or `spec@ref` to force a tag or a branch. Without `@ref`
the latest release compatible with the running Dolibarr is picked, so a module whose
`dmm.json` caps at an older major is refused unless forced. `DOLI_GITHUB_TOKEN` unlocks
private repos. Modules already at the wanted version are only re-activated. On a
production instance pin every spec (`multifilter@v1.2.0`): an unpinned one moves to the
newest compatible release at the next container restart. `DOLI_DMM_LICENCE=https://licence-server,dmx_key` registers a dmmback licence first, so licensed modules
can be listed as `https://licence-server/<module_id>` without any GitHub token in the container.

Plus `DOLI_CRON_KEY` stored as `CRON_KEY` (the official entrypoint writes it before
modCron exists, so the row is missing on a fresh install), and `DOLI_PHP_INI` for
php.ini lines the official `PHP_INI_*` variables do not cover (`"max_input_vars = 3000\n…"`).

Baked in for every version: PHP `ftp` and `bcmath` extensions, and an Apache rule that
refuses the usual AI/SEO crawlers and sends `X-Robots-Tag: noindex` (a private ERP has
nothing to index).

Everything else behaves like the official image: same `DOLI_*` variables, same volumes
(`/var/www/documents`, `/var/www/html/custom`), same entrypoint underneath. That
includes upgrades: with `install.lock` in the documents volume the entrypoint never
migrates by itself, Dolibarr redirects to `/install/` and the wizard (unlocked by a
`documents/upgrade.unlock` file) walks the majors one by one. While the database is
behind the files the wrapper skips its post-install steps (demo, module activation,
DMM installs, cron key): restart the container once the upgrade is done.

```bash
DOLIMAX_TAG=22.0.5 docker compose up -d      # see compose.yml for the full example
docker compose logs -f dolibarr | grep dolimax
```

Logs of the one-shot steps: `documents/generate-demo.log`, `documents/activate-modules.log`, `documents/dmm-install.log`.

## Build

Nothing comes from the official image any more. `Dockerfile` starts from
`php:${PHP_VERSION}-apache-bookworm` (the latest patch at each build; `PHP_VERSION` follows the official image of each major: 8.3 for 21, 8.4 for 22 and 23, 8.5 for 24 and develop), installs
the same extensions and Apache settings as the official image, and adds the code of `DOLI_REF`
(tag, branch or commit sha) of `DOLI_REPO`. `runtime/` holds the official entrypoint
(`docker-run.sh`, `docker-init.php`) copied unchanged from
[Dolibarr/dolibarr-docker](https://github.com/Dolibarr/dolibarr-docker): compare it with upstream
now and then, its fixes no longer arrive by themselves. A PHP security release only needs a
rebuild, and a Dolibarr release can be built the day it is tagged; a branch or a fork builds
the same way:

```bash
docker build --build-arg DOLI_REF=22.0.5 -t dolimax:22.0.5 .
docker build --build-arg DOLI_REF=22.0 -t dolimax:22.0-head .          # branch head
docker build --build-arg DOLI_REPO=nikube/dolibarr --build-arg DOLI_REF=nikubepack -t dolimax:develop .
```

On top of the sources: three CLI scripts (`install/generate-demo.php` from
[nikube/dolibarr@feature/demo-data-installer](https://github.com/nikube/dolibarr/tree/feature/demo-data-installer)
unless the ref ships its own, `activate-modules.php`, `set-cron-key.php`), the
entrypoint wrapper and DMM (`ARG DMM_REF`, a release tag of nikube/DMM). No installer
UI patch. The Dolibarr version is read from the sources at build time and handed to
`docker-run.sh` by the wrapper.

Backports of upstream fixes live in `patches/` (each file says what it brings and for
which versions). They are applied to the sources when they fit the ref and skipped
otherwise (older code, or already merged as on `develop`); the image lists the applied
ones in `/etc/dolimax-patches`. Current one: `outstanding-bills-pr41280.patch`, the
outstanding amount of a thirdparty in SQL (a customer with thousands of opened invoices
had a 15-30 s card), off by default as upstream: set `MAIN_PERF_CALCULATE_OUTSTANDING_BILLS_BY_DB`
to 1 (Setup > Other setup) to use it.

The workflow builds the matrix, boots each image with demo + DMM as a smoke test,
then pushes. Add a version: one entry in the matrix. `:develop` is one more entry,
the same `Dockerfile` on `nikube/dolibarr@nikubepack` (also tagged `develop-<sha>`).
