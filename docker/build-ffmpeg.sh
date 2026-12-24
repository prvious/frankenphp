#!/usr/bin/env bash
# Build FFmpeg and FFprobe together, with the same paths used by Media Library.
set -euo pipefail

if [[ ! "$FFMPEG_VERSION" =~ ^7\.1\.[0-9]+$ ]]; then
    echo "Expected a stable FFmpeg 7.1 patch. Run the source resolver first." >&2
    exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
url="https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz"
curl --retry 3 -fsSL "$url" -o ffmpeg.tar.xz
curl --retry 3 -fsSL "${url}.asc" -o ffmpeg.tar.xz.asc
curl --retry 3 -fsSL https://ffmpeg.org/ffmpeg-devel.asc | gpg --batch --dearmor -o ffmpeg.gpg
signature="$(gpgv --status-fd 1 --keyring "$work/ffmpeg.gpg" ffmpeg.tar.xz.asc ffmpeg.tar.xz)"
signer="$(awk '$1 == "[GNUPG:]" && $2 == "VALIDSIG" { print $NF }' <<< "$signature")"
if [[ "$signer" != FCF986EA15E6E293A5644F10B4322F04D67658D8 ]]; then
    echo "Unexpected FFmpeg release signer: ${signer:-unknown}" >&2
    exit 1
fi
tar -xJf ffmpeg.tar.xz
cd "ffmpeg-${FFMPEG_VERSION}"

# Keep native codecs and filters, and opt into external codecs explicitly.
# A private library directory avoids shadowing Debian's libav* packages.
./configure \
    --bindir=/usr/bin --libdir=/usr/local/lib/ffmpeg --enable-rpath \
    --enable-shared --disable-static --disable-debug --disable-doc --disable-ffplay \
    --disable-autodetect --enable-pthreads --enable-zlib --enable-gnutls \
    --enable-gpl --enable-libx264 --enable-libdav1d --enable-libaom \
    --enable-libvpx --enable-libtheora --enable-libwebp \
    --enable-libmp3lame --enable-libopus --enable-libvorbis

output=/out/ffmpeg
make -j "$(nproc)" install-progs DESTDIR="$output"
install -D -m 0644 COPYING.GPLv2 "$output/usr/local/share/licenses/ffmpeg/COPYING.GPLv2"
LD_LIBRARY_PATH="$output/usr/local/lib/ffmpeg" bash /runtime-packages.sh \
    "$output/usr/bin/ffmpeg" "$output/usr/bin/ffprobe" > /out/ffmpeg-runtime-packages
test -s /out/ffmpeg-runtime-packages
