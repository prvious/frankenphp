<?php

declare(strict_types=1);

const NODE_MAJOR_VERSION = 26;
const PNPM_MAJOR_VERSION = 11;

// These were inherited from the official PHP ZTS image before source builds.
const BASELINE_EXTENSIONS = ['ctype', 'curl', 'dom', 'fileinfo', 'filter', 'iconv', 'json', 'mbstring', 'openssl', 'PDO', 'pdo_sqlite', 'Phar', 'posix', 'readline', 'session', 'SimpleXML', 'sodium', 'SPL', 'sqlite3', 'tokenizer', 'xmlreader', 'xmlwriter', 'zlib', 'Zend OPcache'];

const PRODUCTION_EXTENSIONS = [...BASELINE_EXTENSIONS, 'mysqli', 'pdo_mysql', 'pgsql', 'pdo_pgsql', 'bcmath', 'gd', 'imagick', 'imap', 'pcntl', 'zip', 'intl', 'exif', 'ftp', 'xml', 'pdo_sqlsrv', 'sqlsrv', 'sockets'];

const DEV_ONLY_EXTENSIONS = ['xdebug'];

const DEV_EXTENSIONS = [
    ...PRODUCTION_EXTENSIONS,
    ...DEV_ONLY_EXTENSIONS,
];

const PRODUCTION_BINARIES = [
    'php', 'frankenphp', 'node', 'psql', 'mysql', 'supervisord', 'pgrep', 'curl', 'bash',
    'jpegoptim', 'optipng', 'pngquant', 'gifsicle', 'ffmpeg', 'ffprobe', 'svgo', 'avifenc',
    'healthcheck-horizon', 'healthcheck-octane', 'healthcheck-queue', 'healthcheck-schedule',
];

const DEV_ONLY_BINARIES = ['composer', 'pnpm', 'pnpx', 'git', 'unzip'];

const EXCLUDED_BINARIES = [
    'php-cgi', 'phpdbg', 'phpize', 'php-config', 'pecl', 'pear', 'install-php-extensions',
    'docker-php-ext-install', 'docker-php-ext-enable', 'docker-php-ext-configure', 'docker-php-source',
    'gcc', 'g++', 'cc', 'make', 'cmake', 'go', 'nasm', 'autoconf', 'dpkg-buildpackage', 'pkg-config', 're2c',
    'zsh', 'gh', 'eza', 'htop', 'nano', 'fzf', 'zoxide', 'starship', 'opencode', 'gs',
];

const DEV_BINARIES = [
    ...PRODUCTION_BINARIES,
    ...DEV_ONLY_BINARIES,
];

const PRODUCTION_BINARY_CHECKS = [
    'psql' => 'psql --version',
    'pg_dump' => 'pg_dump --version',
    'mysql' => 'mysql --version',
    'mysqldump' => 'mysqldump --version',
    'supervisord' => 'supervisord --version',
    'jpegoptim' => 'jpegoptim --version',
    'optipng' => 'optipng -version',
    'pngquant' => 'pngquant --version',
    'gifsicle' => 'gifsicle --version',
    'svgo' => 'svgo --version',
    'avifenc' => 'avifenc --version',
    'odbcinst' => 'odbcinst -q -d -n "ODBC Driver 18 for SQL Server"',
];

const DEV_ONLY_BINARY_CHECKS = [
    'composer' => 'composer --version',
    'git' => 'git --version',
    'unzip' => 'unzip -v',
];

class Colors
{
    // Control codes
    public const RESET = "\033[0m";
    public const BOLD = "\033[1m";
    public const DIM = "\033[2m";

    // Standard colors
    public const RED = "\033[31m";
    public const GREEN = "\033[32m";
    public const YELLOW = "\033[33m";
    public const BLUE = "\033[34m";
    public const MAGENTA = "\033[35m";
    public const CYAN = "\033[36m";
    public const WHITE = "\033[37m";

    // Bright colors
    public const BRIGHT_RED = "\033[91m";
    public const BRIGHT_GREEN = "\033[92m";
    public const BRIGHT_YELLOW = "\033[93m";
    public const BRIGHT_BLUE = "\033[94m";
    public const BRIGHT_MAGENTA = "\033[95m";
    public const BRIGHT_CYAN = "\033[96m";

    // Background colors
    public const BG_RED = "\033[41m";
    public const BG_GREEN = "\033[42m";
}

