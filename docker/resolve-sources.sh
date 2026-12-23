#!/usr/bin/env bash
# Read Docker Bake --print JSON from stdin and write a Bake override to stdout.
set -euo pipefail

fetch() {
    local url="$1"
    local options=(--fail --silent --show-error --location --retry 3 --retry-max-time 90
        --max-time 45 --proto '=https' --user-agent prvious-frankenphp-source-builder)
    if [[ "$url" == https://api.github.com/* && -n "${GH_TOKEN:-}" ]]; then
        options+=(--header "Authorization: Bearer ${GH_TOKEN}")
    fi
    curl "${options[@]}" "$url"
}

targets="$(jq -ce '.target
    | if type == "object" and length > 0 then . else error("No targets in Bake metadata") end')"
minors="$(jq -er '
    [.[].args.PHP_MINOR
        | if type == "string" and test("^[0-9]+\\.[0-9]+$")
          then . else error("Invalid PHP minor in Bake metadata: \(.)") end]
    | unique[]' <<< "$targets")"
releases='{}'

# Give each resolution a fresh URL. php.net can serve a cached previous release.
cachebuster="$(date +%s)"
# Minimum patch numbers for the December 2026 PHP security releases.
minimum_patches='{"8.4":29,"8.5":14}'

while IFS= read -r minor; do
    url="https://www.php.net/releases/?json&version=${minor}&cachebuster=${cachebuster}"
    php="$(fetch "$url" | jq -ce --arg minor "$minor" --argjson minimums "$minimum_patches" '
        .version as $version
        | if ($version | type == "string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$") and startswith($minor + "."))
          then . else error("Unexpected PHP release: \($version)") end
        | ($minimums[$minor] // 0) as $minimum
        | if ($version | split(".")[2] | tonumber) < $minimum
          then error("Stale PHP release: got \($version), need at least \($minor).\($minimum)")
          else . end
        | [.source[] | select(.filename == "php-\($version).tar.xz") | .sha256] as $checksums
        | if ($checksums | length) == 1 and ($checksums[0] | test("^[a-f0-9]{64}$"))
          then {PHP_VERSION: $version, PHP_SHA256: $checksums[0]}
          else error("Missing or invalid PHP archive checksum") end')"
    jq -r '"Resolved PHP \(.PHP_VERSION)"' <<< "$php" >&2
    releases="$(jq -c --arg minor "$minor" --argjson php "$php" '.[$minor] = $php' <<< "$releases")"
done <<< "$minors"

frankenphp="$(fetch https://api.github.com/repos/php/frankenphp/releases/latest | jq -er '
    if .draft == false and .prerelease == false and (.tag_name | test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))
    then .tag_name else error("Expected a stable FrankenPHP release tag") end')"
revision="$(fetch "https://api.github.com/repos/php/frankenphp/commits/${frankenphp}" | jq -er '
    .sha | if test("^[a-f0-9]{40}$") then . else error("Invalid FrankenPHP commit") end')"

# Only follow signed 7.1 patch releases. The builder verifies the archive
# against FFmpeg's pinned release signing key before extracting it.
ffmpeg="$(fetch "https://ffmpeg.org/releases/?cachebuster=${cachebuster}" | jq -Rrse '
    [scan("href=\"ffmpeg-7\\.1\\.([1-9][0-9]*)\\.tar\\.xz\\.asc\"") | .[0] | tonumber]
    | max | if . >= 6 then "7.1.\(.)" else error("Expected FFmpeg 7.1.6 or newer on the 7.1 line") end')"
echo "Resolved FFmpeg ${ffmpeg}" >&2

jq --argjson releases "$releases" --arg frankenphp "$frankenphp" --arg revision "$revision" --arg ffmpeg "$ffmpeg" '
    {target: with_entries(.value = {
        args: ($releases[.value.args.PHP_MINOR] + {
            FRANKENPHP_VERSION: $frankenphp,
            FRANKENPHP_REVISION: $revision,
            FFMPEG_VERSION: $ffmpeg
        })
    })}' <<< "$targets"
