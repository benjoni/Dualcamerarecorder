<?php
// Copy to config.php ON THE SERVER ONLY (config.php is not in git) and fill in.
// Stripe values: prices from Product catalog → DualCamRecorder, webhook secret from Developers → Webhooks.

const SITE_URL = 'https://dualrecorder.benjoni.com';

// Stripe: Developers → API keys (sk_test_… while testing, sk_live_… for real sales).
const STRIPE_SECRET_KEY = 'sk_test_...';
// Stripe: the webhook endpoint for /buy/webhook.php → Signing secret. Events: checkout.session.completed,
// checkout.session.async_payment_succeeded (and invoice.paid for subscriptions bought before the lifetime licence).
const STRIPE_WEBHOOK_SECRET = 'whsec_...';
// Price of the product DualCamRecorder (Product catalog): 200 € once, lifetime licence for one Mac, without VAT.
const PRICE_LIFETIME = 'price_...';
// VAT added by Stripe Tax (Settings → Tax: origin address and registrations must be filled in).
const AUTOMATIC_TAX = true;

// The licence signing key: the one line of
// ~/Library/Application Support/DualCamRecorder License Key/private.key
// Whoever has it can make licences – keep this file private.
const LICENSE_PRIVATE_KEY = '...';

// E-mail with the licence.
const MAIL_FROM = 'DualCamRecorder <licence@benjoni.com>';
const MAIL_COPY_TO = '';          // your address for a copy of every licence e-mail (optional)
const SUPPORT_EMAIL = 'info@benjoni.com';

// Issued licences and the shop log (names, Mac IDs, e-mails). Best outside the website folder, e.g.
// dirname(__DIR__, 2) . '/dualrecorder-shop-data'; otherwise a folder name nobody can guess.
const DATA_DIR = __DIR__ . '/data';

