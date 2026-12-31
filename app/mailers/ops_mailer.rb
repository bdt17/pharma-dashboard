# Mail to the operator. test_message is the /ops "send myself a test email"
# button -- it exercises the real
# ActionMailer delivery path (SMTP settings, sender address) so an
# operator can confirm outbound email works without waiting for a signup.
class OpsMailer < ApplicationMailer
  def test_message(to:)
    mail(to: to, subject: "Pharma Transport ops test") do |format|
      format.text { render plain: "Sent from /ops at #{Time.current.iso8601}.\n\nIf you're reading this, outbound email works." }
    end
  end

  # Same recipient rule as OpsDigestMailer.
  def backup_failed(problem)
    to = ENV["LEADS_EMAIL"].presence || self.class.default[:from]
    mail(to: to, subject: "Pharma Transport backup didn't finish") do |format|
      format.text do
        render plain: "The backup outside Render didn't finish: #{problem}\n\n" \
                      "Earlier backups are still kept. Fix the cause, then press \"Back up now\" on #{ops_url}"
      end
    end
  end
end
