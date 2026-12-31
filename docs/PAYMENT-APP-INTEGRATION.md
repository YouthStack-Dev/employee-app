# Payment App Integration Guide (Handover)

Reference for app agents verifying or building MealFleet payment UI. Covers the
payment lifecycle, exact API contracts, what was implemented in each app, known
gaps and a verification checklist.

Context: production is **test-only** (no real users). Employee payments were
enabled in release 0.13 (`EMPLOYEE_PREPAID` payment mode; `HYBRID` remains
frozen). Companion documents:

- `docs/release/0.13/FOOD-PAYMENT-ENABLEMENT.md` — what changed and why
- `docs/api/README.md` — full API reference (payment section near "Payments")
- `docs/LOCAL_EMPLOYEE_PREPAID_TESTING.md` — payment-mode switching
- Payment test runbook + Cashfree checkout harness:
  `…/T/opencode/cashfree-payment-testing/RUNBOOK.md` and `checkout-harness.html`

## 1. Environments

| What | Value |
|---|---|
| MealFleet API (prod) | `https://api.meal.mltcorporatesolutions.com` |
| MealFleet API (local) | `http://localhost:8001` (all paths below under `/api/v1`) |
| Fleet Manager (tokens) | `https://api.mltcorporate.com` (web app proxy `/fleet-api`) |
| Cashfree | `SANDBOX` → `sandbox.cashfree.com/pg`, `PRODUCTION` → `api.cashfree.com/pg` (chosen per **vendor gateway account**, not by the client) |
| Return URL (prod) | `https://api.meal.mltcorporatesolutions.com/payment/return?payment_id=<id>` (server-appended) |

## 2. Identity model

- All MealFleet calls: `Authorization: Bearer <Fleet access token>`. MealFleet
  validates it via Fleet introspection; tenant/office/vendor come from the token.
- **Employee tokens** may create bookings and payments; **food-vendor tokens**
  manage gateways, refunds and see their own bookings' payments. A vendor can
  never initiate a payment (`403 FOOD_EMPLOYEE_REQUIRED`).
- Fleet employee login contracts (from Fleet Manager frontend):
  - Password: `POST /api/v1/auth/employee/login` `{ tenant_id, username, password }`
    (`username` = employee email).
  - Email OTP: `POST /api/v1/auth/employee/web/request-otp` `{ tenant_id, email }`
    then `POST /api/v1/auth/employee/web/verify-otp` `{ tenant_id, email, otp }`.
  - Both return `{ data: { access_token, refresh_token, user } }`.
  - Vendor login (unchanged): `POST /api/v1/auth/food-vendor/login`
    `{ tenant_id, username, password }`.
- Session check: `GET /api/v1/session`.

## 3. Payment lifecycle

```
booking (POST /bookings)
  COMPANY_POSTPAID or zero total → CONFIRMED            (no payment possible)
  EMPLOYEE_PREPAID + nonzero    → PENDING_PAYMENT
payment (POST /bookings/{id}/payments) → PENDING
  signed webhook SUCCESS  ─┐
  reconcile provider SUCCESS ─┴→ payment SUCCEEDED → booking CONFIRMED (+NEW)
  provider FAILED/USER_DROPPED/CANCELLED → payment FAILED (booking stays)
refund (POST /vendors/me/bookings/{id}/refunds) on a paid booking
```

Money movement is between employee and the vendor's own Cashfree merchant
account; MealFleet never holds funds. Prices always come from server-side
publication snapshots — clients never send amounts.

## 4. API contracts

### 4.1 Vendor payment gateway (vendor token)

```http
POST /api/v1/vendors/me/payment-gateways            # create-or-update by gateway_code
{ "gateway_code": "CASHFREE", "environment": "SANDBOX" | "PRODUCTION",
  "client_id": "...", "client_secret": "...",
  "merchant_account_ref": "optional", "preferred": true }
→ 201 { id, gateway_code, environment, merchant_account_ref, is_active, is_preferred, created_at }
GET  /api/v1/vendors/me/payment-gateways            → 200 [same shape]
```
Secrets are encrypted at rest and **never returned**. Re-POSTing replaces
`client_id`/`client_secret` (no "keep unchanged" mode). Required for payments:
a preferred active gateway, else `409 FOOD_VENDOR_PAYMENT_GATEWAY_NOT_CONFIGURED`.

### 4.2 Create payment (employee token, mandatory Idempotency-Key)

```http
POST /api/v1/bookings/{booking_id}/payments
Headers: Idempotency-Key: <8-100 chars, one per attempt, UUID fine>
Body:    { "customer_phone": "9876543210" }        # ^[6-9][0-9]{9}$
→ 201 { id, booking_id, gateway_code, gateway_order_id, payment_session_id,
        checkout_mode: "HOSTED_CHECKOUT", checkout_environment: "SANDBOX",
        amount: "240.00", currency: "INR", status: "PENDING", created_at }
```
Errors: `409 FOOD_COMPANY_PAID_BOOKING` (tenant is COMPANY_POSTPAID),
`FOOD_BOOKING_ALREADY_CONFIRMED`, `FOOD_BOOKING_NOT_PAYABLE`,
`FOOD_PAYMENT_ALREADY_SUCCEEDED`, `IDEMPOTENCY_KEY_REUSED`;
`404 FOOD_BOOKING_NOT_FOUND`; `403 FOOD_EMPLOYEE_REQUIRED` (vendor token).
Same Idempotency-Key → returns the **same** payment (safe retries).

