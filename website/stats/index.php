<?php
// Visit statistics for Benjoni – public, no password.
// Chosen period (default: since the last reset, or the last 30 days): views, visitors, where they came from, Buy clicks → payments → purchases.

declare(strict_types=1);
require __DIR__ . '/lib.php';
require __DIR__ . '/countries.php';

// "Reset" for a new campaign: stores today's date in data/campaign-start.txt. Nothing is deleted –
// the page simply counts from that day by default; older days stay available through the dates.
$startFile = stats_dir() . '/campaign-start.txt';
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'POST' && ($_POST['action'] ?? '') === 'reset') {
    file_put_contents($startFile, gmdate('Y-m-d'), LOCK_EX);
    header('Location: ./');
    exit;
}
$campaignStart = is_file($startFile) ? trim((string)file_get_contents($startFile)) : '';
if (preg_match('/^\d{4}-\d{2}-\d{2}$/', $campaignStart) !== 1) { $campaignStart = ''; }

function h(string $t): string { return htmlspecialchars($t, ENT_QUOTES, 'UTF-8'); }
/** Flag + name of a 2-letter country code (already safe HTML). */
function country_label(string $cc): string {
    if ($cc === 'ZZ' || !isset(STATS_COUNTRIES[$cc])) { return '<span class="muted">Unknown</span>'; }
    $flag = implode('', array_map(fn($c) => '&#' . (127397 + ord($c)) . ';', str_split($cc)));
    return $flag . ' ' . h(STATS_COUNTRIES[$cc]) . ' <span class="muted">' . $cc . '</span>';
}
?><!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex, nofollow">
<title>Benjoni Video Assist – visits</title>
<style>
:root { --bg:#0c0c0d; --panel:#17171a; --line:#2a2a2e; --ink:#f2f0ea; --muted:#a3a09a; --tally:#e5342a; --amber:#f0a234; color-scheme: dark; }
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--ink); font: 16px/1.5 "Helvetica Neue", Arial, sans-serif; }
main { width: min(1100px, 100% - 32px); margin: 40px auto 64px; display: grid; gap: 28px; }
h1 { margin: 0; font-size: 34px; } h2 { margin: 0 0 12px; font-size: 20px; }
.muted { color: var(--muted); } a { color: inherit; }
.tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 12px; }
.tile { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 16px; }
.tile b { display: block; font-size: 30px; font-variant-numeric: tabular-nums; }
.tile span { color: var(--muted); font-size: 13px; }
.box { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 18px; overflow-x: auto; }
table { border-collapse: collapse; width: 100%; font-variant-numeric: tabular-nums; font-size: 14px; }
th, td { text-align: right; padding: 6px 10px; border-bottom: 1px solid var(--line); white-space: nowrap; }
th:first-child, td:first-child { text-align: left; }
th { color: var(--muted); font-weight: 600; }
.bar { display: inline-block; height: 8px; border-radius: 4px; background: var(--tally); vertical-align: middle; margin-left: 8px; }
.two { display: grid; grid-template-columns: 1fr 1fr; gap: 16px; } @media (max-width: 760px) { .two { grid-template-columns: 1fr; } }
form.login { display: grid; gap: 12px; max-width: 320px; }
input { font: inherit; padding: 10px 12px; border-radius: 8px; border: 1px solid var(--line); background: #202023; color: var(--ink); }
button { font: inherit; font-weight: 700; padding: 10px 14px; border-radius: 8px; border: 0; background: var(--tally); color: #fff; cursor: pointer; }
.err { color: #ffb3ad; }
form.period { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
form.reset { display: flex; flex-wrap: wrap; gap: 10px; align-items: center; justify-content: flex-end; margin: -4px 0 12px; font-size: 14px; } form.reset button { padding: 6px 12px; font-size: 14px; background: var(--panel); color: inherit; border: 1px solid var(--line); }
.chip { text-decoration: none; padding: 6px 12px; border-radius: 999px; border: 1px solid var(--line); background: var(--panel); font-size: 14px; }
.chip:hover { border-color: var(--muted); } .chip.on { background: var(--tally); border-color: var(--tally); color: #fff; }
.custom { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin-left: auto; font-size: 14px; color: var(--muted); }
.custom input { padding: 6px 8px; font-size: 14px; } .custom button { padding: 7px 14px; font-size: 14px; }
</style>
</head>
<body>
<main>
<?php
    // Period: ?from=YYYY-MM-DD&to=YYYY-MM-DD (UTC days, both included), default the last 30 days.
    $today = gmdate('Y-m-d');
    $valid = fn($v) => is_string($v) && preg_match('/^\d{4}-\d{2}-\d{2}$/', $v) && checkdate((int)substr($v, 5, 2), (int)substr($v, 8, 2), (int)substr($v, 0, 4));
    $ago = fn(int $n) => gmdate('Y-m-d', time() - $n * 86400);
    $to = $valid($_GET['to'] ?? null) ? min($_GET['to'], $today) : $today;
    $from = $valid($_GET['from'] ?? null) ? $_GET['from'] : ($campaignStart !== '' ? $campaignStart : gmdate('Y-m-d', strtotime("$to 00:00:00 UTC") - 29 * 86400));
    if ($from > $to) { [$from, $to] = [$to, $from]; }
    if ($from < '2025-01-01') { $from = '2025-01-01'; }
    if ((strtotime($to) - strtotime($from)) / 86400 > 730) { $from = gmdate('Y-m-d', strtotime("$to 00:00:00 UTC") - 730 * 86400); }
    $presets = ($campaignStart !== '' ? ['Since reset' => [$campaignStart, $today]] : []) + [
        'Today'      => [$today, $today],
        '7 days'     => [$ago(6), $today],
        '30 days'    => [$ago(29), $today],
        '90 days'    => [$ago(89), $today],
        'This month' => [gmdate('Y-m-01'), $today],
        'Last month' => [gmdate('Y-m-01', strtotime('first day of last month')), gmdate('Y-m-t', strtotime('first day of last month'))],
        'This year'  => [gmdate('Y-01-01'), $today],
    ];
    $fmt = fn(string $d) => date('j M Y', strtotime($d));
    $periodLabel = $from === $to ? $fmt($from) : $fmt($from) . ' – ' . $fmt($to);
    $days = stats_range($from, $to);
    $dayCount = count($days);
    $sum = fn(string $key) => array_sum(array_map(fn($d) => $key === 'visitors' ? count($d['visitors']) : $d[$key], $days));
    $event = fn(array $d, string $e) => (int)($d['events'][$e] ?? 0);
    $eventSum = fn(string $e) => array_sum(array_map(fn($d) => $event($d, $e), $days));
    $refs = []; $pages = []; $countryViews = []; $countryVisitors = []; $countryDownloads = [];
    foreach ($days as $d) {
        foreach ($d['countries'] as $c => $n) { $countryViews[$c] = ($countryViews[$c] ?? 0) + $n; }
        foreach ($d['visitors'] as $c) { if (is_string($c)) { $countryVisitors[$c] = ($countryVisitors[$c] ?? 0) + 1; } }
        foreach ($d['downloadCountries'] as $c => $n) { $countryDownloads[$c] = ($countryDownloads[$c] ?? 0) + $n; }
        foreach ($d['refs'] as $r => $n) { $refs[$r] = ($refs[$r] ?? 0) + $n; }
        foreach ($d['pages'] as $p => $n) { $pages[$p] = ($pages[$p] ?? 0) + $n; }
    }
    arsort($refs); arsort($pages); arsort($countryVisitors);
    foreach (array_keys($countryViews + $countryDownloads) as $c) { $countryVisitors[$c] ??= 0; }
    $maxCountry = max(1, ...array_values($countryVisitors ?: [0]));
    $maxViews = max(1, ...array_values(array_map(fn($d) => $d['views'], $days)));
?>
  <div style="display:flex;justify-content:space-between;align-items:baseline;gap:16px;flex-wrap:wrap">
    <h1>Visits · <?= h($periodLabel) ?></h1>
    <span class="muted">videoassist.benjoni.com · days in UTC</span>
  </div>
  <form class="reset" method="post" onsubmit="return confirm('Start counting from today (new campaign)? Older days are kept and can still be shown with the dates.')">
    <input type="hidden" name="action" value="reset">
    <span class="muted"><?= $campaignStart !== '' ? 'Counting since reset on ' . h($fmt($campaignStart)) : 'No reset yet' ?></span>
    <button type="submit">Reset – new campaign</button>
  </form>
  <form class="period" method="get">
    <?php foreach ($presets as $label => [$pf, $pt]): ?>
      <a class="chip<?= ($pf === $from && $pt === $to) ? ' on' : '' ?>" href="?from=<?= $pf ?>&amp;to=<?= $pt ?>"><?= h($label) ?></a>
    <?php endforeach; ?>
    <span class="custom">
      <label>From <input type="date" name="from" value="<?= h($from) ?>" min="2025-01-01" max="<?= $today ?>"></label>
      <label>to <input type="date" name="to" value="<?= h($to) ?>" min="2025-01-01" max="<?= $today ?>"></label>
      <button type="submit">Show</button>
    </span>
  </form>
  <div class="tiles">
    <div class="tile"><b><?= $sum('visitors') ?></b><span>Visitors (<?= $dayCount ?> <?= $dayCount === 1 ? 'day' : 'days' ?>)</span></div>
    <div class="tile"><b><?= round($sum('visitors') / max(1, $dayCount), 1) ?></b><span>Visitors per day</span></div>
    <div class="tile"><b><?= $sum('views') ?></b><span>Page views</span></div>
    <div class="tile"><b><?= $eventSum('buy') ?></b><span>Buy / Pricing clicks</span></div>
    <div class="tile"><b><?= $eventSum('checkout') ?></b><span>Payment page opened</span></div>
    <div class="tile"><b><?= $eventSum('purchase') ?></b><span>Paid</span></div>
    <div class="tile"><b><?= $eventSum('download') ?></b><span>Downloads</span></div>
    <div class="tile"><b><?= $eventSum('sendlink') ?></b><span>Send-link clicks</span></div>
  </div>
  <div class="box">
    <h2>By day</h2>
    <table>
      <tr><th>Day</th><th>Visitors</th><th>Views</th><?php foreach (STATS_EVENTS as $label): ?><th><?= h($label) ?></th><?php endforeach; ?></tr>
      <?php foreach ($days as $day => $d): ?>
      <tr>
        <td><?= h(date('D j M', strtotime($day))) ?></td>
        <td><?= count($d['visitors']) ?></td>
        <td><?= $d['views'] ?><span class="bar" style="width:<?= (int)round(80 * $d['views'] / $maxViews) ?>px"></span></td>
        <?php foreach (array_keys(STATS_EVENTS) as $e): ?><td><?= $event($d, $e) ?: '·' ?></td><?php endforeach; ?>
      </tr>
      <?php endforeach; ?>
    </table>
  </div>
  <div class="box">
    <h2>Countries</h2>
    <table><tr><th>Country</th><th>Visitors</th><th>Views</th><th>Downloads</th></tr>
    <?php foreach (array_slice($countryVisitors, 0, 30, true) as $c => $n): ?>
    <tr><td><?= country_label((string)$c) ?></td><td><?= $n ?><span class="bar" style="width:<?= (int)round(80 * $n / $maxCountry) ?>px"></span></td><td><?= $countryViews[$c] ?? 0 ?></td><td><?= ($countryDownloads[$c] ?? 0) ?: '·' ?></td></tr>
    <?php endforeach; ?>
    <?php if (!$countryVisitors): ?><tr><td class="muted">No visits with a country yet (counted since 23 Nov 2026)</td><td></td><td></td><td></td></tr><?php endif; ?>
    </table>
  </div>
  <div class="two">
    <div class="box">
      <h2>Came from</h2>
      <table><tr><th>Site</th><th>Views</th></tr>
      <?php foreach (array_slice($refs, 0, 15, true) as $r => $n): ?><tr><td><?= h((string)$r) ?></td><td><?= $n ?></td></tr><?php endforeach; ?>
      <?php if (!$refs): ?><tr><td class="muted">No visits yet</td><td></td></tr><?php endif; ?>
      </table>
    </div>
    <div class="box">
      <h2>Pages</h2>
      <table><tr><th>Page</th><th>Views</th></tr>
      <?php foreach (array_slice($pages, 0, 15, true) as $p => $n): ?><tr><td><?= h((string)$p) ?></td><td><?= $n ?></td></tr><?php endforeach; ?>
      <?php if (!$pages): ?><tr><td class="muted">No visits yet</td><td></td></tr><?php endif; ?>
      </table>
    </div>
  </div>
  <p class="muted">Counted without cookies: a visitor is recognised only within one day (IP and browser, hashed with a salt that is deleted daily); no IP is stored, only the country looked up from it on this server. Bots and browsers that block scripts are not counted. Countries since 23 Nov 2026 – <a href="https://db-ip.com">IP Geolocation by DB-IP</a>.</p>
</main>
</body>
</html>
