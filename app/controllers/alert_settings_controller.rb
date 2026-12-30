# Manage the phone numbers that get an SMS when one of the organization's
# shipments starts a temperature excursion. Email alerts to admins and
# pharmacists are always on and not configured here -- this page is only
# the opt-in SMS layer, which is a Pro/Compliance-tier feature.
class AlertSettingsController < ApplicationController
  before_action :authenticate_user!
  before_action :require_admin, only: %i[create destroy test quiet_hours time_zone all_clear]

  def index
    @sms_available = current_organization&.alert_sms_available? || false
    @recipients = current_organization ? current_organization.alert_recipients.order(:created_at) : AlertRecipient.none
    @recipient = AlertRecipient.new
  end

  def create
    unless current_organization&.alert_sms_available?
      redirect_to alert_settings_path, alert: "SMS alerts are available on the Pro and Compliance plans."
      return
    end

    @recipient = current_organization.alert_recipients.build(recipient_params)
    if @recipient.save
      redirect_to alert_settings_path, notice: "Added #{@recipient.label} to SMS alerts."
    else
      @sms_available = true
      @recipients = current_organization.alert_recipients.order(:created_at)
      render :index, status: :unprocessable_content
    end
  end

  def destroy
    recipient = current_organization.alert_recipients.find(params[:id])
    recipient.destroy
    redirect_to alert_settings_path, notice: "Removed #{recipient.label} from SMS alerts."
  end

  def test
    unless current_organization&.alert_sms_available?
      redirect_to alert_settings_path, alert: "SMS alerts are available on the Pro and Compliance plans."
      return
    end

    recipient = current_organization.alert_recipients.find(params[:id])
    SmsTestJob.perform_later(recipient.id)
    redirect_to alert_settings_path,
      notice: "Test message queued for #{recipient.phone}. If it doesn't arrive, check /ops and the Twilio message logs."
  end

  # Turns SMS quiet hours on/off. They follow the organization's time zone,
  # set by the action below -- see Organization#sms_quiet_hours_active?.
  def quiet_hours
    enabled = ActiveModel::Type::Boolean.new.cast(params.dig(:organization, :sms_quiet_hours_enabled))

    if current_organization.update(sms_quiet_hours_enabled: enabled)
      redirect_to alert_settings_path,
        notice: enabled ? "Quiet hours are on. Excursion texts between #{Organization::SMS_QUIET_HOURS_START % 12}pm and #{Organization::SMS_QUIET_HOURS_END}am local will wait until morning." :
                           "Quiet hours are off. Excursion texts go out immediately, any time."
    else
      redirect_to alert_settings_path, alert: current_organization.errors.full_messages.to_sentence
    end
  end

  # The zone every time is shown in: screens, PDFs, emails and texts. On
  # every plan, unlike the SMS settings.
  def time_zone
    if current_organization.update(time_zone: params.dig(:organization, :time_zone).presence)
      redirect_to alert_settings_path, notice: "Times now show in #{current_organization.local_zone.name} time."
    else
      redirect_to alert_settings_path, alert: current_organization.errors.full_messages.to_sentence
    end
  end

  # Turns the "all clear" SMS on excursion resolution on/off -- see
  # Organization#all_clear_sms_enabled? and ExcursionNotifier.resolved.
  # A second, independent opt-in on top of alert_sms_available?: getting
  # the original alert doesn't mean someone also wants a text when it's
  # over.
  def all_clear
    enabled = ActiveModel::Type::Boolean.new.cast(params[:enabled])
    current_organization.update!(all_clear_sms_enabled: enabled)
    redirect_to alert_settings_path,
      notice: enabled ? "All-clear texts are on. Resolving an excursion now also sends a text, same recipients." :
                         "All-clear texts are off. Only the original alert goes out by SMS."
  end

  private

  def recipient_params
    params.require(:alert_recipient).permit(:label, :phone)
  end

  def require_admin
    return if current_user.admin?

    redirect_to alert_settings_path, alert: "Only an organization admin can change alert recipients."
  end
end
