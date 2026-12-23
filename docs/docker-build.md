# Building Docker images

Run these commands from the repository root. They build images locally; they
do not push them to a registry.

## Docker build

`docker build` reads the [Dockerfile](../Dockerfile), not the Bake file:

```bash
docker build -t g3wsuite/g3w-suite:dev .
```

By default, this builds the final `suite` stage, using the `dev` branch of
g3w-admin, the QGIS LTR channel, and no Oracle or MSSQL support. Override build
arguments as needed:

```bash
docker build --no-cache \
  --build-arg QGIS_CHANNEL=ubuntu \
  -t g3wsuite/g3w-suite:dev .
```

To build only the dependencies stage:

```bash
docker build --target deps --build-arg QGIS_CHANNEL=ubuntu \
  -t g3wsuite/g3w-suite-deps:dev .
```

## Buildx Bake

[Docker Bake](https://docs.docker.com/build/bake/) reads the targets and
variants in [docker-bake.hcl](../docker-bake.hcl). The default target is
`suite`. Build it and load the result into the local Docker image store:

```bash
docker buildx bake -f docker-bake.hcl suite --load
```

The default image is `g3wsuite/g3w-suite:dev`. The `TAG` variable controls both
the image tag and the g3w-admin branch for this target:

```bash
TAG=dev docker buildx bake -f docker-bake.hcl suite --load
```

Override a target argument or disable layer cache with:

```bash
docker buildx bake -f docker-bake.hcl suite --load --no-cache \
  --set suite.args.QGIS_CHANNEL=ubuntu
```

### Dependency variants

The `deps` target expands into these variants:

| Target | Image with default tag | QGIS | MSSQL | Oracle |
| --- | --- | --- | --- | --- |
| `deps-base` | `g3wsuite/g3w-suite-deps:dev` | Latest channel | No | No |
| `deps-ltr` | `g3wsuite/g3w-suite-deps-ltr:dev` | LTR | No | No |
| `deps-ltr-mssql` | `g3wsuite/g3w-suite-deps-ltr-mssql:dev` | LTR | Yes | No |
| `deps-mssql` | `g3wsuite/g3w-suite-deps-mssql:dev` | Latest channel | Yes | No |
| `deps-oracle` | `g3wsuite/g3w-suite-deps-oracle:dev` | Built from source | No | Yes |

Build one variant or inspect the complete matrix without building:

```bash
docker buildx bake -f docker-bake.hcl deps-base --load
docker buildx bake -f docker-bake.hcl deps --print
```

Using `deps` instead of `deps-base` builds all variants. The Oracle variant
compiles QGIS from source and takes longer. These images contain dependencies,
not the g3w-admin application; that is installed in the `suite` stage.

The dependency variants configure the GitHub Actions cache backend (`type=gha`).
Outside GitHub Actions, this backend may be unavailable; use `docker build
--target deps` as shown above or configure a cache backend for your environment.

## Docker Compose build

Compose reads the build configuration in
[docker-compose.yml](../docker-compose.yml). Build the `g3w-suite` service
without layer cache and choose a QGIS channel:

```bash
docker compose build --no-cache --build-arg QGIS_CHANNEL=ubuntu g3w-suite
```

The image tag is `g3wsuite/g3w-suite:${TAG_IMAGE:-dev}`. Compose resolves
`TAG_IMAGE` and other settings from its environment and environment file.
`COMPOSE_BAKE=true` makes Compose delegate builds to Bake using the Compose
configuration; it does not mean that the targets in `docker-bake.hcl` are
selected.

The [Makefile](../Makefile) sets `COMPOSE_BAKE=true`: `make dev` requests a
build when recreating services, while `make prod` does not. After a separate
build, `make prod` recreates the production services using their configured
images.

## Cache notes

`--no-cache` disables reuse of build layers, but does not clear
`RUN --mount=type=cache` caches. It also does not force a fresh base image;
use `--pull` when the latest base image is required.