### 4.3 Read / reconcile payments

```http
GET  /api/v1/payments/{payment_id}                  # employee (beneficiary) OR serving vendor
→ { id, booking_id, gateway_code, gateway_order_id, amount, currency,
    status: "PENDING"|"SUCCEEDED"|"FAILED", gateway_payment_id, paid_at, created_at }
POST /api/v1/payments/{payment_id}/reconcile        # same scope; server-side provider check
→ PaymentStatusOut
GET  /api/v1/vendors/me/bookings/{booking_id}/payments   # vendor token
→ [ PaymentStatusOut ]   (empty when unpaid; 404 for other vendors' bookings)
```
Reconcile is the safe fallback when a webhook is delayed: it never trusts
browser callbacks and re-verifies order/amount/currency server-side.

### 4.4 Cashfree hosted checkout (web)

There is **no payment URL** — the JS SDK is required (Cashfree removed
`payment_link`):

```html
<script src="https://sdk.cashfree.com/js/v3/cashfree.js"></script>
<script>
  const cashfree = Cashfree({ mode: payment.checkout_environment.toLowerCase() });
  await cashfree.checkout({
    paymentSessionId: payment.payment_session_id,
    redirectTarget: "_self",                       // or _blank / _modal
    returnUrl: window.location.href,
  });
</script>
```
After the attempt, **always** re-read `GET /api/v1/payments/{id}` (or call
reconcile) — never confirm from the browser callback. The signed webhook
`POST /api/v1/webhooks/cashfree` (`x-webhook-signature`, `x-webhook-timestamp`)
is authoritative and idempotent.

### 4.5 Payment return page

`GET /payment/return?payment_id=<id>` — public, `Cache-Control: no-store`,
server-rendered status (successful / pending / failed), 404 for unknown ids.
The backend appends `?payment_id=` to `PAYMENT_RETURN_URL` at payment creation.

### 4.6 Refunds (vendor token)

```http
POST /api/v1/vendors/me/bookings/{booking_id}/refunds
Headers: Idempotency-Key: <8-100 chars>
Body:    { "reason": "3-500 chars", "amount": "optional partial, else full" }
→ 201 { id, booking_id, payment_id, refund_type, gateway_code, gateway_refund_id,
        amount, currency, status, reason, company_credit_reference,
        provider_status_description, refund_arn, processed_at, created_at }
GET  /api/v1/refunds/{refund_id}                    → RefundOut
POST /api/v1/refunds/{refund_id}/reconcile          → RefundOut
```

### 4.7 Employee menu/booking (for payment preconditions)

```http
GET /api/v1/menus/published?service_date=YYYY-MM-DD
→ [ { id (publication_id), menu_id, office_id, service_date,
      meal_type: "BREAKFAST"|"LUNCH"|"DINNER", food_type, status,
      items: [ { id (publication_item_id), menu_item_id, item_name, description,
                 price: "240.00", is_available, dietary_type, sort_order } ] } ]
GET  /api/v1/menus/availability?date_from&date_to
POST /api/v1/bookings
  { "publication_id", "items": [ { "publication_item_id", "quantity": 1 } ] }
→ 201 { id, ..., status: "PENDING_PAYMENT"|"CONFIRMED", total_amount,
        items: [ { item_name, dietary_type, unit_price, quantity, line_total } ] }
GET  /api/v1/bookings?service_date=...   → [BookingOut]   (no per-booking GET detail)
```
Errors worth handling: `FOOD_BOOKING_ALREADY_EXISTS` (one booking per
publication per employee), `FOOD_DAILY_MEAL_LIMIT_EXCEEDED`,
`FOOD_MENU_ITEM_UNAVAILABLE`, `FOOD_BOOKING_NOT_FOUND`.

## 5. What was implemented

### Web app `meal-fleet-frontend` (commit `da9be07`)

| Area | Files | Notes |
|---|---|---|
| Employee console | `src/pages/employee/*` (route `/employee`, public) | Fleet login (password + OTP), date/meal picker, single-package booking, Cashfree checkout, status/reconcile |
| Employee API client | `src/api/client.js` (`MEALFLEET_EMPLOYEE_API`), `src/utils/employeeSession.js` | Separate token storage (`mealfleet_employee_token`); vendor session untouched |
| Cashfree loader | `src/utils/cashfree.js` | Dynamic SDK v3 load + checkout call |
| Gateway settings | `src/components/settings/PaymentGatewaySection.jsx` (Settings tab) | SANDBOX/PRODUCTION with warning; secret field labelled "replaced on every save" |
| Order payments/refunds | `src/pages/OrdersPage.jsx`, `src/components/orders/RefundModal.jsx` | Loads `/vendors/me/bookings/{id}/payments` on detail open; refund modal with idempotency key |
| Fleet auth | `src/api/fleetAuth.js` | `loginEmployee`, `requestEmployeeWebOtp`, `verifyEmployeeWebOtp` |

