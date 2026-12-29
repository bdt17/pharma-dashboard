require "test_helper"

# The other billing tests stub Stripe, so they can't notice when Stripe
# stops accepting a request. These send the app's real requests to
# stripe-mock, which checks them against Stripe's published API spec.
#
# CI runs stripe-mock beside the test job. Locally they skip unless you run:
#   docker run --rm -p 127.0.0.1:12111:12111 stripe/stripe-mock:v0.208.0
#   STRIPE_MOCK_URL=http://127.0.0.1:12111 bin/rails test test/contract
#
# stripe-mock checks requests; it doesn't keep state or charge anything.
class StripeContractTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  SECRET = "contract-secret".freeze
  URLS = { success_url: "https://example.com/ok", cancel_url: "https://example.com/no" }.freeze

  setup do
    @saved = [ Stripe.api_key, Stripe.api_base, ENV["STRIPE_WEBHOOK_SECRET"] ]
    skip "set STRIPE_MOCK_URL to run" if ENV["STRIPE_MOCK_URL"].blank?

    Stripe.api_key = "sk_test_123"
    Stripe.api_base = ENV["STRIPE_MOCK_URL"]
    ENV["STRIPE_WEBHOOK_SECRET"] = SECRET
    @organization = Organization.create!(name: "Contract Pharmacy", stripe_customer_id: "cus_contract")
  end

  teardown { Stripe.api_key, Stripe.api_base, ENV["STRIPE_WEBHOOK_SECRET"] = @saved }

  def post_event(type, object, at: Time.current, secret: SECRET, tamper: false)
    body = { id: "evt_1", object: "event", created: at.to_i, type: type, data: { object: object } }.to_json
    signature = Stripe::Webhook::Signature.compute_signature(at, body, secret)
    header = Stripe::Webhook::Signature.generate_header(at, signature)
    body = body.sub("cus_contract", "cus_tampered") if tamper
    post stripe_webhooks_url, params: body, headers: { "Stripe-Signature" => header, "Content-Type" => "application/json" }
  end

  # The full shape Stripe documents, not a hand-written subset.
  def subscription(status)
    Stripe::Subscription.retrieve("sub_1").to_hash.merge(id: "sub_contract", customer: "cus_contract", status: status)
  end

  test "plans and add-ons load" do
    assert_kind_of Array, StripeBilling.available_plans
    assert_kind_of Array, StripeBilling.available_addons
  end

  test "every kind of checkout is accepted" do
    assert_nothing_raised do
      StripeBilling.start_checkout!(organization: @organization, price_id: "price_1", **URLS)
      StripeBilling.start_addon_checkout!(organization: @organization, price_id: "price_1", **URLS)
      travel_to(StripeBilling.founding_offer_cutoff - 1.day) do
        StripeBilling.start_checkout!(organization: @organization, price_id: "price_1", **URLS)
      end
    end
  end

  test "customer, portal and saved card requests are accepted" do
    assert StripeBilling.create_customer!(Organization.create!(name: "Fresh Pharmacy"))
    assert StripeBilling.billing_portal_url(organization: @organization, return_url: "https://example.com")

    # default_card_for logs Stripe errors rather than raising them.
    warnings = []
    Rails.logger.stub(:warn, ->(message = nil) { warnings << message }) { StripeBilling.default_card_for(@organization) }
    assert_empty warnings
  end

  test "an overage packet can be billed and voided" do
    price = Stripe::Price.retrieve("price_1")
    StripeBilling.stub(:single_packet_price, price) do
      item = StripeBilling.add_packet_overage_item!(organization: @organization, description: "Extra packet")
      assert Stripe::InvoiceItem.delete(item[:invoice_item_id])
    end
  end

  test "a referral reward is accepted for both sides" do
    referrer = Organization.create!(name: "Referring Pharmacy")
    Subscription.create!(organization: referrer, status: "active", stripe_subscription_id: "sub_referrer")
    Subscription.create!(organization: @organization, status: "active", stripe_subscription_id: "sub_referred")
    referral = Referral.create!(referrer_organization: referrer, referred_organization: @organization)

    # ReferralReward logs Stripe errors rather than raising them.
    errors = []
    Rails.logger.stub(:error, ->(message = nil) { errors << message }) do
      ReferralReward.grant_for!(organization: @organization)
    end

    assert_empty errors
    assert referral.reload.rewarded_at
  end

  Rails.root.glob("app/services/stripe_*_sync.rb").each do |file|
    name = file.basename(".rb").to_s
    test "#{name} requests are accepted" do
      assert_nothing_raised { name.camelize.constantize.call }
    end
  end

  test "the sync scripts can create what's missing" do
    missing = ->(*) { raise Stripe::InvalidRequestError.new("No such coupon", "id") }
    assert_nothing_raised do
      Stripe::Coupon.stub(:retrieve, missing) do
        StripeFoundingCouponSync.call
        StripeReferralCouponSync.call
      end
      portal = StripeBillingPortalConfigSync.new
      portal.stub(:existing_configuration, nil) { portal.call }
    end
  end

  test "a subscription goes from trial to active to canceled" do
    post_event("customer.subscription.created", subscription("trialing"), at: 20.seconds.ago)
    assert_response :ok
    synced = @organization.subscriptions.sole
    assert_equal "trialing", synced.status
    assert synced.current_period_end
    assert synced.plan_amount

    post_event("customer.subscription.updated", subscription("active"), at: 10.seconds.ago)
    assert_equal "active", synced.reload.status

    post_event("customer.subscription.deleted", subscription("canceled"))
    assert_equal "canceled", synced.reload.status
  end

  test "a paid add-on grants its credits once, even if delivered twice" do
    session = Stripe::Checkout::Session.retrieve("cs_1").to_hash.merge(
      id: "cs_contract", customer: "cus_contract", mode: "payment",
      metadata: { kind: "compliance_report_credit", credit_quantity: "10" }
    )
    2.times { post_event("checkout.session.completed", session) }

    assert_response :ok
    assert_equal 10, ReportCredit.where(organization: @organization).count
  end

  test "forged, altered and stale events are rejected" do
    [ { secret: "wrong" }, { tamper: true }, { at: 10.minutes.ago } ].each do |options|
      post_event("customer.subscription.updated", subscription("active"), **options)
      assert_response :bad_request
    end
    assert_empty @organization.subscriptions
  end
end
