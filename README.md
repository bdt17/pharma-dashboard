# Pharma Transport

Delivery records for independent pharmacies. A driver records each pickup and
delivery on their phone, and the pharmacy gets a PDF it can show when someone
asks what happened.

Live at [pharmatransport.org](https://pharmatransport.org). It's an early-stage
product, built and run by Thomas Information Technology in Phoenix, Arizona.

## What it does

- **Custody log.** Each handoff records who, when and where, with an optional
  temperature. Deliveries need a signature. Corrections are added as new
  entries; the app has no way to edit or delete a recorded one.
- **Compliance Packets.** One PDF per shipment, versioned. Each version has a
  SHA-256 fingerprint and records the fingerprint of the one before it.
- **Trackers (optional).** With a compatible GPS or temperature tracker, it also
  records positions and temperatures between stops and sends alerts when a
  shipment leaves 2–8 °C.
- **Accounts.** Team invitations, roles, an audit log, and two-factor login that
  is mandatory for admins and pharmacists.
- **DSCSA readiness check.** A free questionnaire with a downloadable action plan.

## What it doesn't do

- It isn't a certification of compliance with DSCSA, 21 CFR Part 11 or any other
  regulation. A packet is documentation.
- It doesn't store DSCSA transaction information or replace a wholesaler's
  serialization system.
- It isn't for recording patient details. We don't currently sign HIPAA business
  associate agreements.

More detail: [Security & compliance](https://pharmatransport.org/security).

## Running it locally

You need Ruby (see `.ruby-version`) and PostgreSQL. Set `PHARMA_DATABASE_HOST`,
`PHARMA_DATABASE_USER` and `PHARMA_DATABASE_PASSWORD` if your database needs them.

```sh
bin/setup            # installs gems, prepares the database, starts the server
bin/rails test       # test suite
bundle exec rubocop  # style
```

The Stripe contract tests are skipped unless a mock server is running:

```sh
docker run --rm -p 127.0.0.1:12111:12111 stripe/stripe-mock:v0.208.0
STRIPE_MOCK_URL=http://127.0.0.1:12111 bin/rails test test/contract
```

Built with Rails 8, PostgreSQL, Solid Queue and Tailwind CSS. Operating notes are
in [RUNBOOK.md](RUNBOOK.md).

## Reporting a security problem

See [security.txt](https://pharmatransport.org/.well-known/security.txt).
