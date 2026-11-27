<?php
// Buy form → Stripe Checkout (one payment: lifetime licence for one Mac). The Mac ID and the licence name go
// with the Checkout session as metadata; webhook.php makes the licence from them when the payment is done.

declare(strict_types=1);
require __DIR__ . '/lib.php';

function back(string $problem): never {
    header('Location: ' . SITE_URL . '/?buy_error=' . rawurlencode($problem) . '#buy', true, 303);
    exit;
}

if ($_SERVER['REQUEST_METHOD'] !== 'POST') { back('Please use the form.'); }

if (!defined('PRICE_LIFETIME') || !str_starts_with(PRICE_LIFETIME, 'price_') || PRICE_LIFETIME === 'price_...') {
    log_line('checkout: PRICE_LIFETIME is not set in config.php');
    back('Buying is not possible right now. Please write to support@benjoni.com.');
}
$plan = 'lifetime';

$mac = normalized_mac((string)($_POST['mac'] ?? ''));
if ($mac === null) { back('The Mac ID is not complete – copy it from DualCamRecorder → License… (e.g. ABCD-EFGH-JKMN-PQRS).'); }

$name = trim(preg_replace('/\s+/', ' ', (string)($_POST['name'] ?? '')));
if ($name === '' || mb_strlen($name) > 80) { back('Fill in the name the licence is for (person or company).'); }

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
        'cancel_url' => SITE_URL . '/#buy',
        'locale' => 'auto',
    ]);
} catch (Throwable $e) {
    log_line('checkout failed: ' . $e->getMessage());
    back('The payment page could not be opened. Please try again in a moment.');
}

log_line("checkout {$session['id']} $plan " . formatted_mac($mac) . " \"$name\"");
count_event('checkout');
header('Location: ' . $session['url'], true, 303);
