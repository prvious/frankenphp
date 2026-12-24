#!/usr/bin/env bash
# Export just the CLI, embedded PHP and ready-to-load extensions.
set -euo pipefail

mkdir -p /out/php
cp -a --parents /usr/local/bin/php /usr/local/lib/libphp.so \
    /usr/local/lib/php/extensions "$PHP_INI_DIR" /usr/local/share/licenses/php \
    /usr/local/lib/php/doc/{imagick,imap,pdo_sqlsrv,sqlsrv}/LICENSE /out/php/

# ldd covers the PHP binaries and shared modules. ImageMagick also loads
# format handlers at runtime, including SVG and the AVIF encoder on Trixie.
packages=/out/php-runtime-packages
bash /runtime-packages.sh /usr/local/bin/php /usr/local/lib/libphp.so \
    /usr/local/lib/php/extensions/*/*.so > "$packages"
test -s "$packages"

# Debian dropped libc-client in Trixie. Use the IMAP library and mailbox
# lock helper that the extension installer supplied for the build.
# shellcheck source=/dev/null
. /etc/os-release
if [[ "$VERSION_ID" -ge 13 ]]; then
    sed -i '/^libc-client2007e$/d' "$packages"
    cp -a --parents /usr/lib/libc-client.so.2007e* /usr/bin/mlock \
        /usr/share/doc/{libc-client2007e,mlock}/copyright /out/php/
fi

dpkg-query -W -f='${Package}\n' 'libmagickcore-*.q16-*-extra' >> "$packages"
if dpkg-query -W libheif-plugin-aomenc >/dev/null 2>&1; then
    echo libheif-plugin-aomenc >> "$packages"
fi
