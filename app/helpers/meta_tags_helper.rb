module MetaTagsHelper
  DESCRIPTION_LENGTH = 200
  IMAGE_VARIANT = { resize_to_limit: [1200, 1200], format: :jpg, saver: { quality: 85, background: 255 } }

  Image = Data.define :url, :type, :width, :height do
    def initialize(url:, type:, width: nil, height: nil) = super
  end

  def meta(**) = content_for :meta_tags, render("application/meta_tags", **)
  def meta_tags = content_for(:meta_tags) || render("application/meta_tags")

  def meta_description(event, description)
    description = description.presence || event.description.presence
    return render_plain(description).squish.truncate DESCRIPTION_LENGTH, separator: " " if description

    from, to = event.start_date, event.end_date
    dates =
      if from == to
        from.strftime "%B %-d, %Y"
      elsif from.beginning_of_month == to.beginning_of_month
        "#{from.strftime '%B %-d'}–#{to.strftime '%-d, %Y'}"
      else
        "#{from.strftime '%B %-d'} – #{to.strftime '%B %-d, %Y'}"
      end

    "#{event.name} is happening on #{dates}#{" at #{event.venue.name}" if event.venue}."
  end

  def meta_image(event, attachment)
    attachment = [attachment, event.ogp_image].compact.find(&:attached?)
    return Image.new url: image_url("ogp_image.png"), type: "image/png", width: 1440, height: 810 unless attachment
    return Image.new url: rails_storage_proxy_url(attachment), type: attachment.content_type unless attachment.variable?

    scale = [1200.0 / [attachment.metadata["width"], attachment.metadata["height"]].compact.max.to_i, 1].min

    Image.new url: rails_storage_proxy_url(attachment.variant(**IMAGE_VARIANT)),
              type: "image/jpeg",
              width: attachment.metadata["width"]&.then { (it * scale).round },
              height: attachment.metadata["height"]&.then { (it * scale).round }
  end
end