class Runner
{
    private array $missingExtensions = [];
    private array $missingBinaries = [];
    private array $missingSanity = [];

    public function __construct(public string $environment = 'production', private int $failures = 0) {}

    public function printHeader(string $emoji, string $title): void
    {
        $envText = paint("[{$this->environment}]", Colors::BOLD . Colors::MAGENTA);
        $header = paint("\n{$emoji} {$title}...", Colors::BOLD . Colors::BRIGHT_BLUE);

        echo "{$envText} {$header}\n";
    }

    public function check(string $name, bool $passed, ?string $hint = null): void
    {
        if ($passed) {
            $statusText = paint("[OK]", Colors::BOLD . Colors::BRIGHT_GREEN);
            $nameText = paint($name, Colors::CYAN);
            echo "{$statusText} {$nameText}\n";
            return;
        }

        $statusText = paint("[FAIL]", Colors::BOLD . Colors::BRIGHT_RED);
        $nameText = paint($name, Colors::YELLOW);
        $hintText = $hint ? paint(" - {$hint}", Colors::DIM . Colors::WHITE) : "";
        echo "{$statusText} {$nameText}{$hintText}\n";

        $this->failures++;

        if (str_starts_with($name, 'extension:')) {
            $this->missingExtensions[] = substr($name, 10);
        } elseif (str_starts_with($name, 'binary:')) {
            $this->missingBinaries[] = substr($name, 7);
        } else {
            $this->missingSanity[] = $name;
        }
    }

    public function commandExists(string $command): bool
    {
        $output = @shell_exec('command -v ' . escapeshellarg($command) . ' 2>/dev/null');

        if ($output === null) {
            $output = @shell_exec('which ' . escapeshellarg($command) . ' 2>/dev/null');
        }

        return is_string($output) && trim($output) !== '';
    }

    public function commandSucceeds(string $command): bool
    {
        $output = [];
        $exitCode = 1;

        @exec("{$command} >/dev/null 2>&1", $output, $exitCode);

        return $exitCode === 0;
    }

    public function finish(): never
    {
        if ($this->failures > 0) {
            echo "\n";

            if (!empty($this->missingExtensions)) {
                $extList = paint(implode(', ', $this->missingExtensions), Colors::YELLOW);
                echo paint("Missing extensions: ", Colors::BOLD . Colors::RED) . "[{$extList}]\n";
            }

            if (!empty($this->missingBinaries)) {
                $binList = paint(implode(', ', $this->missingBinaries), Colors::YELLOW);
                echo paint("Missing binaries: ", Colors::BOLD . Colors::RED) . "[{$binList}]\n";
            }

            if (!empty($this->missingSanity)) {
                $sanityList = paint(implode(', ', $this->missingSanity), Colors::YELLOW);
                echo paint("Failed sanity checks: ", Colors::BOLD . Colors::RED) . "[{$sanityList}]\n";
            }

            $message = "❌ Total failures: {$this->failures}";
            echo "\n" . paint($message, Colors::BOLD . Colors::BG_RED . Colors::WHITE) . "\n";
            exit(1);
        }

        echo "\n" . paint("🎉 All checks passed!", Colors::BOLD . Colors::BRIGHT_GREEN) . "\n";
        exit(0);
    }
}

function paint(string $text, string $color): string
{
    if (!posix_isatty(STDOUT) && getenv('FORCE_COLOR') !== '1') {
        return $text;
    }

    return $color . $text . Colors::RESET;
}

