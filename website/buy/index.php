<?php
// Buy page, opened from the app (Benjoni Video Assist → License… → Buy a License…) with the ID of that Mac:
// buy/?mac=ABCD-EFGH-JKMN-PQRS. The buyer only fills in the name for the licence; checkout.php goes on to Stripe.
// Without a Mac ID the page says how to get here from the app – the website itself never asks for the ID.

declare(strict_types=1);
require __DIR__ . '/lib.php';

$mac = normalized_mac((string)($_GET['mac'] ?? ''));
$problem = BUY_PROBLEMS[(string)($_GET['error'] ?? '')] ?? '';
$name = trim((string)($_GET['name'] ?? ''));
?><!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Benjoni Video Assist – buy a licence</title>
<link rel="stylesheet" href="shop.css">
</head>
<body>
<main class="box">
  <a class="brand" href="<?= h(SITE_URL) ?>/"><img src="../media/icon.png" alt="">Benjoni Video Assist</a>
<?php if ($mac === null): ?>
  <span class="kicker">Lifetime licence · 200 €</span>
  <h1>Buy from the app</h1>
  <p>The licence is made for your Mac, so it is bought right from Benjoni Video Assist – the app fills in the ID of the Mac for you.</p>
  <ol class="steps">
    <li><a href="<?= h(download_url()) ?>" onclick="navigator.sendBeacon('../stats/hit.php?e=download')">Download Benjoni Video Assist</a> and install it (macOS 14 or later). Already installed? Make sure it is the newest version.</li>
    <li>Open <b>Benjoni Video Assist → License…</b> and press <b>Buy a License…</b>.</li>
    <li>Fill in the name or company for the licence and pay. The licence comes by e-mail.</li>
  </ol>
  <p class="muted">Questions: <a href="mailto:<?= h(SUPPORT_EMAIL) ?>"><?= h(SUPPORT_EMAIL) ?></a></p>
<?php else: ?>
  <span class="kicker">Lifetime licence</span>
  <h1>Buy a licence</h1>
  <p>All of Benjoni Video Assist on this Mac, with every update – for good. Pay once by card; the licence comes by e-mail right after the payment.</p>
  <?php if ($problem !== ''): ?><p class="error"><?= h($problem) ?></p><?php endif; ?>
  <form class="buyform" action="checkout.php" method="post">
    <input type="hidden" name="mac" value="<?= h(formatted_mac($mac)) ?>">
    <div class="plan"><span>Lifetime licence</span><b>200 €<small> once</small></b></div>
    <label>Licensed to
      <input type="text" name="name" required maxlength="80" placeholder="Name or company" value="<?= h($name) ?>" autofocus>
      <span class="muted">Shown in the app's License window and on the licence.</span>
    </label>
    <p class="muted">For the Mac <span class="mono"><?= h(formatted_mac($mac)) ?></span></p>
    <button class="btn live" type="submit">Continue to payment</button>
    <p class="muted small">Price without VAT – VAT is added at checkout where it applies. E-mail and billing details are asked on the secure payment page (Stripe).</p>
  </form>
<?php endif; ?>
</main>
</body>
</html>
