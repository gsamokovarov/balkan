module HistoryHelper
  NUMBERS = %w[
    zero one two three four five six seven eight nine ten eleven twelve
    thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty
  ]

  def history_by_name(events) = events.group_by { it.name.sub(/\s*\b\d{4}\z/, "") }

  def history_digits(event) = event.start_date.year.digits.reverse
  def history_anchor(event) = event.name.parameterize
  def history_theme(event) = "theme-#{(event.id % 6) + 1}"

  def history_gallery(event) = (event.media_gallery if event.media_gallery&.published?)
  def history_photos(event) = history_gallery(event)&.photos.presence || event.hero_images

  def history_speakers(event) = event.lineup_members.select { it.confirmed? && it.speaker? }.map(&:speaker)

  def history_recap(event)
    text = render_plain(history_gallery(event)&.description.presence || event.description).squish
    lead = text[/\A.+?[.!?](?=\s|\z)/] || text.presence

    speakers = history_speakers(event).size
    days = (event.end_date - event.start_date).to_i + 1
    speakers_in_words, days_in_words = [speakers, days].map { NUMBERS[it] || it.to_s }

    if event.venue && speakers.positive?
      size = "#{speakers_in_words.capitalize} #{'speaker'.pluralize speakers} over " \
             "#{days_in_words} #{'day'.pluralize days} at #{event.venue.name}."
    end

    [lead, size].compact.join " "
  end
end