Verified: oxlint clean (only pre-existing warnings), 20/20 node tests, vite build OK.

### Flutter app `fleet_employee_app` (branch `feature/connectivity-fix`, commits `416f003`, `07dea23`)

| Area | Files | Notes |
|---|---|---|
| Payment screen | `lib/screens/food_payment_screen.dart` | confirm → checkout → status (polls 6×/3s) |
| Cashfree checkout | `lib/screens/cashfree_checkout_screen.dart` | webview + JS SDK v3; return-URL interception; "I've completed the payment" escape hatch for UPI app-switch |
| Model/service | `lib/models/food_payment_model.dart`, `lib/services/food_api_service.dart`, `lib/services/food_service.dart` | `Idempotency-Key` (v4 UUID), phone validation `^[6-9][0-9]{9}$` pre-network |
| Entry points | `lib/screens/food_bookings_screen.dart`, `lib/screens/food_booking_builder_screen.dart` | "Pay" on `PENDING_PAYMENT` bookings |
| Dependency | `webview_flutter ^4.14.1` | one dependency; no native Cashfree SDK |

Verified: `flutter analyze` 0 findings in changed files, 132 tests pass. Not yet
device-tested against a live backend/Cashfree (webview rendering, UPI switch,
return redirect need a device run).

## 6. Known gaps and constraints (app agents: do not "fix" silently)

1. **Order payloads contain no payment fields** (`BookingOut` has status,
   payer_type, total_amount only). Use
   `GET /vendors/me/bookings/{id}/payments` instead of embedding payment state.
2. **No "payments by booking" for employees** and no `GET /bookings/{id}` detail
   — the employee console tracks payment ids from the create response.
3. **Gateway save replaces secrets** — always relabel the secret input; there is
   no partial update.
4. **`HYBRID` is frozen** (`422` on config; payer-selection endpoint exists but
   is inert). `COMPANY_POSTPAID` tenants return
   `409 FOOD_COMPANY_PAID_BOOKING` on payment creation — expected, not a bug.
5. **Cashfree has no plain checkout URL** — never build a
   `https://…/payment?session=…` link; always go through the JS SDK (web) or
   webview (mobile).
6. Payments are `Numeric(10,2)` INR strings in JSON (e.g. `"240.00"`); compare
   with decimal semantics, never floats.
7. Duplicate booking protection: one active booking per publication per
   employee — surface `FOOD_BOOKING_ALREADY_EXISTS` as "already booked".

## 7. Verification checklist for the app agent

Vendor side:
1. Settings → save Cashfree SANDBOX gateway → appears masked in the list.
2. Order detail shows payer/total and the payment row (status badge) once paid.
3. Refund on a paid order → `RefundOut` status shown; reconcile works.
4. Secret relabelled correctly (input says "replaced on every save").

Employee side (console or Flutter):
5. Login (password and OTP paths) → only own office's published menus visible.
6. Book one package → booking `PENDING_PAYMENT`, `total_amount` = package price.
7. Pay → Cashfree checkout renders (sandbox); pay with test instrument.
8. Status flips to `SUCCEEDED` (webhook) or stays `PENDING` until
   "Reconcile"/"Check status" → then `SUCCEEDED`; booking `CONFIRMED`.
9. Re-pay attempt → `FOOD_PAYMENT_ALREADY_SUCCEEDED`; re-book →
   `FOOD_BOOKING_ALREADY_EXISTS`.
10. Company-postpaid tenant → clear `FOOD_COMPANY_PAID_BOOKING` message.
11. Failed sandbox payment → `FAILED` state surfaced, retry path offered.

## 8. Release 0.14 behavior notes (backend already deployed)

- **Unpaid orders expire:** an unpaid payment becomes `EXPIRED` and its awaiting
  booking becomes `CANCELLED` after `MEALFLEET_PAYMENT_EXPIRY_MINUTES`
  (default **60 minutes**, configurable server-side). Both states were already in
  the documented enums — no app changes required.
- **Late payment safety:** a provider SUCCESS arriving after expiry never confirms
  a cancelled booking; the captured amount is automatically refunded server-side.
- **New error to handle gracefully:** paying for an expired/cancelled booking
  returns `409 FOOD_BOOKING_NOT_PAYABLE` — show "this order expired, please book
  again". Optional UX: display the 60-minute payment window at checkout.
- **New ops endpoint:** `POST /api/v1/payments/expire-stale` (admin only).
- **Refund audit:** `REFUND_CAP_EXCEEDED` events and `RECONCILIATION_ERROR`
  events may now appear in `GET /api/v1/refunds/{id}/events`.
- **Cancellation retry:** an approved cancellation whose refund failed can be
  approved again by the vendor; no employee action required.
