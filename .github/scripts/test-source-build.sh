#!/usr/bin/env bash
# Offline regression checks for source resolution and scheduled rebuilds.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp/bin:$PATH" CALLS="$tmp/calls" GH_TOKEN=fixture-token
export FIXTURE_PHP_RELEASES='{"8.4":"8.4.29","8.5":"8.5.14","8.6":"8.6.1"}'
export FIXTURE_OLD_PHP_VERSION=8.4.28
export FIXTURE_PHP_SHA256=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
export FIXTURE_FRANKENPHP_VERSION=v1.13.5
export FIXTURE_FRANKENPHP_REVISION=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
export FIXTURE_FFMPEG_VERSION=7.1.6
mkdir "$tmp/bin"

jq -n '
    (env.FIXTURE_PHP_RELEASES | fromjson) as $releases
    | {target: (reduce ("8.4", "8.5") as $minor ({};
        reduce ("prod", "dev") as $variant (.;
            .["runner-php-\($minor | sub("\\."; "-"))-trixie-\($variant)"] = {
                target: $variant,
                args: {
                    PHP_MINOR: $minor, DEBIAN_SUITE: "trixie", PHP_VERSION: $releases[$minor],
                    FRANKENPHP_VERSION: env.FIXTURE_FRANKENPHP_VERSION,
                    FRANKENPHP_REVISION: env.FIXTURE_FRANKENPHP_REVISION,
                    FFMPEG_VERSION: env.FIXTURE_FFMPEG_VERSION
                },
                tags: ["example:test"], platforms: ["linux/amd64", "linux/arm64"]
            }
        )
    ))}' > "$tmp/metadata.json"

cat > "$tmp/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
url="${@: -1}"
printf '%s\n' "$url" >> "$CALLS"
auth=false
for arg; do [[ "$arg" != "Authorization: Bearer fixture-token" ]] || auth=true; done
case "$url" in
    https://www.php.net/releases/*)
        [[ "$auth" == false ]]
        minor="${url#*version=}"
        minor="${minor%%&*}"
        version="$(jq -er --arg minor "$minor" '.[$minor]' <<< "$FIXTURE_PHP_RELEASES")"
        [[ "$CASE" != wrong-minor ]] || version=8.3.42
        [[ "$CASE" != stale-84 || "$minor" != 8.4 ]] || version=8.4.28
        [[ "$CASE" != stale-85 || "$minor" != 8.5 ]] || version=8.5.13
        checksum="$FIXTURE_PHP_SHA256"
        [[ "$CASE" != bad-checksum ]] || checksum=invalid
        jq -n --arg version "$version" --arg sha "$checksum" \
            '{version: $version, source: [{filename: "php-\($version).tar.xz", sha256: $sha}]}'
        ;;
    https://api.github.com/repos/php/frankenphp/releases/latest)
        [[ "$auth" == true ]]
        prerelease=false
        [[ "$CASE" != prerelease ]] || prerelease=true
        jq -n --argjson prerelease "$prerelease" \
            '{tag_name: env.FIXTURE_FRANKENPHP_VERSION, draft: false, prerelease: $prerelease}'
        ;;
    "https://api.github.com/repos/php/frankenphp/commits/$FIXTURE_FRANKENPHP_VERSION")
        [[ "$auth" == true ]]
        sha="$FIXTURE_FRANKENPHP_REVISION"
        [[ "$CASE" != bad-revision ]] || sha=invalid
        jq -n --arg sha "$sha" '{sha: $sha}'
        ;;
    'https://ffmpeg.org/releases/?cachebuster=1797522967')
        [[ "$auth" == false ]]
        echo '<a href="ffmpeg-9.1.0.tar.xz.asc">'
        echo '<a href="ffmpeg-7.1.42-rc1.tar.xz.asc">'
        echo '<a href="ffmpeg-7.1.99.tar.xz">'
        [[ "$CASE" != no-ffmpeg ]] || exit 0
        echo '<a href="ffmpeg-7.1.5.tar.xz.asc">'
        if [[ "$CASE" != old-ffmpeg ]]; then
            echo "<a href=\"ffmpeg-${FIXTURE_FFMPEG_VERSION}.tar.xz.asc\">"
        fi
        ;;
    *) exit 1 ;;
esac
MOCK

cat > "$tmp/bin/date" <<'MOCK'
#!/bin/sh
case "$*" in
    "+%s") echo 1797522967 ;;
    "-u +%u") echo 2 ;;
    *) exit 1 ;;
esac
MOCK

