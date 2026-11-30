<?php
// Buy page (buy/index.php, opened from the app) → Stripe Checkout (one payment: lifetime licence for one Mac). The Mac ID and the licence name go
// with the Checkout session as metadata; webhook.php makes the licence from them when the payment is done.

declare(strict_types=1);
require __DIR__ . '/lib.php';

/** Back to the buy page (with the Mac ID and the name filled in) and a problem to show (a key of BUY_PROBLEMS). */
function back(string $problem): never {
    $query = ['mac' => (string)($_POST['mac'] ?? ''), 'name' => (string)($_POST['name'] ?? ''), 'error' => $problem];
    header('Location: ' . SITE_URL . '/buy/?' . http_build_query($query), true, 303);
    exit;
}

if ($_SERVER['REQUEST_METHOD'] !== 'POST') { back('form'); }

if (!defined('PRICE_LIFETIME') || !str_starts_with(PRICE_LIFETIME, 'price_') || PRICE_LIFETIME === 'price_...') {
    log_line('checkout: PRICE_LIFETIME is not set in config.php');
    back('setup');
}
$plan = 'lifetime';

$mac = normalized_mac((string)($_POST['mac'] ?? ''));
if ($mac === null) { back('mac'); }

$name = trim(preg_replace('/\s+/', ' ', (string)($_POST['name'] ?? '')));
if ($name === '' || mb_strlen($name) > 80) { back('name'); }

try {
    $session = stripe('POST', '/v1/checkout/sessions', [
        'mode' => 'payment',
        'line_items' => [['price' => PRICE_LIFETIME, 'quantity' => 1]],
        // Stripe Tax adds VAT on top (prices are without VAT); needs the origin address and registrations in Stripe.
        'automatic_tax' => ['enabled' => (!defined('AUTOMATIC_TAX') || AUTOMATIC_TAX) ? 'true' : 'false'],
        'tax_id_collection' => ['enabled' => 'true'],
        'billing_address_collection' => 'required',
        'metadata' => ['mac' => $mac, 'name' => $name, 'plan' => $plan],
        'payment_intent_data' => ['metadata' => ['mac' => $mac, 'name' => $name, 'plan' => $plan]],
        // An invoice (with VAT) for the customer's accounting, e-mailed by Stripe.
        'invoice_creation' => ['enabled' => 'true', 'invoice_data' => ['metadata' => ['mac' => $mac, 'name' => $name, 'plan' => $plan]]],
        'success_url' => SITE_URL . '/buy/success.php?session_id={CHECKOUT_SESSION_ID}',
        'cancel_url' => SITE_URL . '/buy/?' . http_build_query(['mac' => formatted_mac($mac), 'name' => $name]),
        'locale' => 'auto',
    ]);
} catch (Throwable $e) {
    log_line('checkout failed: ' . $e->getMessage());
    back('stripe');
}

log_line("checkout {$session['id']} $plan " . formatted_mac($mac) . " \"$name\"");
count_event('checkout');
header('Location: ' . $session['url'], true, 303);
