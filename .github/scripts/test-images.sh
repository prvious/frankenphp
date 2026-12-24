#!/usr/bin/env bash
# Run the same acceptance checks on local PR images and on untagged release images.
set -euo pipefail

target_names="$(jq -er '.[]' <<< "$TARGETS")"
while read -r target; do
    case "$target" in
        *-dev) environment=dev ;;
        *-prod) environment=production ;;
        *) echo "Unexpected target: $target" >&2; exit 1 ;;
    esac

    case "$1" in
        local) image="frankenphp:test-${target##*-}" ;;
        registry)
            digest="$(jq -er --arg target "$target" --arg platform "$PLATFORM" \
                '.[$target][$platform]' <<< "$DIGESTS")"
            image="$IMAGE_NAME@$digest"
            docker pull --platform "$PLATFORM" "$image"
            ;;
        *) echo "Expected local or registry" >&2; exit 1 ;;
    esac

    echo "Testing $target on $PLATFORM using $image"
    args="$(jq -er --arg target "$target" '.target[$target].args' <<< "$METADATA")"
    php_version="$(jq -er .PHP_VERSION <<< "$args")"
    frankenphp_version="$(jq -er .FRANKENPHP_VERSION <<< "$args")"
    ffmpeg_version="$(jq -er .FFMPEG_VERSION <<< "$args")"
    docker run --rm --pull=never --platform "$PLATFORM" -v "$PWD/test.php:/test.php:ro" \
        -e FORCE_COLOR=1 \
        -e EXPECTED_PHP_VERSION="$php_version" \
        -e EXPECTED_FRANKENPHP_VERSION="$frankenphp_version" \
        -e EXPECTED_FFMPEG_VERSION="$ffmpeg_version" \
        "$image" php /test.php "$environment" </dev/null
done <<< "$target_names"