cat > "$tmp/bin/docker" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
    *" --raw "*)
        jq -n '{manifests: [("amd64", "arm64") |
            {platform: {os: "linux", architecture: .}, digest: "sha256:\(.)"}]}'
        ;;
    *" --format "*)
        ref="${@: -1}"
        if [[ "$CASE" == missing ]]; then
            echo '{"config":{"Labels":{}}}'
            exit 0
        fi
        version="$(jq -er '.["8.4"]' <<< "$FIXTURE_PHP_RELEASES")"
        [[ "$CASE" != old-arm || "$ref" != *arm64 ]] || version="$FIXTURE_OLD_PHP_VERSION"
        ffmpeg="$FIXTURE_FFMPEG_VERSION"
        [[ "$CASE" != old-ffmpeg || "$ref" != *arm64 ]] || ffmpeg=7.1.5
        [[ "$CASE" != missing-ffmpeg ]] || ffmpeg=''
        jq -n --arg version "$version" --arg ffmpeg "$ffmpeg" '{config: {Labels: {
            "org.opencontainers.image.php.version": $version,
            "org.opencontainers.image.frankenphp.version": env.FIXTURE_FRANKENPHP_VERSION,
            "org.opencontainers.image.frankenphp.revision": env.FIXTURE_FRANKENPHP_REVISION,
            "org.opencontainers.image.ffmpeg.version": $ffmpeg
        }}}'
        ;;
    *"apt-get update"*)
        [[ "$CASE" != apt-error ]] || exit 1
        if [[ "$CASE" == apt-update ]]; then echo 1; else echo 0; fi
        ;;
    *pnpm*) echo 'pnpm is development-only' >&2; exit 1 ;;
    *"node --version; svgo --version"*)
        [[ "$CASE" != node-error ]] || exit 1
        printf 'v26.0.0\n4.0.0\n'
        ;;
    *"node --version; npm view svgo version"*)
        if [[ "$CASE" == node-update ]]; then echo v26.0.1; else echo v26.0.0; fi
        if [[ "$CASE" == svgo-update ]]; then echo 4.0.1; else echo 4.0.0; fi
        ;;
    *) echo "Unexpected Docker invocation: $*" >&2; exit 1 ;;
esac
MOCK

chmod +x "$tmp/bin/"*
# The planner fixture isolates one PHP minor and exercises both platforms.
jq '.target |= with_entries(select(.value.args.PHP_MINOR == "8.4"))' \
    "$tmp/metadata.json" > "$tmp/planner.json"

fail() { echo "FAIL: $*" >&2; exit 1; }
resolve() { CASE="$1" bash "$repo/docker/resolve-sources.sh" < "$tmp/metadata.json"; }
plan() { CASE="$1" bash "$repo/.github/scripts/plan-scheduled-build.sh" "$tmp/planner.json"; }

resolve same > "$tmp/resolved.json"
jq -e --slurpfile metadata "$tmp/metadata.json" '
    (.target | length) == 4 and all(.target | to_entries[];
        .value.args.PHP_VERSION == $metadata[0].target[.key].args.PHP_VERSION
        and .value.args.PHP_SHA256 == env.FIXTURE_PHP_SHA256
        and .value.args.FRANKENPHP_VERSION == env.FIXTURE_FRANKENPHP_VERSION
        and .value.args.FRANKENPHP_REVISION == env.FIXTURE_FRANKENPHP_REVISION
        and .value.args.FFMPEG_VERSION == env.FIXTURE_FFMPEG_VERSION)' "$tmp/resolved.json" > /dev/null
[[ "$(wc -l < "$CALLS")" -eq 5 ]] || fail "expected one lookup per PHP minor, one FrankenPHP release, one commit and one FFmpeg release list"
for minor in 8.4 8.5; do
    grep -Fxq "https://www.php.net/releases/?json&version=$minor&cachebuster=1797522967" "$CALLS" \
        || fail "missing cache buster for PHP $minor"
done

# Floors are inclusive and allow later patches, including a wider patch number.
FIXTURE_PHP_RELEASES='{"8.4":"8.4.100","8.5":"8.5.15"}' resolve same \
    | jq -e '([.target[].args.PHP_VERSION] | unique) == ["8.4.100", "8.5.15"]' > /dev/null
FIXTURE_FFMPEG_VERSION=7.1.10 resolve same \
    | jq -e '([.target[].args.FFMPEG_VERSION] | unique) == ["7.1.10"]' > /dev/null

# A new minor or suite in Bake needs no resolver changes. The compiler owns the signing keys.
printf '%s\n' '{"target":{"local-dev":{"args":{"PHP_MINOR":"8.6","DEBIAN_SUITE":"forky"}}}}' \
    | CASE=same bash "$repo/docker/resolve-sources.sh" \
    | jq -e '.target["local-dev"].args.PHP_VERSION == (env.FIXTURE_PHP_RELEASES | fromjson | .["8.6"])' > /dev/null

