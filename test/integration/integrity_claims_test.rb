require "test_helper"

# Only Compliance Packet PDFs are hashed and linked to their previous
# version. Custody events are not, and the site used to say they were. If
# custody events are ever really chained, change this with the copy.
class IntegrityClaimsTest < ActionDispatch::IntegrationTest
  OVERCLAIM = /hash-chained|tamper-evident|tamper-proof|breaks the chain|undetected alteration/i

  test "public pages don't claim more than the app does" do
    [ root_path, pricing_path, security_path, independent_pharmacy_path, dscsa_2026_path, about_path,
      compliance_officer_path, guides_path ].each do |path|
      get path
      assert_response :success
      assert_no_match OVERCLAIM, response.body, path
    end
  end

  test "neither do the plans or the follow-up emails" do
    assert_no_match OVERCLAIM, SubscriptionPlan::STARTER.features.join(" ")
    Rails.root.glob("app/views/*_mailer/*.erb").each { |file| assert_no_match OVERCLAIM, file.read, file.to_s }
  end

  test "the security page's claim holds: no route edits or deletes a custody event" do
    changes = Rails.application.routes.routes.select do |route|
      route.defaults[:controller] == "custody_logs" && %w[edit update destroy].include?(route.defaults[:action])
    end
    assert_empty changes
  end
end
