require "net/http"

# One-time import of Balkan Ruby 2019. Its website ran on a CMS at
# https://balkanruby.com that is long gone, so we scrape its snapshots in the
# Wayback Machine. The CMS embedded each page as JSON in a data-react-props
# attribute, so we read that instead of the HTML.
#
# The snapshots have the speakers, the schedule, the talk videos and the venue.
# They don't have speaker bios, talk abstracts, sponsors or blog posts.
#
# The task stops if the event already exists, so running it twice is safe.
# Remove it once it has been run in production.
namespace :import do
  desc "Import Balkan Ruby 2019 from its Wayback Machine snapshots (one-time)"
  task "balkan_ruby_2019" => :environment do
    BalkanRuby2019Import.new.run
  end
end

class BalkanRuby2019Import
  WAYBACK = "https://web.archive.org/web"
  ORIGIN = "https://balkanruby.com"

  # The snapshots we scrape, pinned, so the import never changes under us. The
  # recap page is from after the conference and has the talk videos. The home
  # page snapshot is the only one with the venue.
  RECAP = "20191018210044"
  HOME = "20190603073622"
  SCHEDULE = "20190609074501"

  NAME = "Balkan Ruby 2019"
  HOST = "2019.balkanruby.com"
  VENUE = "National Palace of Culture"

  # The CFP closed on 28th of February, as the 2019 branch of
  # https://github.com/balkanruby/balkanruby.com says.
  SPEAKER_APPLICATIONS_END_DATE = Date.new 2019, 2, 28

  def run
    if event = Event.find_by(name: NAME)
      abort "#{NAME} already exists with id #{event.id}. Nothing to import."
    end

    # Download everything first, so we don't hold the database write lock while
    # waiting on the network.
    puts "Scraping the Wayback Machine snapshots of #{ORIGIN}"
    site = scrape

    ActiveRecord::Base.transaction do
      import site
    end

    puts "Imported #{NAME}. Set DEVELOPMENT_EVENT=\"#{NAME}\" to see it locally."
  end

  private

  def scrape
    recap = widgets RECAP, "/2019"
    home = widgets HOME, "/"
    hero = widget recap, "LeadImageWidget"
    location = home.find { it["component"] == "LeadImageWidget" && it["settings"]["title"] == "Location" }["settings"]

    start_date, end_date = text(hero["description"]).match(/(\d+)\w* & (\d+)\w* of (\w+ \d{4})/).then do |match|
      [Date.parse("#{match[1]} #{match[3]}"), Date.parse("#{match[2]} #{match[3]}")]
    end
    schedule = scrape_schedule start_date

    {
      start_date:,
      end_date:,
      description: markdown(widget(recap, "TextSpotlightWidget")["description"]),
      hero_image: image(RECAP, hero["image"], sizes: %w[original fullscreen lead image]),
      speakers: scrape_speakers(recap, schedule),
      schedule:,
      venue: {
        description: markdown(location["description"]),
        image: image(HOME, location["image"], sizes: %w[original fullscreen lead image]),
      },
    }
  end

  # The videos don't say who gave the talk. Most of their titles match the
  # schedule. The rest have thumbnails named after the speaker, like
  # eileen-preview.jpg. The videos have the final titles, while the schedule
  # calls the keynotes just "Keynote".
  def scrape_speakers(recap, schedule)
    videos = widget(recap, "VideoGalleryWidget")["list"]

    widget(recap, "SpeakersWidget")["list"].map do |item|
      name = item["title"].strip
      first_name = name.split.first.downcase
      slot = schedule.find { it[:names] == [name] }

      video = videos.find { slot && normalize(it["title"]) == normalize(slot[:title]) }
      video ||= videos.find do |candidate|
        prefix = candidate.dig("thumbnail", "name").to_s.split("-").first.to_s.downcase
        prefix.present? && (first_name.start_with?(prefix) || prefix.start_with?(first_name))
      end

      {
        name:,
        link: item.dig("link", "link").presence,
        avatar: image(RECAP, item["image"], sizes: %w[square image original]),
        talk: video&.[]("title")&.strip || slot&.[](:title) || raise("Cannot find the talk of #{name}"),
        video_url: video&.[]("video_url"),
      }
    end
  end

  # The schedule has a table for each day. Its rows are the time, the title and
  # the names of the speakers, after an empty header row.
  def scrape_schedule(start_date)
    tables = widgets(SCHEDULE, "/schedule").select { it["component"] == "TableWidget" }

    tables.each_with_index.flat_map do |table, day|
      table["settings"]["table"].reject { |row| row.all?(&:blank?) }.map do |time, title, names|
        { date: start_date + day, time:, title: title.strip, names: names.to_s.split(",").map(&:strip) }
      end
    end
  end

  def import(site)
    # Use the same contacts and invoice sequence as the latest Balkan Ruby.
    latest = Event.where("name LIKE ?", "Balkan Ruby %").order(:start_date).last
    abort "Cannot find a Balkan Ruby event to copy the contacts from." unless latest

    venue = Venue.find_by(name: VENUE) || Venue.new(name: VENUE, description: site[:venue][:description])
    new_venue = venue.new_record?
    venue.save!
    venue.gallery_images.attach site[:venue][:image] if new_venue && site[:venue][:image]
    puts "#{new_venue ? 'Created' : 'Reused'} venue #{venue.name}"

    event = Event.create!(
      name: NAME,
      host: HOST,
      start_date: site[:start_date],
      end_date: site[:end_date],
      title: NAME,
      subtitle: "#{site[:start_date].strftime '%B %-d'}-#{site[:end_date].day}, #{site[:start_date].year} in Sofia, Bulgaria",
      description: site[:description],
      speaker_applications_end_date: SPEAKER_APPLICATIONS_END_DATE,
      venue:,
      **latest.slice(:contact_email, :twitter_url, :facebook_url, :youtube_url, :invoice_sequence_id).symbolize_keys,
    )
    event.hero_images.attach site[:hero_image] if site[:hero_image]
    puts "Created event #{event.name} with id #{event.id}"

    lineup = import_speakers event, site
    import_schedule event, site, lineup
  end

  def import_speakers(event, site)
    site[:speakers].to_h do |attributes|
      speaker = Speaker.find_by("lower(name) = lower(?)", attributes[:name]) || Speaker.new(name: attributes[:name])
      created = speaker.new_record?

      if attributes[:link]&.match? %r{\Ahttps://github\.com/}
        speaker.github_url = speaker.github_url.presence || attributes[:link]
      else
        speaker.social_url = speaker.social_url.presence || attributes[:link]
      end
      speaker.save!
      speaker.avatar.attach attributes[:avatar] if attributes[:avatar] && !speaker.avatar.attached?

      talk = Talk.create! name: attributes[:talk], video_url: attributes[:video_url], speakers: [speaker]
      member = event.lineup_members.create! speaker:, talk:, status: :confirmed, announced: true
      puts "#{created ? 'Created' : 'Reused'} speaker #{speaker.name}, talking about #{talk.name}#{' (no video)' unless talk.video_url}"

      [attributes[:name], member]
    end
  end

  # Slots with a single speaker from the lineup link to their talk. The rest,
  # like the panel, keep the names in the description.
  def import_schedule(event, site, lineup)
    schedule = event.create_schedule! published: true

    site[:schedule].each do |slot|
      member = lineup[slot[:names].first] if slot[:names].one?
      description = member ? member.talk.name : slot[:title]
      description += " with #{slot[:names].to_sentence}" if !member && slot[:names].any?

      schedule.slots.create!(
        date: slot[:date],
        time: Time.zone.parse("#{slot[:date]} #{slot[:time]}"),
        description:,
        lineup_member: member,
      )
    end

    puts "Created a schedule with #{schedule.slots.count} slots"
  end

  def widgets(timestamp, path)
    body = fetch(timestamp, path) or raise "Cannot find #{ORIGIN}#{path} at #{timestamp} in the Wayback Machine"
    props = Nokogiri::HTML(body, nil, "UTF-8").at_css("[data-react-props]")["data-react-props"]

    JSON.parse(props).dig "page", "widgets"
  end

  def widget(widgets, component) = widgets.find { it["component"] == component }["settings"]

  # The CMS made a few sizes of each image, but the archive has only some of
  # them, so take the first one it has.
  def image(timestamp, image, sizes:)
    sizes.each do |size|
      url = image.dig("urls", size) or next
      body = fetch(timestamp, url) or next

      return { io: StringIO.new(body), filename: image["name"] }
    end

    puts "Cannot find #{image['name']} in the Wayback Machine. Skipping it."
    nil
  end

  def markdown(html) = HTMLToMarkdown.convert Nokogiri::HTML.fragment(html.to_s)
  def text(html) = Nokogiri::HTML.fragment(html.to_s).text.squish
  def normalize(title) = title.downcase.gsub(/[^a-z0-9]/, "")

  # The Wayback Machine refuses connections for a while when it gets too many
  # requests, so we download one file at a time and retry with a backoff.
  # Returns nil if the file isn't in the archive.
  def fetch(timestamp, path)
    uri = URI "#{WAYBACK}/#{timestamp}id_/#{ORIGIN}#{path}"

    5.times do |attempt|
      sleep 30 * attempt

      response = get uri
      return response.body if response.is_a? Net::HTTPSuccess
      return nil if response.is_a? Net::HTTPNotFound

      puts "Got #{response.code} for #{uri}. Retrying."
    rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout => err
      puts "Got #{err.class} for #{uri}. Retrying."
    end

    raise "Cannot download #{uri}"
  end

  # The archive redirects to the closest snapshot of a file. It starts refusing
  # connections after about a dozen requests in a burst, so keep to about 15
  # requests a minute.
  def get(uri, redirects: 5)
    sleep 4
    response = Net::HTTP.get_response uri
    return response unless response.is_a?(Net::HTTPRedirection) && redirects.positive?

    get URI.join(uri, response["location"]), redirects: redirects - 1
  end

  # Converts the bits of HTML the 2019 website uses into Markdown.
  class HTMLToMarkdown
    BLOCKS = %w[p div h2 h3 ul ol blockquote]

    def self.convert(node) = new.blocks(node)

    def blocks(node)
      chunks = node.children.chunk_while { |a, b| !block?(a) && !block?(b) }
      chunks.map { |nodes| block?(nodes.first) ? block(nodes.first) : paragraph(nodes) }.compact_blank.join("\n\n")
    end

    private

    def block?(node) = BLOCKS.include?(node.name)

    def block(node)
      case node.name
      when "h2", "h3" then "#{'#' * node.name[1].to_i} #{paragraph node.children}"
      when "ul", "ol" then node.css("li").map { "- #{paragraph it.children}" }.join("\n")
      when "blockquote" then blocks(node).gsub(/^/, "> ")
      else blocks node
      end
    end

    def paragraph(nodes) = nodes.map { inline it }.join.gsub(/ {2,}(?=\S)/, " ").strip
    def content(node) = node.children.map { inline it }.join

    # The CMS sprinkles &nbsp; around, so treat it as a space.
    def inline(node)
      case node.name
      when "text" then node.text.gsub(/[[:space:]]+/, " ").gsub("<", "&lt;").gsub(">", "&gt;")
      when "a" then wrap content(node), "[", "](#{node['href']})"
      when "b", "strong" then wrap content(node), "**"
      when "em", "i" then wrap content(node), "*"
      when "br" then "  \n"
      when "comment" then ""
      else content node
      end
    end

    # Keep the whitespace around the markup, as in "*text* " and not "*text *".
    def wrap(text, open, close = open)
      lead, body, trail = text.match(/\A(\s*)(.*?)(\s*)\z/m).captures
      body.empty? ? text : "#{lead}#{open}#{body}#{close}#{trail}"
    end
  end
end
