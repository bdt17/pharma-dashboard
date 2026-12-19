require_relative "boot"

require "rails/all"
require "devise"
require "devise/orm/active_record"

Bundler.require(*Rails.groups)

# Rack middleware, so it lives in lib/ and is required up front: it is added
# to the stack while the application class body evaluates, before autoload.
require_relative "../lib/dashboard_subdomain_redirect"
require_relative "../lib/malformed_request_guard"

module PharmaDashboard
  class Application < Rails::Application
    config.load_defaults 8.1
    # Signed/encrypted messages (unsubscribe tokens, etc.) are JSON only.
    # The 7.1-era default, :json_allow_marshal, would still deserialize a
    # Marshal payload -- harmless while secret_key_base is secret, but
    # there's nothing here that needs it.
    config.active_support.message_serializer = :json
    config.api_only = false

    config.generators do |g|
      g.orm :active_record
    end

    # Nothing in this app uses ActiveStorage attachments/variants (no
    # has_one_attached / .variant( anywhere) -- the image_processing gem
    # was dead weight and got removed. Say so explicitly rather than
    # booting with a recurring "please add image_processing" warning.
    config.active_storage.variant_processor = :disabled

    # 301 dashboard.<domain> -> the canonical host. See the middleware file.
    config.middleware.use DashboardSubdomainRedirect

    # A malformed request body is the client's fault: 400, not a 500 and a
    # Sentry error. See the middleware file for why it must sit here.
    config.middleware.insert_before Rack::MethodOverride, MalformedRequestGuard

    # Every `SomeMailer.foo.deliver_later` in the app goes through this
    # instead of the Rails default -- see ApplicationMailDeliveryJob for
    # why: production's raise_delivery_errors = false means an SMTP
    # failure during a background send otherwise vanishes completely,
    # with no exception, no failed job, and no log line.
    config.action_mailer.delivery_job = "ApplicationMailDeliveryJob"

    # ActiveRecord Encryption for User#otp_secret and
    # anything else marked `encrypts` later. This app keeps no Rails
    # credentials file, so the keys come from env vars in real environments
    # and from fixed, non-secret values in development/test -- nothing
    # sensitive is stored locally and CI must run without secrets. Set here,
    # not in config/initializers/, because the framework consumes this config
    # before app initializers run.
    #
    # `support_unencrypted_data` is off: every encrypted column
    # (User#otp_secret) has been confirmed to hold no legacy plaintext rows
    # in production -- the backfill task (`two_factor:encrypt_secrets`) has run
    # and was verified. A plaintext value in one of these columns now raises
    # a decryption error instead of being read silently. Anything marked
    # `encrypts` from here on is encrypted-only by construction; run its
    # backfill (if the column already had data) with this briefly flipped
    # back to true, then flip it off again.
    config.active_record.encryption.support_unencrypted_data = false
    if Rails.env.local?
      config.active_record.encryption.primary_key = "development-and-test-only-not-a-real-key-primary"
      config.active_record.encryption.deterministic_key = "development-and-test-only-not-a-real-key-deterministic"
      config.active_record.encryption.key_derivation_salt = "development-and-test-only-not-a-real-key-derivation-salt"
    else
      config.active_record.encryption.primary_key = ENV.fetch("AR_ENCRYPTION_PRIMARY_KEY")
      config.active_record.encryption.deterministic_key = ENV.fetch("AR_ENCRYPTION_DETERMINISTIC_KEY")
      config.active_record.encryption.key_derivation_salt = ENV.fetch("AR_ENCRYPTION_KEY_DERIVATION_SALT")
    end

    # See User::TEST_EMAIL_DOMAINS. On in production only.
    config.x.block_test_email_sign_in = false
  end
end