function extensions(Runner $runner): void
{
    $runner->printHeader("🔍", "Checking PHP Extensions");

    $extensions = $runner->environment === 'dev' ? DEV_EXTENSIONS : PRODUCTION_EXTENSIONS;

    foreach ($extensions as $extension) {
        $runner->check("extension:{$extension}", extension_loaded($extension));
    }

    $gd = function_exists('gd_info') ? gd_info() : [];
    foreach (['FreeType', 'JPEG', 'PNG', 'WebP', 'AVIF', 'XPM'] as $feature) {
        $runner->check("GD {$feature}", $gd["{$feature} Support"] ?? false);
    }
    $runner->check('FTP over TLS', function_exists('ftp_ssl_connect'));
    $drivers = class_exists(PDO::class) ? PDO::getAvailableDrivers() : [];
    foreach (['mysql', 'pgsql', 'sqlite', 'sqlsrv'] as $driver) {
        $runner->check("PDO driver:{$driver}", in_array($driver, $drivers, true));
    }

    // ImageMagick loads some coders dynamically. Loading imagick.so alone
    // cannot catch missing image format packages in a runtime-only stage.
    if (extension_loaded('imagick')) {
        foreach (['jpeg', 'png', 'webp', 'avif'] as $format) {
            try {
                $image = new Imagick();
                $image->newImage(32, 24, 'red');
                $image->setImageFormat($format);
                $info = getimagesizefromstring($image->getImageBlob());
                $runner->check("Imagick encodes {$format}", ($info['mime'] ?? null) === "image/{$format}");
            } catch (ImagickException $exception) {
                $runner->check("Imagick encodes {$format}", false, $exception->getMessage());
            }
        }
    }

    if ($runner->environment === 'production') {
        foreach (DEV_ONLY_EXTENSIONS as $extension) {
            $runner->check(
                "forbidden extension:{$extension}",
                !extension_loaded($extension),
                'must not be present in production'
            );
        }
    }
}

function binaries(Runner $runner): void
{
    $runner->printHeader("🛠️", "Checking CLI Tools & Binaries");

    $binaries = $runner->environment === 'dev' ? DEV_BINARIES : PRODUCTION_BINARIES;

    foreach ($binaries as $binary) {
        $runner->check("binary:{$binary}", $runner->commandExists($binary));
    }

    foreach (EXCLUDED_BINARIES as $binary) {
        $runner->check("excluded binary absent:{$binary}", !$runner->commandExists($binary));
    }

    $runner->check('no PHP build dependencies in environment', getenv('PHPIZE_DEPS') === false);
    // Debian slim can include signed InRelease metadata without any package lists.
    $runner->check('no APT package indexes in the image', glob('/var/lib/apt/lists/*_Packages*') === []);
    foreach (['/usr/local/include/php', '/usr/local/lib/php/build', '/usr/local/lib/php/PEAR', '/usr/src/php.tar.xz', '/usr/src/php'] as $path) {
        $runner->check("PHP build files absent:{$path}", !file_exists($path));
    }

    $binaryChecks = $runner->environment === 'dev'
        ? [...PRODUCTION_BINARY_CHECKS, ...DEV_ONLY_BINARY_CHECKS]
        : PRODUCTION_BINARY_CHECKS;

    foreach ($binaryChecks as $binary => $command) {
        $runner->check(
            "binary executable:{$binary}",
            $runner->commandSucceeds($command),
            "command failed: {$command}"
        );
    }

    if ($runner->environment === 'production') {
        foreach (['/usr/local/lib/node_modules/pnpm', '/usr/lib/git-core', '/usr/bin/composer'] as $path) {
            $runner->check("development files absent:{$path}", !file_exists($path));
        }
        foreach (DEV_ONLY_BINARIES as $binary) {
            $runner->check(
                "forbidden binary:{$binary}",
                !$runner->commandExists($binary),
                'must not be present in production'
            );
        }
    }
}

