require "test_helper"

class DeadlineOfferTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  setup { @organization = Organization.create!(name: "Dana Pharmacy") }

  # Dates below are derived from ENDS, so extending the offer is a
  # one-line change in DeadlineOffer.
  ENDS = DeadlineOffer::ENDS
  ARIZONA = Time.find_zone!("Arizona")

  test "the offer runs through ENDS, independent of the DSCSA date" do
    assert DeadlineOffer.active?(on: ENDS)
    assert_not DeadlineOffer.active?(on: ENDS + 1)
    assert_equal 5, DeadlineOffer.days_left(on: ENDS - 5)
    assert_equal ENDS.strftime("%B %-d, %Y"), DeadlineOffer.label
  end

  test "the offer runs until midnight Arizona time, not Eastern" do
    # 11:30pm on the last day in Arizona (UTC-7) is already the next day in
    # the Eastern zone.
    travel_to ARIZONA.local(ENDS.year, ENDS.month, ENDS.day, 23, 30) do
      assert DeadlineOffer.active?
      assert_equal 0, DeadlineOffer.days_left
    end
    # 12:30am the next day in Arizona.
    travel_to ARIZONA.local(ENDS.year, ENDS.month, ENDS.day, 23, 30) + 1.hour do
      assert_not DeadlineOffer.active?
    end
  end

  test "claim! on the evening of the last day in Arizona still counts" do
    travel_to ARIZONA.local(ENDS.year, ENDS.month, ENDS.day, 23, 30) do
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
    travel_to (ENDS + 2).to_time(:utc) + 15.hours do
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
