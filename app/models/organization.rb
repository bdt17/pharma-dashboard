class Organization < ApplicationRecord
  has_many :users, dependent: :restrict_with_error
  has_many :invitations, dependent: :destroy

  # `internal` marks the operator's own test/demo orgs (toggled from /ops)
  # so the customer counts there aren't inflated by them.
  scope :customers, -> { where(internal: false) }

  # What a "delivered" custody event keeps of the phone's GPS fix. A
  # delivery to a patient's home turns an exact fix into a home address,
  # so "approximate" (about 1 km) is the default; "off" keeps none, and
  # "exact" suits pharmacies that only deliver to facilities. Pickups and
  # handoffs always keep the exact fix. Enforced in CustodyLog, not the form.
  DELIVERY_GPS_PRECISIONS = {
    "approximate" => "Approximate (about 1 km)",
    "off" => "Off: no GPS on deliveries",
    "exact" => "Exact"
  }.freeze
  validates :delivery_gps_precision, inclusion: { in: DELIVERY_GPS_PRECISIONS.keys }
  has_many :vehicles, dependent: :restrict_with_error
  has_many :batches, dependent: :restrict_with_error
  has_many :subscriptions, dependent: :destroy
  has_many :compliance_reports, dependent: :restrict_with_error
  has_many :report_credits, dependent: :destroy
  has_many :alert_recipients, dependent: :destroy
  has_many :webhook_endpoints, dependent: :destroy
  has_many :packet_overages, dependent: :destroy
  has_many :referrals_made, class_name: "Referral", foreign_key: :referrer_organization_id, inverse_of: :referrer_organization, dependent: :destroy
  has_one :referral_received, class_name: "Referral", foreign_key: :referred_organization_id, inverse_of: :referred_organization, dependent: :destroy

  # 9pm-7am local, fixed rather than per-org-configurable -- see
  # sms_quiet_hours_active? / sms_quiet_hours_end_at. Revisit if a
  # customer actually asks for a different window; nobody has yet.
  SMS_QUIET_HOURS_START = 21
  SMS_QUIET_HOURS_END = 7

  DEFAULT_TIME_ZONE = "Arizona".freeze
  LOCAL_TIME_FORMAT = "%Y-%m-%d %H:%M %Z".freeze

  validates :name, presence: true
  validates :referral_code, uniqueness: true, allow_nil: true
  validates :verification_token, uniqueness: true, allow_nil: true
  validates :time_zone, inclusion: { in: ActiveSupport::TimeZone.all.map(&:name) }, allow_blank: true

  before_validation :assign_referral_code, on: :create
  before_validation :assign_verification_token, on: :create

  # Case-insensitive lookup, since a code shared in an email/postcard will
  # get typed by hand -- rejecting "abc123" for not matching "ABC123"
  # exactly would just look like a bug to whoever typed it.
  def self.find_by_referral_code(code)
    code = code.to_s.strip
    return nil if code.blank?

    find_by("upper(referral_code) = ?", code.upcase)
  end

  # Whether this organization is currently a real, in-good-standing
  # customer -- the one thing VerificationsController shows publicly.
  # Same standard as ComplianceReportQuota's unlimited? (active or
  # trialing counts): a 14-day trial still means someone's actually using
  # the app to track a real shipment, not just browsing a marketing page.
  def verified?
    subscriptions.order(created_at: :desc).first&.active_or_trialing? || false
  end

  # The organization's current plan (SubscriptionPlan), or nil if there's
  # no active/trialing subscription or it predates tiers.
  def current_plan
    sub = subscriptions.order(created_at: :desc).first
    sub&.active_or_trialing? ? sub.plan : nil
  end

  # SMS excursion alerts are a Pro-and-up feature. A pre-tier subscription
  # (current_plan nil despite an active sub) is treated as full-featured,
  # the same way ComplianceReportQuota treats it as unlimited.
  def alert_sms_available?
    sub = subscriptions.order(created_at: :desc).first
    return false unless sub&.active_or_trialing?

    plan = sub.plan
    plan.nil? || %w[pro compliance enterprise].include?(plan.tier)
  end

  # Outbound event webhooks are a Compliance-and-up feature (the
  # "handle the deadline for me" plans). A pre-tier subscription counts,
  # matching alert_sms_available?.
  def webhooks_available?
    sub = subscriptions.order(created_at: :desc).first
    return false unless sub&.active_or_trialing?

    plan = sub.plan
    plan.nil? || %w[compliance enterprise].include?(plan.tier)
  end

  # Whether to show the "your card is about to expire" banner. Driven by
  # the flag CardExpiryCheckJob sets (and clears) daily -- so this is a
  # plain column read on every request, no Stripe call. The window check
  # is belt-and-suspenders in case a stale flag outlives its usefulness
  # before the next job run.
  def card_expiring_soon?
    return false if card_expiry_notified_for.blank?

    year, month = card_expiry_notified_for.split("-").map(&:to_i)
    return false unless year&.positive? && month&.between?(1, 12)

    Date.new(year, month, 1).end_of_month <= CardExpiryCheckJob::LEAD_TIME.from_now.to_date
  rescue ArgumentError
    false
  end

  # The three concrete steps that add up to actually using the product,
  # not just having an account -- see the Dashboard's "Getting started"
  # checklist. All three are self-serve as of #172 (added_a_vehicle? and
  # logged_a_batch? had no self-serve path at all before #170/#172;
  # generated_a_packet? already did, since a "delivered" custody event
  # auto-generates one). Org-wide, not scoped to whichever user happens
  # to be looking -- activation is a property of the organization.
  def added_a_vehicle?
    vehicles.real.exists?
  end

  def logged_a_batch?
    batches.real.exists?
  end

  def generated_a_packet?
    compliance_reports.exists?
  end

  # Optional, so not part of fully_activated?: a one-person pharmacy that
  # drives its own deliveries never needs a second account. An invite
  # counts as soon as it's sent -- whether it's been accepted yet is the
  # Team page's business, not the checklist's.
  def invited_a_teammate?
    users.count > 1 || invitations.exists?
  end

  # A brand-new account with nothing real in it yet: no real vehicles or
  # batches, nobody else in it or invited, no subscription. While this
  # holds, its admin may explore before enrolling in two-factor (see
  # User#two_factor_grace?); the moment any of it changes, the normal rule
  # applies on every page.
  def exploring?
    !vehicles.real.exists? && !batches.real.exists? && users.count == 1 &&
      !invitations.exists? && !subscriptions.exists?
  end

  def sample_data?
    batches.samples.exists? || vehicles.samples.exists?
  end

  def fully_activated?
    added_a_vehicle? && logged_a_batch? && generated_a_packet?
  end

  # The zone people at this organization read times in. Unset means Arizona,
  # where the pharmacies we serve are; it is changed on the Alerts page.
  def local_zone
    ActiveSupport::TimeZone[time_zone.presence || DEFAULT_TIME_ZONE] || ActiveSupport::TimeZone[DEFAULT_TIME_ZONE]
  end

  # For anything a person reads: screens, PDFs, emails, texts. Storage,
  # webhooks and the CSV export stay in UTC, which their ISO 8601 says.
  def local_time(time, format = LOCAL_TIME_FORMAT)
    time&.in_time_zone(local_zone)&.strftime(format)
  end

  # The calendar date at the pharmacy: 01:00 UTC is still the day before.
  def local_date(time)
    time&.in_time_zone(local_zone)&.to_date
  end

  # Whether `time` (default now) falls inside this org's local quiet
  # window (SMS_QUIET_HOURS_START through SMS_QUIET_HOURS_END, wrapping
  # midnight) -- always false if the org hasn't opted in. Used by
  # ExcursionNotifier to decide whether an excursion text goes out now or
  # waits; email and webhooks never check this, only SMS.
  def sms_quiet_hours_active?(time = Time.current)
    return false unless sms_quiet_hours_enabled?

    local_hour = time.in_time_zone(local_zone).hour
    local_hour >= SMS_QUIET_HOURS_START || local_hour < SMS_QUIET_HOURS_END
  end

  # The next moment this org's local quiet window ends, relative to
  # `time` -- today's SMS_QUIET_HOURS_END if `time` is already past
  # midnight but still before it (the small-hours part of the window),
  # otherwise tomorrow's (the evening part of the window, before
  # midnight). Only meaningful to call when sms_quiet_hours_active? is
  # true; callers don't need to branch on which side of midnight `time`
  # falls on themselves.
  def sms_quiet_hours_end_at(time = Time.current)
    local = time.in_time_zone(local_zone)
    end_of_window = local.change(hour: SMS_QUIET_HOURS_END, min: 0, sec: 0)
    end_of_window += 1.day if end_of_window <= local
    end_of_window
  end

  private

  # Retries on the rare collision the same way ComplianceReport retries a
  # version race -- the unique index is the real safety net, this just
  # means a collision doesn't surface as a raw uniqueness validation error
  # on an attribute nobody filled in themselves.
  def assign_referral_code
    return if referral_code.present?

    attempts = 0
    begin
      attempts += 1
      self.referral_code = SecureRandom.alphanumeric(8).upcase
    end while Organization.exists?(referral_code: referral_code) && attempts < 5
  end

  # Much higher entropy than referral_code deliberately: that one's meant
  # to be read aloud and typed by hand, this one only ever appears as a
  # URL nobody types -- and unlike a referral code, guessing someone
  # else's would let a stranger read (a low-stakes, but still not
  # nobody's-business) fact about their subscription status.
  def assign_verification_token
    return if verification_token.present?

    attempts = 0
    begin
      attempts += 1
      self.verification_token = SecureRandom.urlsafe_base64(16)
    end while Organization.exists?(verification_token: verification_token) && attempts < 5
  end
end
