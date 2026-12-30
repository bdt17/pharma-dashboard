require "test_helper"

# Copy that promised more than the app does, found in the Dec 2026 review.
#
# Only Compliance Packet PDFs are hashed and linked to their previous
# version. Custody events are not, and the site used to say they were. If
# custody events are ever really chained, change this with the copy.
#
# Tracking between stops, continuous temperatures and automatic alerts need
# a tracker; text alerts and webhooks depend on the plan; DSCSA transaction
# records aren't stored; and there is no BAA, so no patient-door claims.
class IntegrityClaimsTest < ActionDispatch::IntegrationTest
  OVERCLAIM = /hash-chained|tamper-evident|tamper-proof|breaks\s+the\s+chain|undetected\s+alteration|
    live\s+(fleet\s+)?gps|fleet\s+gps|never\s+got\s+warm|temperature-verified|inspector\s+will\s+accept|patient(.|&rsquo;)s\s+door|
    whole\s+product|proof\s+of\s+every\s+handoff|every\s+action|dscsa\s+verification\s+badge|nothing\s+is\s+shared|
    recordkeeping\s+gaps\s+directly|closes\s+this\s+directly|most\s+popular|
    named\s+compliance|fractional|retainer|\bSSO\b/xi

  test "public pages don't claim more than the app does" do
    [ root_path, pricing_path, security_path, independent_pharmacy_path, dscsa_2026_path, about_path,
      compliance_officer_path, guides_path, dscsa_assessment_path, new_user_registration_path ].each do |path|
      get path
      assert_response :success
      assert_no_match OVERCLAIM, response.body, path
    end
  end

  test "neither do the plans or the follow-up emails" do
    assert_no_match OVERCLAIM, SubscriptionPlan::ALL.flat_map(&:features).join(" ")
    Rails.root.glob("app/views/*_mailer/*.erb").each { |file| assert_no_match OVERCLAIM, file.read, file.to_s }
  end

  test "each gap the platform helps with says how far that goes" do
    help = DscsaAssessment::QUESTIONS.to_h { |q| [ q[:key], DscsaAssessment.platform_help_for(q) ] }
    assert_equal %w[coldchain custody records], help.compact.keys.sort
    assert_match "doesn't store DSCSA transaction information", help["records"]
    assert_match "need a tracker", help["coldchain"]
  end

  test "pricing says which plans have text alerts and webhooks, and that a trial needs a card" do
    get pricing_path
    assert_match "text need Pro or higher, and webhooks need Compliance or higher", response.body
    assert_match "You need a card to start", response.body
  end

  test "the security page's claim holds: no route edits or deletes a custody event" do
    changes = Rails.application.routes.routes.select do |route|
      route.defaults[:controller] == "custody_logs" && %w[edit update destroy].include?(route.defaults[:action])
    end
    assert_empty changes
  end
end
