require "test_helper"

class DeadlineOfferTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  setup { @organization = Organization.create!(name: "Dana Pharmacy") }

  test "the offer runs through December 31, 2026, independent of the DSCSA date" do
    assert DeadlineOffer.active?(on: Date.new(2026, 12, 31))
    assert_not DeadlineOffer.active?(on: Date.new(2027, 1, 1))
    assert_equal 5, DeadlineOffer.days_left(on: Date.new(2026, 12, 26))
    assert_equal "December 31, 2026", DeadlineOffer.label
  end

  test "the offer runs until midnight Arizona time, not Eastern" do
    # 11:30pm Dec 31 in Arizona (UTC-7) is already Jan 1 in the Eastern zone.
    travel_to Time.utc(2027, 1, 1, 6, 30) do
      assert DeadlineOffer.active?
      assert_equal 0, DeadlineOffer.days_left
    end
    # 12:30am Jan 1 in Arizona.
    travel_to Time.utc(2027, 1, 1, 7, 30) do
      assert_not DeadlineOffer.active?
    end
  end

  test "claim! on the evening of December 31 in Arizona still counts" do
    travel_to Time.utc(2027, 1, 1, 6, 30) do
      assert DeadlineOffer.claim!(@organization)
    end
  end

  test "claim! while the offer runs stamps the org and emails the operator once" do
    travel_to Time.utc(2026, 11, 1, 15) do
      assert_enqueued_emails 1 do
        assert DeadlineOffer.claim!(@organization)
      end
      assert @organization.reload.free_setup_owed_at

      assert_no_enqueued_emails do
        assert_not DeadlineOffer.claim!(@organization)
      end
    end
  end

  test "claim! after the offer ends does nothing" do
    travel_to Time.utc(2027, 1, 2, 15) do
      assert_no_enqueued_emails do
        assert_not DeadlineOffer.claim!(@organization)
      end
    end
    assert_nil @organization.reload.free_setup_owed_at
  end

  test "the value comes from the White-Glove Setup price" do
    assert_equal "$299", DeadlineOffer.value_label
  end
end
