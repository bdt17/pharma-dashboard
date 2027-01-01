require "test_helper"

class LegalControllerTest < ActionDispatch::IntegrationTest
  test "terms page is public and renders" do
    get terms_url
    assert_response :success
    assert_select "h1", "Terms of Service"
  end

  test "privacy page is public and renders" do
    get privacy_url
    assert_response :success
    assert_select "h1", "Privacy Policy"
  end

  test "both pages give the date the wording changed, not today's" do
    dates = { terms_url => LegalController::TERMS_UPDATED_ON, privacy_url => LegalController::PRIVACY_UPDATED_ON }
    travel_to dates.values.max + 1.year do
      dates.each do |url, date|
        get url
        assert_match "Last updated: #{date.strftime('%B %-d, %Y')}", response.body
      end
    end
  end

  test "privacy page names every company that receives data" do
    get privacy_url
    %w[Render Cloudflare Stripe Postmark Twilio Sentry Google\ Fonts].each do |name|
      assert_select "li strong", text: name
    end
    assert_no_match(/nobody else/, response.body)
  end

  test "privacy page gives the real cookie lengths" do
    get privacy_url
    assert_match "up to #{Devise.remember_for.in_weeks.to_i} weeks", response.body
    assert_match "for #{UtmTracking::ATTRIBUTION_WINDOW.in_days.to_i} days which link", response.body
  end

  test "privacy page only denies advertising cookies while Google Ads is off" do
    original = ENV["GOOGLE_ADS_CONVERSION_ID"]
    denial = /We don't use advertising/

    ENV.delete("GOOGLE_ADS_CONVERSION_ID")
    get privacy_url
    assert_no_match "googletagmanager.com/gtag", response.body
    assert_match denial, response.body

    ENV["GOOGLE_ADS_CONVERSION_ID"] = "AW-123456789"
    get privacy_url
    assert_match "googletagmanager.com/gtag", response.body
    assert_no_match denial, response.body
    assert_match "We also use Google Ads", response.body
  ensure
    ENV["GOOGLE_ADS_CONVERSION_ID"] = original
  end

  test "terms page doesn't say customers upload documents" do
    get terms_url
    assert_no_match(/uploaded signatures|signatures and\s+documents/, response.body)
  end

  test "footer links to both pages" do
    get root_url
    assert_select "a[href=?]", terms_path
    assert_select "a[href=?]", privacy_path
  end
end
