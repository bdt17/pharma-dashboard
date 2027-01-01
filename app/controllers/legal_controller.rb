# Static Terms of Service / Privacy Policy pages. No prior version of
# either existed anywhere in the app -- Stripe requires a live account to
# link its terms during Checkout, and a real customer evaluating
# compliance-adjacent software (chain-of-custody, FDA audit trail) has
# nothing to point to without these. First-draft content: written from
# what the app actually does and collects, not boilerplate, but it's a
# starting point for the business owner (and ideally counsel) to review
# and adjust before it's relied on with real paying customers.
class LegalController < ApplicationController
  # When the wording of either page last changed -- update it with the text.
  # Both pages used to print today's date on every visit.
  TERMS_UPDATED_ON = Date.new(2026, 8, 24)
  PRIVACY_UPDATED_ON = Date.new(2027, 1, 1)

  def terms
  end

  def privacy
  end
end
