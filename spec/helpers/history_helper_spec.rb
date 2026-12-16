require "rails_helper"

RSpec.case HistoryHelper, type: :helper do
  test "recap starts with the first sentence of the published gallery" do
    event = create :event, :balkan2024, venue: create(:venue, name: "Puzl"), description: "We are back."
    create :media_gallery, event:, description: "It was a **blast**! See you next year.", published_at: Time.current
    create(:lineup_member, event:)
    create :lineup_member, event:, role: "Master of Ceremonies"
    create(:lineup_member, :pending, event:)

    assert_eq helper.history_recap(event), "It was a blast! One speaker over two days at Puzl."
  end

  test "recap falls back to the event when the gallery is not published" do
    event = create :event, :balkan2024, description: "We are [back](https://example.com). Again."
    create :media_gallery, event:, description: "Unpublished."

    assert_eq helper.history_recap(event), "We are back."
  end

  test "recap leaves out the size of events that never got a venue" do
    event = create :event, :balkan2024, description: "Balkan Ruby is cancelled."
    create(:lineup_member, event:)

    assert_eq helper.history_recap(event), "Balkan Ruby is cancelled."
  end
end
