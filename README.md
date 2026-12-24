# FrankenPHP Docker Images

[FrankenPHP](https://frankenphp.dev) images for running Laravel apps, workers and scheduled jobs. The development tags add dependency managers and Xdebug.

## Quick Start

```bash
# Development with Composer, pnpm, Git and Xdebug
docker pull ghcr.io/prvious/frankenphp:php8.5-dev

# Production
docker pull ghcr.io/prvious/frankenphp:php8.5
```

## What's Included

| Capability | Production and development | Development only |
|---|---|---|
| PHP | Thread-safe PHP CLI and FrankenPHP, OPcache | Xdebug |
| Database | MySQL and PostgreSQL 17 clients and dump tools, PDO and SQL Server drivers | |
| JavaScript | Node.js 26 for SSR | pnpm 11 and pnpx |
| Dependency management | | Composer, Git and unzip |
| Media | FFmpeg and FFprobe 7.1, GD, Imagick, jpegoptim, optipng, pngquant, gifsicle, avifenc and SVGO | |
| Processes | Supervisor, curl, pgrep and Laravel health checks | |

Both images include mysqli, pdo_mysql, pgsql, pdo_pgsql, sqlsrv, pdo_sqlsrv,
SQLite, bcmath, imap, pcntl, zip, intl, exif, ftp, XML and sockets. The
`deploy` user has a plain Bash shell. Supervisor requires Python 3, and the
MariaDB and PostgreSQL client packages require Perl. The container health
check uses curl, and the queue and scheduler checks use pgrep.

Only the build stages contain the compiler, PHP headers, PECL and extension
installer. Running Artisan, serving SSR and processing media use the
compiled binaries and libraries.

## Available Tags

The entries below illustrate the configured PHP minor tag format:

| Tag | Description |
|-----|-------------|
| `php8.5` | PHP 8.5 production |
| `php8.5-dev` | PHP 8.5 development |
| `php8.4` | PHP 8.4 production |
| `php8.4-dev` | PHP 8.4 development |
| `latest` | Latest supported PHP production |
| `latest-dev` | Latest supported PHP development |

The workflow publishes the latest stable PHP patch in each configured minor line (8.4 and 8.5) and the latest stable FrankenPHP release. PHP and FrankenPHP are compiled from source; neither official image is used. Unqualified tags use Debian Trixie. For Debian Bookworm, insert `-bookworm` before the optional `-dev` suffix: `php8.5-bookworm`, `php8.5-bookworm-dev`, `latest-bookworm`, or `latest-bookworm-dev`. All images support `linux/amd64` and `linux/arm64`.

## Usage with Laravel

```yaml
# docker-compose.yml
services:
  app:
    image: ghcr.io/prvious/frankenphp:php8.5-dev
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - .:/app
    working_dir: /app
```

### Moving from the dev container images

Run `composer install`, `pnpm install` and your asset build in CI or a
matching `-dev` build stage. Copy the resulting application, including
`vendor/`, built assets and any SSR bundle and dependencies, into the
production image. The PHP Zip extension remains available in both variants.

Use `docker compose exec app bash` for a shell and `php artisan` for Artisan.
The images no longer install Zsh, aliases, prompt plugins, OpenCode or editor
and terminal tools. For another native PHP extension, add it to the
`php-extensions` builder in this repository, then rebuild. The packaging
step copies compiled modules and their ini files, and detects linked libraries.
Add any dependencies loaded dynamically to the runtime package list.

Fontconfig can still list Debian font packages as dependencies. The images
omit font files and Ghostscript. Supply fonts for applications that render
text. For PDF previews, include the required PHP packages in your CI build,
install Ghostscript and fonts in your app image, and check the ImageMagick
policy for PDF input.

### Health Checks

Built-in health check scripts for Laravel services:

```bash
healthcheck-horizon   # Check Laravel Horizon
healthcheck-octane    # Check Laravel Octane
healthcheck-queue     # Check queue workers
healthcheck-schedule  # Check scheduler
```

### Video processing

Both images provide `/usr/bin/ffmpeg` and `/usr/bin/ffprobe`. These paths work
with Spatie Media Library and Laravel FFmpeg. Install the relevant Composer
packages in your application.

The build supports probing uploads, taking JPEG frames by timestamp or with
the `thumbnail` filter, resizing, and encoding H.264/AAC MP4s with
`libx264` and `+faststart`. It can read HEVC phone videos, AV1, ProRes and
WebM. It also includes AV1 encoding through libaom, VP8/VP9, Opus, Vorbis,
MP3, Theora, WebP and HTTPS.

This is a headless CPU build. It omits FFplay, GPU acceleration, libx265
encoding and some optional filters from Debian's FFmpeg package, including
`drawtext` and `subtitles`. Check `ffmpeg -encoders` and `ffmpeg -filters` if
your application needs other features.

## Building Locally

Docker Buildx, Bash, curl and jq are required. Build and load `frankenphp:dev` for your local platform:

```bash
bash docker/build-local.sh
```

The local build uses Trixie and the PHP minor behind the `latest-dev` tag.
Set `LATEST=8.4` to select PHP 8.4 and `GH_TOKEN` if GitHub's anonymous API rate limit is a problem.

To build the full PHP, Debian, variant and platform matrix, resolve releases once
and pass the result to Bake:

```bash
sources="$(mktemp)"
docker buildx bake --print | bash docker/resolve-sources.sh > "$sources"
docker buildx bake -f docker-bake.hcl -f "$sources"
rm "$sources"
```

To select minor lines, set `PHP_VERSION` (for example, `export PHP_VERSION=8.5`)
before both commands. Keep the resolved JSON if you need to retry the same
source revisions. The PHP build verifies the archive checksum and upstream
release signature before compiling the CLI, ZTS shared library and bundled
extensions together. The images omit `php-cgi` and `phpdbg`. Only the
builder stages run `install-php-extensions` and compile native code.
The FrankenPHP build checks out the resolved commit and uses its Go module
locks and the same PHP library. The PHP version is part of the cgo cache
key so a shared builder can switch PHP versions safely. Each build runs
the embedded PHP CLI before copying the server into the runtime.
The build uses Debian, Go and Node images, downloads PECL extensions and
copies Composer into the development variant.
If a later stable FrankenPHP release requires a newer Go major/minor,
update `GO_VERSION` at the top of the Dockerfile.

### Source updates

`docker/resolve-sources.sh` adds a timestamp to each PHP release lookup to avoid
stale CDN responses. It logs the selected versions and stops before building
if a release falls below the minimum patch for its minor line. Newer stable
patches are accepted automatically. When raising the minimums, update
`minimum_patches` in the resolver and the boundary cases in
`.github/scripts/test-source-build.sh`.

The resolver selects the newest signed 7.1 patch listed in the
[FFmpeg release archive](https://ffmpeg.org/releases/), starting at 7.1.6.
`docker/build-ffmpeg.sh` verifies the archive using the
[FFmpeg release signing key](https://ffmpeg.org/download.html) before building.
FFmpeg has its own build stage so a PHP update can reuse it. Debian provides
the external codec libraries and updates them through apt.

## Manually Rebuilding Published Images

After this workflow change is integrated into the default branch (`main`), open **Actions → build image → Run workflow**, select `main`, and run it. You can also use:

```bash
gh workflow run pipeline.yml --ref main
```

Manual runs refresh floating dependencies, build and test the full PHP/OS/variant/platform matrix, and publish the existing image tags after the tests pass. `pull = true` continues to fetch current base images. Manual runs selecting any other branch or tag are skipped to keep publication on `main`.

## Scheduled Builds

The daily build always rebuilds the development images. It rebuilds and republishes the production images only when something under them changed, so servers running them do not pull new layers for nothing:

- a new PHP patch, FrankenPHP release or FFmpeg 7.1 patch,
- a pending update for an installed Debian, PostgreSQL or Microsoft package,
- a new Node 26 or SVGO release,
- and every Monday for updates such as Go and PHP extensions.

`.github/scripts/plan-scheduled-build.sh` makes that decision and writes its reasons to the run's summary. If it cannot decide, every image is rebuilt.

CI builds the selected dev and production targets together for each PHP
minor, Debian suite and architecture. Pull requests run `test.php` against
local images on the build runner without pushing to GHCR.

Publishing builds push by digest and upload only the digest records. CI
checks that every selected target has a distinct digest for each platform.
Fresh native runners pull those exact digests from public GHCR and run
`test.php` without package write access. Only after every test passes does
CI use the same digests to create the multi-platform tags.

Weekly and manual builds refresh the PECL extensions, including development-only Xdebug.
Daily builds check for package upgrades in a separate layer and refresh
the development dependencies, including pnpm and Composer.

The runtime stages share a BuildKit cache of APT indexes for each Debian
suite and architecture. Each refresh still runs `apt-get update`. A builder
can reuse unchanged indexes after checking with the repositories. A fresh
builder downloads them on first use. The indexes stay out of both images.

For local builds, `EXTENSIONS_REFRESH`
defaults to `REFRESH`. Keep `EXTENSIONS_REFRESH` fixed across builds to update
runtime packages without recompiling extensions.

## Configuration

The container runs as user `deploy` (UID 1000). Key paths:

- **App**: `/app`
- **pnpm store (dev only)**: `/home/deploy/.pnpm-store`
- **Caddy data**: `/data/caddy`
- **Caddy config**: `/config/caddy`

Environment variables:

- `SERVER_NAME=:80` - Caddy server name
- `TZ=UTC` - Timezone

### Production PHP Settings

The production images add `conf.d/10-production.ini`. Each setting reads an environment variable, so an app changes it on its container instead of shipping an ini file:

| Variable | Default | Setting |
|----------|---------|---------|
| `PHP_OPCACHE_ENABLE` | `1` | `opcache.enable` |
| `PHP_OPCACHE_MEMORY_CONSUMPTION` | `256` | `opcache.memory_consumption` (MB) |
| `PHP_OPCACHE_INTERNED_STRINGS_BUFFER` | `32` | `opcache.interned_strings_buffer` (MB) |
| `PHP_OPCACHE_MAX_ACCELERATED_FILES` | `32531` | `opcache.max_accelerated_files` |
| `PHP_OPCACHE_VALIDATE_TIMESTAMPS` | `0` | `opcache.validate_timestamps` |
| `PHP_OPCACHE_REVALIDATE_FREQ` | `2` | `opcache.revalidate_freq` (only with timestamps on) |
| `PHP_REALPATH_CACHE_SIZE` | `4096K` | `realpath_cache_size` |
| `PHP_REALPATH_CACHE_TTL` | `600` | `realpath_cache_ttl` (seconds) |
| `PHP_SESSION_UPLOAD_PROGRESS_ENABLED` | `0` | `session.upload_progress.enabled` |

`expose_php` is always `Off`. With `PHP_OPCACHE_VALIDATE_TIMESTAMPS=0`, PHP never notices a changed PHP file: deploy a new container rather than editing files in a running one, and set it to `1` where code is mounted from the host. The file leaves memory, upload, post and execution-time limits alone, because PHP reads `conf.d` after `php.ini` and would override what apps set in their own `php.ini`.

## License

[MIT](LICENSE)