/** Exercise the video operations used by Laravel and Media Library without external fixtures. */
function video(Runner $runner): void
{
    $runner->printHeader("🎞️", "Checking Video Processing");

    $expected = getenv('EXPECTED_FFMPEG_VERSION') ?: '';
    $release = $expected !== '' ? preg_quote($expected, '/') : '7\.1\.\d+';
    foreach (['ffmpeg', 'ffprobe'] as $binary) {
        $version = shell_exec("/usr/bin/{$binary} -version 2>&1") ?? '';
        $runner->check("{$binary} release and path", preg_match("/^{$binary} version {$release}\\s/", $version) === 1, $version);
    }

    // The generated fixture below only exercises H.264 input. Keep the other upload formats available too.
    $decoders = shell_exec('ffmpeg -hide_banner -decoders 2>&1') ?? '';
    foreach (['hevc', 'libdav1d', 'prores', 'vp8', 'vp9'] as $decoder) {
        $runner->check("video decoder:{$decoder}", preg_match("/^ +V\\S+ +{$decoder} /m", $decoders) === 1);
    }

    $directory = sys_get_temp_dir() . '/video-' . bin2hex(random_bytes(8));
    mkdir($directory, 0700);
    $preview = escapeshellarg("{$directory}/preview.mp4");
    $banner = escapeshellarg("{$directory}/banner.mp4");
    $ffmpeg = 'ffmpeg -hide_banner -loglevel error -nostdin -y';
    try {
        $runner->check('one-pass H.264/AAC preview', $runner->commandSucceeds(
            "{$ffmpeg} -f lavfi -i testsrc2=size=320x180:rate=60:duration=0.5 -f lavfi -i sine=duration=0.5 "
            . "-vf scale=160:90 -c:v libx264 -b:v 300k -preset veryfast -c:a aac -b:a 96k "
            . "-metadata title=private -movflags +faststart {$preview}"
        ));
        $runner->check('poster at 0.1 seconds', $runner->commandSucceeds(
            "{$ffmpeg} -ss 0.1 -i {$preview} -frames:v 1 " . escapeshellarg("{$directory}/poster.jpg")
        ) && (@getimagesize("{$directory}/poster.jpg")[2] ?? null) === IMAGETYPE_JPEG);

        $scale = "scale=w='min(1920,iw)':h='min(1080,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2";
        $runner->check('silent H.264 banner', $runner->commandSucceeds(
            "{$ffmpeg} -i {$preview} -map 0:v:0 -an -map_metadata -1 -map_chapters -1 -vf " . escapeshellarg($scale)
            . " -fpsmax 30 -c:v libx264 -preset slow -crf 28 -x264-params aq-mode=3 -maxrate 2.5M -bufsize 5M "
            . "-profile:v high -pix_fmt yuv420p -movflags +faststart {$banner}"
        ));
        $runner->check('representative JPEG thumbnail', $runner->commandSucceeds(
            "{$ffmpeg} -i {$banner} -vf thumbnail -frames:v 1 -q:v 3 " . escapeshellarg("{$directory}/thumbnail.jpg")
        ) && (@getimagesize("{$directory}/thumbnail.jpg")[2] ?? null) === IMAGETYPE_JPEG);

        $probe = 'ffprobe -v error -show_streams -show_format -of json';
        $input = json_decode(shell_exec("{$probe} {$preview}") ?? '', true);
        $output = json_decode(shell_exec("{$probe} {$banner}") ?? '', true);
        $runner->check('preview codecs', array_column($input['streams'] ?? [], 'codec_name') === ['h264', 'aac']);
        $video = $output['streams'][0] ?? [];
        $runner->check(
            'silent banner at 30 fps without upscaling',
            count($output['streams'] ?? []) === 1 && ($video['codec_name'] ?? '') === 'h264'
                && $video['profile'] === 'High' && $video['pix_fmt'] === 'yuv420p'
                && $video['r_frame_rate'] === '30/1' && $video['width'] === 160 && $video['height'] === 90
        );
        $runner->check(
            'banner discards input metadata',
            ($input['format']['tags']['title'] ?? '') === 'private' && !isset($output['format']['tags']['title'])
        );
        foreach (['preview', 'banner'] as $name) {
            $data = (string) @file_get_contents("{$directory}/{$name}.mp4");
            $moov = strpos($data, 'moov');
            $mdat = strpos($data, 'mdat');
            $runner->check("{$name} fast start", $moov !== false && $mdat !== false && $moov < $mdat);
        }
    } finally {
        foreach (glob($directory . '/*') as $file) {
            unlink($file);
        }
        rmdir($directory);
    }
}

