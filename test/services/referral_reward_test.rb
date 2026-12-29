require "test_helper"

class ReferralRewardTest < ActiveSupport::TestCase
  setup do
    @referrer = Organization.create!(name: "Referring Pharmacy")
    @referred = Organization.create!(name: "New Pharmacy")
    @previous_key = Stripe.api_key
    Stripe.api_key = "sk_test_fake"
  end

  # retrieve returns a subscription with the given discounts/metadata.
  def with_stripe(update:, discounts: [], metadata: {}, &block)
    retrieve = ->(id) { Stripe::Subscription.construct_from(id: id, discounts: discounts, metadata: metadata.fetch(id, {})) }
    Stripe::Subscription.stub(:retrieve, retrieve) { Stripe::Subscription.stub(:update, update, &block) }
  end

  teardown do
    Stripe.api_key = @previous_key
  end

  test "does nothing when there's no referral for this organization" do
    Stripe::Subscription.stub :update, ->(*) { raise "should not be called" } do
      assert_nothing_raised { ReferralReward.grant_for!(organization: @referred) }
    end
  end

  test "applies the coupon to the referred organization's own subscription regardless of the referrer" do
    referral = Referral.create!(referrer_organization: @referrer, referred_organization: @referred)
    Subscription.create!(organization: @referred, status: "active", stripe_subscription_id: "sub_referred")

    calls = []
    with_stripe(update: ->(id, params) { calls << [ id, params ] }) do
      ReferralReward.grant_for!(organization: @referred)
    end

    id, params = calls.sole
    assert_equal "sub_referred", id
    assert_equal [ { coupon: "referral-free-month" } ], params[:discounts]
    assert_equal({ "referral_reward_#{referral.id}" => "applied" }, params[:metadata])
    assert_stripe_accepts Stripe::SubscriptionUpdateParams, params
    assert_not_nil Referral.find_by(referred_organization: @referred).rewarded_at
  end

  test "also rewards the referrer when they have an active subscription" do
    Referral.create!(referrer_organization: @referrer, referred_organization: @referred)
    Subscription.create!(organization: @referred, status: "active", stripe_subscription_id: "sub_referred")
    Subscription.create!(organization: @referrer, status: "active", stripe_subscription_id: "sub_referrer")

    calls = []
    with_stripe(update: ->(id, params) { calls << id }) do
      ReferralReward.grant_for!(organization: @referred)
    end

    assert_includes calls, "sub_referred"
    assert_includes calls, "sub_referrer"
  end

  test "does not reward the referrer when they have no active subscription" do
    Referral.create!(referrer_organization: @referrer, referred_organization: @referred)
    Subscription.create!(organization: @referred, status: "active", stripe_subscription_id: "sub_referred")

    calls = []
    with_stripe(update: ->(id, params) { calls << id }) do
      ReferralReward.grant_for!(organization: @referred)
    end

    assert_equal [ "sub_referred" ], calls
  end

  test "is a no-op the second time -- an already-rewarded referral is not touched again" do
    Referral.create!(referrer_organization: @referrer, referred_organization: @referred, rewarded_at: 1.day.ago)
    Subscription.create!(organization: @referred, status: "active", stripe_subscription_id: "sub_referred")

    Stripe::Subscription.stub :update, ->(*) { raise "should not be called" } do
      assert_nothing_raised { ReferralReward.grant_for!(organization: @referred) }
    end
  end

  test "keeps discounts the subscription already has" do
    Referral.create!(referrer_organization: @referrer, referred_organization: @referred)
    Subscription.create!(organization: @referred, status: "active", stripe_subscription_id: "sub_referred")

    sent = nil
    with_stripe(discounts: [ "di_founding" ], update: ->(_id, params) { sent = params }) do
      ReferralReward.grant_for!(organization: @referred)
    end

    assert_equal [ { discount: "di_founding" }, { coupon: "referral-free-month" } ], sent[:discounts]
  end

  test "a Stripe error is logged and leaves the referral pending" do
    Referral.create!(referrer_organization: @referrer, referred_organization: @referred)
    Subscription.create!(organization: @referred, status: "active", stripe_subscription_id: "sub_referred")

    with_stripe(update: ->(*) { raise Stripe::InvalidRequestError.new("boom", nil) }) do
      assert_nothing_raised { ReferralReward.grant_for!(organization: @referred) }
    end

    assert_nil Referral.find_by(referred_organization: @referred).rewarded_at
  end

  test "a retry pays only the side that failed" do
    referral = Referral.create!(referrer_organization: @referrer, referred_organization: @referred)
    Subscription.create!(organization: @referred, status: "active", stripe_subscription_id: "sub_referred")
    Subscription.create!(organization: @referrer, status: "active", stripe_subscription_id: "sub_referrer")

    fail_referrer = ->(id, _params) { raise Stripe::APIConnectionError, "down" if id == "sub_referrer" }
    with_stripe(update: fail_referrer) { ReferralReward.grant_for!(organization: @referred) }
    assert_nil referral.reload.rewarded_at

    calls = []
    paid = { "sub_referred" => { "referral_reward_#{referral.id}" => "applied" } }
    with_stripe(metadata: paid, update: ->(id, _params) { calls << id }) do
      ReferralReward.grant_for!(organization: @referred)
    end

    assert_equal [ "sub_referrer" ], calls
    assert_not_nil referral.reload.rewarded_at
  end
end
