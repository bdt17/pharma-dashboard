# Applies the "1 free month for both sides" referral reward once the
# referred organization's own subscription first goes active -- not at
# signup, so a code can't be farmed by creating accounts that never pay.
# Called from StripeWebhooksController when a customer.subscription.*
# event reports status "active".
#
# The referred organization's reward is unconditional (they just proved
# they're a real paying customer, by definition, in the same event that
# triggers this). The referrer's reward is best-effort: it only applies if
# the referrer currently has their own active/trialing subscription to
# discount -- there's nothing to give a free month off of otherwise, and
# this deliberately doesn't try to bank a credit for later, to keep the
# reward mechanism to "apply a Stripe coupon to a real subscription"
# rather than a second ledger alongside ReportCredit.
class ReferralReward
  def self.grant_for!(organization:)
    new(organization).grant!
  end

  def initialize(organization)
    @organization = organization
  end

  # Only marked rewarded once every coupon due has gone through. If Stripe
  # rejects one, the referral stays pending and the next "active" event
  # for this organization tries again; whoever already got theirs is
  # skipped (see apply_coupon_to!). The lock is for the webhook our own
  # subscription update sets off, which can arrive while this still runs.
  def grant!
    referral = Referral.pending.find_by(referred_organization: organization)
    return unless referral

    referral.with_lock do
      next if referral.rewarded_at

      due = [ organization ]
      due << referral.referrer_organization if unlimited?(referral.referrer_organization)
      applied = due.map { |org| apply_coupon_to!(org, referral) }
      referral.update!(rewarded_at: Time.current) if applied.all?
    end
  end

  private

  attr_reader :organization

  def unlimited?(org)
    latest_subscription(org)&.active_or_trialing? || false
  end

  # Returns false only when Stripe refused. The metadata marker is written
  # in the same request as the discount, so a retry can tell this side was
  # already paid even after the one-time coupon has been used up.
  # `discounts` replaces the whole list, so existing ones are passed back.
  def apply_coupon_to!(org, referral)
    subscription_id = latest_subscription(org)&.stripe_subscription_id
    return true unless subscription_id

    marker = "referral_reward_#{referral.id}"
    current = Stripe::Subscription.retrieve(subscription_id)
    return true if current[:metadata]&.[](marker)

    kept = Array(current[:discounts]).map { |d| { discount: d.is_a?(String) ? d : d.id } }
    Stripe::Subscription.update(
      subscription_id,
      discounts: kept + [ { coupon: StripeReferralCouponSync::COUPON_ID } ],
      metadata: { marker => "applied" }
    )
    true
  rescue Stripe::StripeError => e
    Rails.logger.error("ReferralReward: failed to apply coupon for organization #{org.id}: #{e.class}: #{e.message}")
    false
  end

  def latest_subscription(org)
    org.subscriptions.order(created_at: :desc).first
  end
end
