<?php
// Visit counter without cookies and without third parties. One small JSON file per day in data/ (not served):
// page views, unique visitors, where they came from, and events (Buy clicks, checkouts, purchases …).
// Unique visitors: a hash of IP + browser with a salt that changes every day and is deleted after it –
// the IP itself is never stored and visitors cannot be followed from one day to the next.
// Country: looked up locally in geo/ (DB-IP Lite, tools/build_geo.py) – only the 2-letter code is kept.

declare(strict_types=1);

ini_set('display_errors', '0');

const STATS_EVENTS = [
    'buy' => 'Buy / Pricing clicks',
    'plan_monthly' => 'Monthly chosen',
    'plan_yearly' => 'Yearly chosen',
    'checkout' => 'Payment page opened',
    'purchase' => 'Paid (licence sent)',
    'video' => 'Video played with sound',
    'download' => 'App downloads',
    'sendlink' => 'Send-link clicks',
];

function stats_dir(): string {
    $dir = __DIR__ . '/data';
    if (!is_dir($dir)) { mkdir($dir, 0700, true); }
    return $dir;
}

function stats_is_bot(string $agent): bool {
    return $agent === '' || preg_match('/bot|crawl|spider|slurp|curl|wget|python|preview|facebookexternalhit|headless|monitor/i', $agent) === 1;
}

/** Salt of today (made on the first visit of the day; older ones are deleted). */
function stats_salt(string $day): string {
    $file = stats_dir() . "/salt-$day";
    if (!is_file($file)) {
        file_put_contents($file, bin2hex(random_bytes(16)), LOCK_EX);
        foreach (glob(stats_dir() . '/salt-*') ?: [] as $old) {
            if ($old !== $file) { @unlink($old); }
        }
    }
    return trim((string)file_get_contents($file));
}

/** Country code of an IP from geo/country4.bin or country6.bin (binary search), 'ZZ' when unknown. */
function stats_country(string $ip): string {
    $packed = @inet_pton($ip);
    if ($packed === false) { return 'ZZ'; }
    if (strlen($packed) === 16 && str_starts_with($packed, str_repeat("\0", 10) . "\xff\xff")) {
        $packed = substr($packed, 12);   // IPv4 written as IPv6
    }
    $size = strlen($packed);
    $fh = @fopen(__DIR__ . '/geo/country' . ($size === 4 ? 4 : 6) . '.bin', 'rb');
    if ($fh === false) { return 'ZZ'; }
    $record = $size + 2;
    $low = 0;
    $high = intdiv((int)fstat($fh)['size'], $record) - 1;
    $found = 'ZZ';
    while ($low <= $high) {   // last range that starts at or before the IP
        $mid = intdiv($low + $high, 2);
        fseek($fh, $mid * $record);
        $row = (string)fread($fh, $record);
        if (strcmp(substr($row, 0, $size), $packed) <= 0) {
            $found = substr($row, $size, 2);
            $low = $mid + 1;
        } else {
            $high = $mid - 1;
        }
    }
    fclose($fh);
    return preg_match('/^[A-Z]{2}$/', $found) === 1 ? $found : 'ZZ';
}

/** Changes the file of today under a lock. */
function stats_update(callable $change): void {
    $day = gmdate('Y-m-d');
    $fh = fopen(stats_dir() . "/$day.json", 'c+');
    if ($fh === false) { return; }
    flock($fh, LOCK_EX);
    $data = json_decode((string)stream_get_contents($fh), true);
    if (!is_array($data)) { $data = ['views' => 0, 'visitors' => [], 'refs' => [], 'pages' => [], 'countries' => [], 'events' => [], 'downloadCountries' => []]; }
    $data = $change($data, $day);
    ftruncate($fh, 0);
    rewind($fh);
    fwrite($fh, json_encode($data));
    fflush($fh);
    flock($fh, LOCK_UN);
    fclose($fh);
}

/** A page view (from the browser). */
function stats_view(string $page, string $referrer): void {
    $agent = (string)($_SERVER['HTTP_USER_AGENT'] ?? '');
    if (stats_is_bot($agent)) { return; }
    $ip = (string)($_SERVER['HTTP_X_FORWARDED_FOR'] ?? $_SERVER['REMOTE_ADDR'] ?? '');
    $ip = trim(explode(',', $ip)[0]);
    $country = stats_country($ip);
    stats_update(function (array $d, string $day) use ($page, $referrer, $agent, $ip, $country) {
        $d['views']++;
        $visitor = substr(hash('sha256', stats_salt($day) . "|$ip|$agent"), 0, 16);
        $d['visitors'][$visitor] = $country;   // value: country (older days have 1)
        $d['countries'][$country] = ($d['countries'][$country] ?? 0) + 1;
        $host = strtolower((string)parse_url($referrer, PHP_URL_HOST));
        $host = preg_replace('/^www\./', '', $host);
        $ref = ($host === '' || str_ends_with($host, 'benjoni.com')) ? '(direct)' : $host;
        $d['refs'][$ref] = ($d['refs'][$ref] ?? 0) + 1;
        $page = substr(preg_replace('/[^A-Za-z0-9\/._#-]/', '', $page), 0, 60) ?: '/';
        $d['pages'][$page] = ($d['pages'][$page] ?? 0) + 1;
        return $d;
    });
}

/** An event (Buy click, checkout, purchase …); unknown names are ignored. */
function stats_event(string $name): void {
    if (!isset(STATS_EVENTS[$name])) { return; }
    if ($name !== 'purchase' && stats_is_bot((string)($_SERVER['HTTP_USER_AGENT'] ?? 'server'))) { return; }
    $country = null;
    if ($name === 'download') {   // downloads also by country (only the 2-letter code is kept)
        $ip = (string)($_SERVER['HTTP_X_FORWARDED_FOR'] ?? $_SERVER['REMOTE_ADDR'] ?? '');
        $country = stats_country(trim(explode(',', $ip)[0]));
    }
    stats_update(function (array $d) use ($name, $country) {
        $d['events'][$name] = ($d['events'][$name] ?? 0) + 1;
        if ($country !== null) { $d['downloadCountries'][$country] = ($d['downloadCountries'][$country] ?? 0) + 1; }
        return $d;
    });
}

/** Days of the last $days days, newest first: [day => data]. */
function stats_days(int $days): array {
    $to = gmdate('Y-m-d');
    return stats_range(gmdate('Y-m-d', time() - ($days - 1) * 86400), $to);
}

/** Days from $from to $to (Y-m-d, UTC, both included), newest first: [day => data]. */
function stats_range(string $from, string $to): array {
    $out = [];
    for ($t = strtotime("$to 00:00:00 UTC"), $end = strtotime("$from 00:00:00 UTC"); $t >= $end; $t -= 86400) {
        $day = gmdate('Y-m-d', $t);
        $data = json_decode((string)@file_get_contents(stats_dir() . "/$day.json"), true);
        $out[$day] = (is_array($data) ? $data : []) + ['views' => 0, 'visitors' => [], 'refs' => [], 'pages' => [], 'countries' => [], 'events' => [], 'downloadCountries' => []];
    }
    return $out;
}
