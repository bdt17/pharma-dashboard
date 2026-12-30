require "test_helper"

# A delivery at 2pm in Arizona must read 2pm, labelled, everywhere a person
# sees it. It is stored as 21:00 UTC.
class LocalTimesTest < ActionDispatch::IntegrationTest
  AT = Time.utc(2026, 12, 30, 21, 0)
  LOCAL = "2026-12-30 14:00 MST".freeze

  SIGNATURE = "data:image/png;base64,#{Base64.strict_encode64(File.binread(SampleData::SIGNATURE_PATH))}".freeze

  setup do
    @organization = Organization.create!(name: "Sun City Pharmacy")
    @admin = User.create!(email: "owner@suncity.test", password: "correct horse battery", role: "admin",
                          organization: @organization, confirmed_at: Time.current)
    vehicle = @organization.vehicles.create!(name: "Van", status: "active")
    @batch = @organization.batches.create!(lot_number: "LOT-1", name: "Insulin", vehicle: vehicle)
    signature = { "image" => SIGNATURE, "signer_name" => "Pat", "signed_at" => AT.iso8601, "ip_address" => "203.0.113.5" }
    @log = @batch.custody_logs.create!(action_type: "delivered", handler_name: "Sam", location: "Clinic", timestamp: AT,
                                       recorded_by: @admin, signature_data: signature)
    sign_in @admin
  end

  test "screens show the pharmacy's time" do
    [ dashboard_path, batch_custody_logs_path(@batch), batch_custody_log_path(@batch, @log) ].each do |path|
      get path
      assert_match LOCAL, response.body, path
      assert_no_match(/2026-12-30 21:00/, response.body, path)
    end
  end

  test "the PDF shows the pharmacy's time and names the zone" do
    text = PDF::Reader.new(StringIO.new(PdfChainOfCustodyGenerator.new(@batch).generate)).pages.map(&:text).join("\n")

    assert_match "Times are America/Phoenix", text
    assert_match "14:00 MST", text
    assert_match "#{LOCAL} from 203.0.113.5", text
    assert_no_match(/21:00/, text)
  end

  test "an unreadable signing time doesn't break the PDF" do
    @log.update_columns(signature_data: @log.signature_data.merge("signed_at" => "2026-99-99T00:00"))
    assert PdfChainOfCustodyGenerator.new(@batch.reload).generate.start_with?("%PDF")
  end

  test "the stored time is untouched and the CSV export stays in UTC" do
    assert_equal AT, @log.reload.timestamp
    AuditLog.record!(event: "sample_data_loaded", user: @admin, ip_address: "203.0.113.5")
    get audit_logs_csv_path
    assert_match(/T\d\d:\d\d:\d\dZ/, response.body)
  end

  test "the trial-ending email names the last local day" do
    ends = Time.utc(2027, 1, 14, 1, 30) # 6:30pm on the 13th in Arizona
    subscription = Subscription.create!(organization: @organization, status: "trialing", stripe_subscription_id: "sub_1", current_period_end: ends)

    assert_equal "Your Pharma Transport trial ends January 13", OnboardingMailer.trial_ending(@admin, subscription).subject
  end
end
