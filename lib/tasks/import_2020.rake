require "net/http"

# One-time import of Balkan Ruby 2020. We cancelled it in March 2020 due to
# COVID-19, after we had selected the speakers. Its website ran on a CMS at
# https://balkanruby.com that is long gone, so we scrape its snapshots in the
# Wayback Machine. The CMS kept its images on Google Cloud Storage, where they
# still are, so we download them from there.
#
# There are two versions of the website. The one from November 2019 announced
# the conference and its first speakers. The one from March 2020 announced the
# cancellation, with the full lineup and the sponsors. The Wayback Machine has
# nothing from January and February 2020, and no schedule.
#
# The task stops if the event already exists, so running it twice is safe.
# Remove it once it has been run in production.
namespace :import do
  desc "Import Balkan Ruby 2020 from its Wayback Machine snapshots (one-time)"
  task "balkan_ruby_2020" => :environment do
    BalkanRuby2020Import.new.run
  end
end

class BalkanRuby2020Import
  WAYBACK = "https://web.archive.org/web"
  ORIGIN = "https://balkanruby.com"

  # The snapshots we scrape, pinned, so the import never changes under us. The
  # homepage snapshots are from before and after the cancellation. The
  # partners page and the announcement blog post come from the next version of
  # the CMS, which kept the same content.
  ANNOUNCED = "20191116200255"
  CANCELLED = "20200806153115"
  PARTNERS = "20201206010322"
  ANNOUNCEMENT = "20210301030818"

  NAME = "Balkan Ruby 2020"
  HOST = "2020.balkanruby.com"

  # The CFP closed on 1st of February, as the announcement blog post says.
  SPEAKER_APPLICATIONS_END_DATE = Date.new 2020, 2, 1

  # The cancellation message was on the homepage, signed by the whole team. We
  # publish it as a blog post by Vestimir.
  CANCELLATION_AUTHOR = "Vestimir"

  # The partners page lists the sponsors in two tiers. The prices and the perks
  # come from the sponsorship packages PDF that the homepage linked to. We
  # don't know what each sponsor actually paid, so we record the package price.
  VARIANTS = {
    "Ultra" => {
      package: "Sponsor",
      price: 5000,
      perks: <<~MARKDOWN,
        - Social promotion: we will announce your company sponsorship in 2 posts (Twitter + Facebook)
        - Monochrome company logo included in the footer of all conference emails
        - Your logo and company description (100 words) in the dedicated Sponsors page
        - Your logo in the conference mobile app
        - Your logo on the conference badges
        - Your swag (stickers, flyers, etc.) at the registration table
        - Exhibit space: 3x3m booth (provided by you) and 2 roll-up banners
        - 1 roll-up banner near the main stage
        - Dedicated slide with company logo during breaks
        - Your logo at the start of all conference videos
        - 3 conference passes
      MARKDOWN
    },
    "Pro" => {
      package: "Sponsor",
      price: 3000,
      perks: <<~MARKDOWN,
        - Social promotion: we will announce your company sponsorship in 2 posts (Twitter + Facebook)
        - Monochrome company logo included in the footer of all conference emails
        - Your logo and company description (100 words) in the dedicated Sponsors page
        - Your logo in the conference mobile app
        - Your logo on the conference badges
        - Your swag (stickers, flyers, etc.) at the registration table
        - Exhibit space: 2×2m table and roll-up banner
        - Dedicated slide with company logo during breaks
        - Your logo at the start of all conference videos
        - 3 conference passes
      MARKDOWN
    },
  }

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
    home = snapshot CANCELLED, "/"
    cancelled = cms home
    announced = cms snapshot(ANNOUNCED, "/")

    dates = text(widget(announced["widgets"], "LeadImageWidget")["description"])
    start_date, end_date = dates.match(/(\d+) – (\d+) (\w+ \d{4})/).then do |match|
      [Date.parse("#{match[1]} #{match[3]}"), Date.parse("#{match[2]} #{match[3]}")]
    end

    {
      start_date:,
      end_date:,
      title: widget(cancelled["widgets"], "LeadImageWidget")["title"].strip,
      description: home.at_css("meta[name=description]")["content"],
      speakers: scrape_speakers(cancelled["widgets"], announced["widgets"]),
      sponsors: scrape_sponsors,
      posts: [scrape_announcement, scrape_cancellation(cancelled)],
    }
  end

  # The cancelled homepage lists the full lineup as "Talk title (Company)".
  # The talks of the first speakers we announced were still to be announced.
  # Those speakers had a short bio and a link on the earlier homepage.
  def scrape_speakers(cancelled, announced)
    bios = widget(announced, "SpeakersWidget")["list"].to_h { [it["title"].strip, it["description"]] }

    widget(cancelled, "SpeakersWidget")["list"].map do |item|
      name = item["title"].strip
      details = Nokogiri::HTML.fragment item["description"]
      details.css("strong").remove
      talk = details.text.squish
      bio = bios[name]

      {
        name:,
        talk: (talk unless talk.match?(/\Ato be announced\z/i)),
        bio: (markdown bio if bio),
        link: (Nokogiri::HTML.fragment(bio).at_css("a")&.[]("href") if bio),
        avatar: image(item["image"]),
      }
    end
  end

  # The partners page has a section title for each tier, followed by the list
  # of its partners.
  def scrape_sponsors
    tier = nil
    sponsors = []

    next_widgets(snapshot(PARTNERS, "/partners")).each do |widget|
      settings = widget["settings"]
      tier = settings["title"].strip if widget["component"] == "SectionTitleWidget"
      next unless widget["component"] == "MediaList"

      settings["list"].each do |item|
        sponsors << {
          tier:,
          name: item["title"].strip,
          url: item.dig("link", "link"),
          description: markdown(item["description"]),
          logo: image(item["icon"]),
        }
      end
    end

    sponsors
  end

  # The announcement is a page of widgets: a cover image with the date and the
  # author, text boxes, section titles and call to action buttons.
  def scrape_announcement
    widgets = next_widgets snapshot(ANNOUNCEMENT, "/blog/announcing-balkan-ruby-2020")
    lead = widget widgets, "LeadImageWidget"
    date, author = text(lead["description"]).split("|").map(&:strip)
    cover = image lead["image"]

    content = widgets.map do |widget|
      settings = widget["settings"]

      case widget["component"]
      when "LeadImageWidget" then ("[1]" if cover)
      when "SectionTitleWidget" then "## #{settings['title'].strip}"
      when "TextBoxWidget" then markdown(settings["text"])
      when "CtaWidget"
        buttons = [settings["button_1"], settings["button_2"]].select { it["label"].present? }
        [markdown(settings["description"]), *buttons.map { "[#{it['label']}](#{it['link']})" }].compact_blank.join("\n\n")
      end
    end

    {
      title: lead["title"].strip,
      date: Date.parse(date),
      author:,
      content: content.compact_blank.join("\n\n"),
      images: [cover].compact,
    }
  end

  # The cancellation message was on the homepage, which the CMS last updated on
  # the day we cancelled. It links to the speakers further down the homepage.
  def scrape_cancellation(page)
    {
      title: page["title"].strip,
      date: Date.parse(page["updated_at"]),
      author: CANCELLATION_AUTHOR,
      content: markdown(widget(page["widgets"], "TextBoxWidget")["text"]).gsub("(#speakers)", "(/speakers)"),
      images: [],
    }
  end

  def import(site)
    # Use the same contacts and invoice sequence as the latest Balkan Ruby.
    latest = Event.where("name LIKE ?", "Balkan Ruby %").order(:start_date).last
    abort "Cannot find a Balkan Ruby event to copy the contacts from." unless latest

    event = Event.create!(
      name: NAME,
      host: HOST,
      start_date: site[:start_date],
      end_date: site[:end_date],
      title: site[:title],
      subtitle: "#{site[:start_date].strftime '%B %-d'}-#{site[:end_date].day}, #{site[:start_date].year} in Sofia, Bulgaria",
      description: site[:description],
      speaker_applications_end_date: SPEAKER_APPLICATIONS_END_DATE,
      **latest.slice(:contact_email, :twitter_url, :facebook_url, :youtube_url, :invoice_sequence_id).symbolize_keys,
    )
    puts "Created event #{event.name} with id #{event.id}"

    import_speakers event, site
    import_sponsors event, site
    import_posts event, site
  end

  def import_speakers(event, site)
    site[:speakers].each do |attributes|
      speaker = Speaker.find_by("lower(name) = lower(?)", attributes[:name]) || Speaker.new(name: attributes[:name])
      created = speaker.new_record?

      speaker.bio = speaker.bio.presence || attributes[:bio]
      if attributes[:link]&.match? %r{\Ahttps://github\.com/}
        speaker.github_url = speaker.github_url.presence || attributes[:link]
      elsif attributes[:link]
        speaker.social_url = speaker.social_url.presence || attributes[:link]
      end
      speaker.save!
      speaker.avatar.attach attributes[:avatar] if attributes[:avatar] && !speaker.avatar.attached?

      talk = Talk.create! name: attributes[:talk], speakers: [speaker] if attributes[:talk]
      event.lineup_members.create! speaker:, talk:, status: :confirmed, announced: true
      puts "#{created ? 'Created' : 'Reused'} speaker #{speaker.name}, #{talk ? "talking about #{talk.name}" : 'with a talk to be announced'}"
    end
  end

  def import_sponsors(event, site)
    site[:sponsors].group_by { it[:tier] }.each do |tier, sponsors|
      details = VARIANTS.fetch tier
      package = event.sponsorship_packages.find_or_create_by! name: details[:package]
      variant = package.variants.create! name: tier, price: details[:price], perks: details[:perks]

      sponsors.each do |attributes|
        sponsor = Sponsor.find_by("lower(name) = lower(?)", attributes[:name]) ||
                  Sponsor.new(attributes.slice(:name, :url, :description))
        created = sponsor.new_record?
        sponsor.save!
        sponsor.logo.attach attributes[:logo] if attributes[:logo] && !sponsor.logo.attached?

        event.sponsorships.create!(
          sponsor:,
          variant:,
          price_paid: variant.price,
          reason: "Imported from the 2020 website. We cancelled the event. The price is the package price, not necessarily what they paid.",
        )
        puts "#{created ? 'Created' : 'Reused'} #{tier} sponsor #{sponsor.name}"
      end
    end
  end

  def import_posts(event, site)
    site[:posts].each do |post|
      record = event.blog_posts.create!(
        title: post[:title],
        date: post[:date],
        author: author(post[:author]),
        content: post[:content],
        published_at: post[:date].in_time_zone,
      )
      record.images.attach post[:images] if post[:images].any?
      puts "Created blog post #{record.title} by #{record.author.name}"
    end
  end

  # The posts are signed with first names, or by the whole team.
  def author(name)
    user = User.find_by "name LIKE ?", "#{name} %"
    return user if user

    fallback = User.organizer.order(:id).first
    puts "Cannot find a user named #{name}. Using #{fallback.name} as the author of their posts."
    fallback
  end

  def snapshot(timestamp, path)
    body = fetch("#{WAYBACK}/#{timestamp}id_/#{ORIGIN}#{path}") or raise "Cannot find #{ORIGIN}#{path} at #{timestamp} in the Wayback Machine"
    Nokogiri::HTML body, nil, "UTF-8"
  end

  # The CMS embedded each page as JSON in a data-react-props attribute.
  def cms(doc) = JSON.parse(doc.at_css("[data-react-props]")["data-react-props"]).fetch("page")

  # The next version of the CMS rendered the pages with Next.js, which keeps
  # them in its Apollo cache.
  def next_widgets(doc)
    data = JSON.parse(doc.at_css("script#__NEXT_DATA__").text).dig "props", "pageProps", "apolloState", "data"
    data.values.find { it["__typename"] == "Page" }.dig "widgets", "json"
  end

  def widget(widgets, component) = widgets.find { it["component"] == component }["settings"]

  # The CMS made a few sizes of each image. Take the original, if it's there.
  def image(image)
    %w[original fullscreen image square].each do |size|
      url = image.dig("urls", size) or next
      body = fetch(url) or next

      return { io: StringIO.new(body), filename: image["name"] }
    end

    puts "Cannot download #{image['name']}. Skipping it."
    nil
  end

  def markdown(html) = HTMLToMarkdown.convert Nokogiri::HTML.fragment(html.to_s)
  def text(html) = Nokogiri::HTML.fragment(html.to_s).text.squish

  # The Wayback Machine refuses connections for a while when it gets too many
  # requests, so we download one file at a time and retry with a backoff.
  # Returns nil if the file isn't there.
  def fetch(url)
    uri = URI url

    5.times do |attempt|
      sleep 30 * attempt

      response = get uri
      return response.body if response.is_a? Net::HTTPSuccess
      return nil if response.is_a?(Net::HTTPClientError) && !response.is_a?(Net::HTTPTooManyRequests)

      puts "Got #{response.code} for #{uri}. Retrying."
    rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout => err
      puts "Got #{err.class} for #{uri}. Retrying."
    end

    raise "Cannot download #{uri}"
  end

  # The Wayback Machine redirects to the closest snapshot of a file. It starts
  # refusing connections after about a dozen requests in a burst, so keep to
  # about 15 requests a minute.
  def get(uri, redirects: 5)
    sleep 4 if uri.host == "web.archive.org"
    response = Net::HTTP.get_response uri
    return response unless response.is_a?(Net::HTTPRedirection) && redirects.positive?

    get URI.join(uri, response["location"]), redirects: redirects - 1
  end

  # Converts the bits of HTML the 2020 website uses into Markdown.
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