for scenario in stale-84 stale-85 wrong-minor bad-checksum prerelease bad-revision old-ffmpeg no-ffmpeg; do
    if resolve "$scenario" > "$tmp/output" 2> "$tmp/error"; then fail "resolver accepted $scenario"; fi
    [[ ! -s "$tmp/output" ]] || fail "resolver emitted partial output for $scenario"
    if [[ "$scenario" == stale-* ]]; then
        grep -q 'Stale PHP release' "$tmp/error" || fail "missing minimum release error for $scenario"
    fi
done

[[ "$(plan same)" == '["php-8-4-trixie-dev"]' ]] || fail "unchanged sources should rebuild only dev"
for scenario in old-arm old-ffmpeg missing-ffmpeg missing apt-update node-update svgo-update; do
    [[ "$(plan "$scenario")" == '["php-8-4-trixie-dev","php-8-4-trixie-prod"]' ]] || fail "$scenario should rebuild dev and prod"
done
if plan apt-error > "$tmp/output" 2> "$tmp/error"; then fail "planner ignored apt error"; fi
if plan node-error > "$tmp/output" 2> "$tmp/error"; then fail "planner ignored Node or SVGO failure"; fi

jq 'del(.target[].args.FFMPEG_VERSION)' "$tmp/planner.json" > "$tmp/incomplete.json"
if CASE=same bash "$repo/.github/scripts/plan-scheduled-build.sh" "$tmp/incomplete.json"; then
    fail "planner accepted an unresolved FFmpeg version"
fi

# Group only the selected targets. A dev-only refresh must never publish prod.
batches() { jq -cef "$repo/.github/scripts/build-batches.jq"; }
plan same | batches | jq -e '. == [
    {name: "php-8-4-trixie", targets: ["runner-php-8-4-trixie-dev"]}
]' > /dev/null
printf '%s\n' '["php-8-5-trixie-prod","php-8-4-trixie-dev","php-8-5-bookworm-dev","php-8-5-trixie-dev"]' \
    | batches | jq -e '. == [
        {name: "php-8-4-trixie", targets: ["runner-php-8-4-trixie-dev"]},
        {name: "php-8-5-bookworm", targets: ["runner-php-8-5-bookworm-dev"]},
        {name: "php-8-5-trixie", targets: ["runner-php-8-5-trixie-prod", "runner-php-8-5-trixie-dev"]}
    ]' > /dev/null

# Each native builder uploads one batch. Tests and tags must use the exact
# target/platform pairs selected by the planner, including dev-only runs.
variants='["php-8-4-trixie-dev","php-8-4-trixie-prod"]'
collect_digests() {
    jq -ces --argjson variants "$1" --argjson platforms '["linux/amd64","linux/arm64"]' \
        -f "$repo/.github/scripts/collect-digests.jq"
}

jq -n '
    def image($role; $arch; $hex): {
        target: "runner-php-8-4-trixie-\($role)",
        platform: "linux/\($arch)", digest: ("sha256:" + $hex * 64)
    };
    [image("dev"; "amd64"; "a"), image("prod"; "amd64"; "b")],
    [image("dev"; "arm64"; "c"), image("prod"; "arm64"; "d")]
' > "$tmp/digests.json"
collect_digests "$variants" < "$tmp/digests.json" | jq -e '
    .["runner-php-8-4-trixie-dev"]["linux/amd64"] == ("sha256:" + "a"*64)
    and .["runner-php-8-4-trixie-prod"]["linux/arm64"] == ("sha256:" + "d"*64)
' > /dev/null
jq 'map(select(.target | endswith("-dev")))' "$tmp/digests.json" \
    | collect_digests '["php-8-4-trixie-dev"]' \
    | jq -e 'keys == ["runner-php-8-4-trixie-dev"]' > /dev/null

for mutation in 'del(.[0])' '. + [.[0]]' '.[0].target = .[1].target' '.[0].target = "unselected"' \
    '.[0].platform = "linux/other"' '.[0].digest = null' '.[0].digest = "sha256:bad"' \
    '.[0].digest += "\n"' '.[0].digest = ("sha256:" + "a"*64)' '., null'; do
    jq "$mutation" "$tmp/digests.json" > "$tmp/invalid.json"
    if collect_digests "$variants" < "$tmp/invalid.json" > /dev/null 2>&1; then
        fail "accepted invalid image metadata after $mutation"
    fi
done

echo "Source resolver, scheduled build planner, build matrix and digest checks passed."
