# Operator diagnostics: integration/config health at a glance, so a gap
# like "SMTP was never configured" is visible here instead of surfacing as
# a broken signup. Deliberately gated to an explicit OPERATOR_EMAILS
# allowlist -- until that env var names someone, the page 404s and doesn't
# exist as far as the rest of the world is concerned. Every account can
# self-register as an admin, so "admin" alone is not enough to see env-var
# state and cross-organization counts.
class OpsController < ApplicationController
  before_action :authenticate_user!
  before_action :require_operator

  def index
    @groups = Ops::Diagnostics.call
    @backups_ready = BackupStore.configured?
    @call_requests = CallRequest.unhandled.order(created_at: :desc)
    @assessments = DscsaAssessment.where.not(email: [ nil, "" ]).order(created_at: :desc).limit(20)
    @organizations = Organization.includes(:users, :subscriptions).order(created_at: :desc)
    @free_setups_owed = Organization.includes(:users).where.not(free_setup_owed_at: nil)
                                    .where(free_setup_completed_at: nil).order(:free_setup_owed_at)
  end

  # Outreach kit: campaign-tagged links, the per-campaign funnel they
  # feed, and ready-to-send messages. GET-only; the link builder is a GET
  # form so a built link is also a bookmarkable URL.
  def outreach
    @kit = Ops::OutreachKit.new
    @funnel = Ops::CampaignFunnel.new(window: params[:window])
    @builder = {
      page: Ops::OutreachKit::LANDING_PAGES.key?(params[:page]) ? params[:page] : "assessment",
      source: Ops::OutreachKit::SOURCES.include?(params[:source]) ? params[:source] : "linkedin",
      campaign: Ops::OutreachKit.campaign_slug(params[:campaign])
    }
    @built_link = @kit.link(**@builder) if params[:campaign].present?
  end

  # Closes out a free White-Glove Setup owed under DeadlineOffer.
  def complete_free_setup
    organization = Organization.find(params[:id])
    organization.update!(free_setup_completed_at: Time.current)
    redirect_to ops_path(anchor: "free-setups"), notice: "Marked #{organization.name}'s free setup done."
  end

  # The lead inbox: replaces marking a call request handled from a
  # production console.
  def handle_call_request
    call_request = CallRequest.find(params[:id])
    call_request.update!(handled_at: Time.current)
    redirect_to ops_path(anchor: "leads"), notice: "Marked #{call_request.name}'s request handled."
  end

  # Flags the operator's own test/demo orgs so they drop out of the
  # customer counts above (see Organization.customers).
  def set_internal
    organization = Organization.find(params[:id])
    organization.update!(internal: ActiveModel::Type::Boolean.new.cast(params[:internal]))
    redirect_to ops_path(anchor: "organizations"),
                notice: "#{organization.name} is now #{organization.internal? ? 'internal (excluded from customer counts)' : 'a customer org'}."
  end

  # deliver_now! (bang), not deliver_now -- see ApplicationMailDeliveryJob
  # for the full story, confirmed live in this session: production sets
  # raise_delivery_errors = false, which plain deliver_now's internal
  # rescue honors by swallowing an SMTP failure without re-raising. That
  # made this very rescue block dead code for the one failure mode it
  # exists to report -- this diagnostic page's own test button could
  # claim success on a send that never left the server. deliver_now! has
  # no internal rescue, so a real failure now actually reaches here.
  def test_email
    OpsMailer.test_message(to: current_user.email).deliver_now!
    redirect_to ops_path, notice: "Test email sent to #{current_user.email}. Check your inbox (and spam)."
  rescue StandardError => e
    Rails.logger.error("OpsController#test_email failed: #{e.class}: #{e.message}")
    redirect_to ops_path, alert: "Test email failed: #{e.class}: #{e.message}"
  end

  # On-demand only -- calls the live Postmark API, so it can't live in
  # Ops::Diagnostics (which must stay side-effect-free for every page
  # load). Verifies the API token actually works and shows recent
  # delivery counts. See Ops::PostmarkCheck.
  def check_postmark
    result = Ops::PostmarkCheck.call
    redirect_to ops_path, (result.ok ? :notice : :alert) => result.message
  end

  # The job does the work; the result shows under Backups on /ops.
  def back_up_now
    if (problem = BackupStore.setup_problems.first)
      redirect_to ops_path, alert: "Backups aren't set up yet: #{problem}."
    elsif BackupRun.in_progress.exists?
      redirect_to ops_path, notice: "A backup is already running."
    else
      NightlyBackupJob.perform_later
      redirect_to ops_path, notice: "Backup started. Refresh this page in a minute to see the result."
    end
  end

  private

  # The allowlisted email alone isn't enough: the address must be
  # confirmed (so nobody can claim an operator address by signing up with
  # it during the 24h unconfirmed grace) and the second factor passed (so
  # the explore-before-two-factor grace never reaches cross-tenant data).
  def require_operator
    return if operator_emails.include?(current_user.email.to_s.strip.downcase) &&
      current_user.confirmed? && two_factor_satisfied?

    head :not_found
  end

  def operator_emails
    ENV["OPERATOR_EMAILS"].to_s.split(/[,\s]+/).map { |e| e.strip.downcase }.reject(&:empty?)
  end
end
