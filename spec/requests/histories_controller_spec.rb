require "rails_helper"

RSpec.case HistoriesController, type: :request do
  test "groups the announced events that have ended by name, newest first" do
    create :event, :balkan2024, name: "Balkan Ruby 2019", start_date: Date.new(2019, 5, 17), end_date: Date.new(2019, 5, 18)
    create :event, :balkan2024, name: "Ruby Banitsa 2024", start_date: Date.new(2024, 12, 7), end_date: Date.new(2024, 12, 7)
    create :event, :balkan2024, name: "Balkan Ruby 2023", announced_at: nil
    create :event, :balkan2024
    create :event, :balkan2025

    travel_to Date.new(2025, 5, 1) do
      get history_path
    end

    timelines = response.parsed_body.css("[data-controller=timeline]").to_h do |timeline|
      [timeline.at_css("h2").text, timeline.css("h3 .sr-only").map { it.text.delete(",") }]
    end

    assert_have_http_status response, :ok
    assert_eq timelines, {
      "Balkan Ruby" => ["Balkan Ruby 2025", "Balkan Ruby 2024", "Balkan Ruby 2019"],
      "Ruby Banitsa" => ["Ruby Banitsa 2024"],
    }
  end

  test "links each year to its event" do
    create :event, :balkan2024
    create :event, :balkan2025

    travel_to Date.new(2025, 5, 1) do
      get history_path
    end

    page = response.parsed_body

    assert_eq page.css("[data-timeline-target=year]").map { it["href"] }, %w[#balkan-ruby-2025 #balkan-ruby-2024]
    assert_eq page.css("[data-timeline-target=year]").map { it["id"] }, %w[balkan-ruby-2025 balkan-ruby-2024]
  end
end