/** Verify both SAPIs, not just the PHP CLI used to run this test. */
function sourceRuntime(Runner $runner): void
{
    $runner->printHeader("🔨", "Checking Source-built Runtime");

    $expectedPhp = getenv('EXPECTED_PHP_VERSION') ?: getenv('PHP_VERSION') ?: '';
    $expectedFrankenphp = ltrim(getenv('EXPECTED_FRANKENPHP_VERSION') ?: getenv('FRANKENPHP_VERSION') ?: '', 'v');
    $runner->check('PHP release metadata', preg_match('/^8\.[0-9]+\.[0-9]+$/D', $expectedPhp) === 1);
    $runner->check('PHP CLI exact release', PHP_VERSION === $expectedPhp, "expected {$expectedPhp}, got " . PHP_VERSION);
    $runner->check('PHP CLI thread safety', PHP_ZTS === true);
    $runner->check('FrankenPHP release metadata', preg_match('/^[0-9]+\.[0-9]+\.[0-9]+$/D', $expectedFrankenphp) === 1);

    $version = trim(@shell_exec('frankenphp version 2>&1') ?? '');
    $runner->check(
        'FrankenPHP exact release',
        $expectedFrankenphp !== '' && preg_match('/\bFrankenPHP v?' . preg_quote($expectedFrankenphp, '/') . '(?:\s|$)/', $version) === 1,
        "expected {$expectedFrankenphp}, got {$version}"
    );

    // Reserve a local ephemeral port instead of assuming a port is unused.
    $socket = @stream_socket_server('tcp://127.0.0.1:0', $errorCode, $errorMessage);
    $runner->check('HTTP smoke-test port', is_resource($socket), $errorMessage);
    if (!is_resource($socket)) {
        return;
    }
    $address = stream_socket_get_name($socket, false);
    fclose($socket);

    $directory = sys_get_temp_dir() . '/frankenphp-smoke-' . bin2hex(random_bytes(8));
    mkdir($directory, 0700);
    $process = null;
    try {
        file_put_contents($directory . '/index.php', '<?php header("Content-Type: application/json"); echo json_encode(["version" => PHP_VERSION, "zts" => PHP_ZTS, "sapi" => PHP_SAPI, "extensions" => array_merge(get_loaded_extensions(), get_loaded_extensions(true))]);');
        file_put_contents($directory . '/Caddyfile', "{\n    admin off\n    auto_https off\n    frankenphp {\n        num_threads 2\n    }\n}\nhttp://{$address} {\n    root * {$directory}\n    php_server\n}\n");
        $process = proc_open(
            ['frankenphp', 'run', '--config', $directory . '/Caddyfile', '--adapter', 'caddyfile'],
            [0 => ['file', '/dev/null', 'r'], 1 => ['file', $directory . '/server.log', 'a'], 2 => ['file', $directory . '/server.log', 'a']],
            $pipes
        );
        $runner->check('FrankenPHP starts as runtime user', is_resource($process));
        if (!is_resource($process)) {
            return;
        }

        $response = false;
        $context = stream_context_create(['http' => ['timeout' => 1]]);
        $deadline = microtime(true) + 20;
        do {
            $response = @file_get_contents("http://{$address}/index.php", false, $context);
            if ($response !== false || !proc_get_status($process)['running']) {
                break;
            }
            usleep(100000);
        } while (microtime(true) < $deadline);

        $payload = is_string($response) ? json_decode($response, true) : null;
        $runner->check('FrankenPHP serves PHP over HTTP', is_array($payload), (string) file_get_contents($directory . '/server.log'));
        if (!is_array($payload)) {
            return;
        }
        $runner->check('embedded PHP exact release', ($payload['version'] ?? null) === $expectedPhp);
        $runner->check('embedded PHP thread safety', ($payload['zts'] ?? null) === true);
        $runner->check('embedded PHP SAPI', ($payload['sapi'] ?? null) === 'frankenphp');
        $loaded = array_map('strtolower', $payload['extensions'] ?? []);
        $required = $runner->environment === 'dev' ? DEV_EXTENSIONS : PRODUCTION_EXTENSIONS;
        foreach ($required as $extension) {
            $runner->check("embedded extension:{$extension}", in_array(strtolower($extension), $loaded, true));
        }
        if ($runner->environment === 'production') {
            $runner->check('embedded PHP has no Xdebug', !in_array('xdebug', $loaded, true));
        }
    } finally {
        if (is_resource($process)) {
            proc_terminate($process);
            $deadline = microtime(true) + 3;
            while (proc_get_status($process)['running'] && microtime(true) < $deadline) {
                usleep(100000);
            }
            if (proc_get_status($process)['running']) {
                proc_terminate($process, 9);
            }
            proc_close($process);
        }
        foreach (glob($directory . '/*') as $file) {
            unlink($file);
        }
        rmdir($directory);
    }
}

function sanity(Runner $runner): void
{
    $runner->printHeader("✅", "Running Sanity Checks");

    $modules = @shell_exec('php -m 2>/dev/null');
    $runner->check('php-cli works', is_string($modules) && trim($modules) !== '');

    $nodeVersion = trim(@shell_exec('node --version 2>/dev/null') ?? '');
    $runner->check(
        'node major version',
        str_starts_with($nodeVersion, 'v' . NODE_MAJOR_VERSION . '.'),
        'expected v' . NODE_MAJOR_VERSION . ".x, got {$nodeVersion}"
    );

    $home = getenv('HOME') ?: '/home/deploy';
    $account = posix_getpwuid(posix_geteuid());
    $runner->check('runtime user has a Bash shell', ($account['shell'] ?? null) === '/bin/bash');
    foreach (["{$home}/.oh-my-zsh", "{$home}/.zshrc", '/etc/profile.d/.env', '/config/opencode', '/data/opencode'] as $path) {
        $runner->check("interactive tooling absent:{$path}", !file_exists($path));
    }
    $runner->check(
        'no bundled fonts',
        $runner->commandSucceeds('test -z "$(find /usr/share/fonts -type f -print -quit 2>/dev/null)"')
    );

    if ($runner->environment === 'dev') {
        $pnpmVersion = trim(@shell_exec('pnpm --version 2>/dev/null') ?? '');
        $runner->check(
            'pnpm major version',
            str_starts_with($pnpmVersion, PNPM_MAJOR_VERSION . '.'),
            'expected ' . PNPM_MAJOR_VERSION . ".x, got {$pnpmVersion}"
        );

        $pnpmStorePath = trim(@shell_exec('pnpm store path 2>/dev/null') ?? '');
        $expectedPath = "{$home}/.pnpm-store";
        $runner->check(
            'pnpm store path',
            str_starts_with($pnpmStorePath, $expectedPath),
            "expected {$expectedPath}, got {$pnpmStorePath}"
        );
    } else {
        $runner->check('no pnpm store in production', getenv('pnpm_config_store_dir') === false && !file_exists("{$home}/.pnpm-store"));
    }

    $psyshPath = "{$home}/.config/psysh";
    $runner->check(
        'psysh config directory',
        is_dir($psyshPath) && is_writable($psyshPath),
        "expected writable directory {$psyshPath}"
    );

    $appProbe = @tempnam('/app', 'frankenphp-test-');
    $runner->check(
        'app directory writable',
        is_string($appProbe),
        'expected the runtime user to write to /app'
    );

    if (is_string($appProbe)) {
        @unlink($appProbe);
    }
}

/**
 * The production PHP defaults from conf.d/10-production.ini, as the prod
 * stage's environment sets them.
 */
const PRODUCTION_INI = [
    'opcache.enable' => '1',
    'opcache.memory_consumption' => '256',
    'opcache.interned_strings_buffer' => '32',
    'opcache.max_accelerated_files' => '32531',
    'opcache.validate_timestamps' => '0',
    'realpath_cache_ttl' => '600',
    'session.upload_progress.enabled' => '0',
];

function productionSettings(Runner $runner): void
{
    $runner->printHeader("⚙️", "Checking Production PHP Settings");

    foreach (PRODUCTION_INI as $setting => $expected) {
        $actual = (string) ini_get($setting);
        $runner->check("ini:{$setting}", $actual === $expected, "expected {$expected}, got {$actual}");
    }

    $runner->check('ini:expose_php', !ini_get('expose_php'), 'expected Off');

    // An app tunes a default by setting the variable on its container.
    $override = trim(@shell_exec('PHP_OPCACHE_MEMORY_CONSUMPTION=384 php -r ' . escapeshellarg('echo ini_get("opcache.memory_consumption");') . ' 2>/dev/null') ?? '');
    $runner->check('ini overridable by environment', $override === '384', "expected 384, got {$override}");

    // The runtime user serves on port 80, which takes this file capability.
    $capabilities = (string) @shell_exec('getcap /usr/local/bin/frankenphp 2>/dev/null');
    $runner->check('frankenphp may bind port 80', str_contains($capabilities, 'cap_net_bind_service'), "got: {$capabilities}");
}

function go(): never
{
    global $argv;

    $environment = $argv[1] ?? getenv('ENV') ?? 'production';

    if (!in_array($environment, ['production', 'dev'], true)) {
        echo "Usage: php test.php [production|dev]\n";
        echo "Or set ENV environment variable\n";
        exit(1);
    }

    $runner = new Runner($environment);

    extensions($runner);
    binaries($runner);
    video($runner);
    sanity($runner);
    sourceRuntime($runner);

    if ($environment === 'production') {
        productionSettings($runner);
    }

    $runner->finish();
}

go();
