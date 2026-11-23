require "net/http"

# One-time import of Balkan Ruby 2018. Its website is a static Next.js export
# that https://2018.balkanruby.com still serves from the docs/ directory of
# https://github.com/balkanruby/balkanruby.com. We scrape the exported HTML and
# take the talk abstracts from store.js, as the export never rendered them.
#
# The task stops if the event already exists, so running it twice is safe.
# Remove it once it has been run in production.
namespace :import do
  desc "Import Balkan Ruby 2018 from its static website (one-time)"
  task "balkan_ruby_2018" => :environment do
    BalkanRuby2018Import.new.run
  end
end

class BalkanRuby2018Import
  # The last commit on master, so the scraped content never changes under us.
  SOURCE = "https://raw.githubusercontent.com/balkanruby/balkanruby.com/5323d60ed2f8c0d473dc59ee3837d18fbc414bf3"

  NAME = "Balkan Ruby 2018"
  HOST = "2018.balkanruby.com"
  VENUE = "Generator Sofia"

  # The CFP closed on 14th of February, as the "CFP Time" blog post says.
  SPEAKER_APPLICATIONS_END_DATE = Date.new 2018, 2, 14

  # The sponsors page lists the sponsors in two tiers and thanks the companies
  # that sent us their speakers. The prices and the perks come from the
  # packages PDF that the page links to. We don't know what each sponsor
  # actually paid, so we record the package price.
  VARIANTS = {
    "Pro" => {
      package: "Sponsor",
      price: 2000,
      perks: <<~MARKDOWN,
        - Twitter promotion: we will announce your company sponsorship in 3 tweets
        - Monochrome company logo included in the footer of all conference emails
        - Your logo and company description (100 words) in the dedicated Sponsors page
        - Your logo on the conference badges
        - Swag in attendee goodie bag
        - Exhibit space: 2×2m table and roll-up banner
        - 1 roll-up banner near the main stage
        - Dedicated slide with company logo during breaks
        - 3 conference passes
      MARKDOWN
    },
    "Standard" => {
      package: "Sponsor",
      price: 1000,
      perks: <<~MARKDOWN,
        - Twitter promotion: we will announce your company sponsorship in 3 tweets
        - Your logo and company description (100 words) in the dedicated Sponsors page
        - Monochrome company logo included in the footer of all conference emails
        - Your logo on the conference badges
        - Swag in attendee goodie bag
        - Roll-up banner at the Sponsors Hall
        - 2 conference passes
      MARKDOWN
    },
    "Speaker travel" => {
      package: "Supporter",
      price: 0,
      perks: "- Logo on the website",
    },
  }

  def run
    if event = Event.find_by(name: NAME)
      abort "#{NAME} already exists with id #{event.id}. Nothing to import."
    end

    # Download everything first, so we don't hold the database write lock while
    # waiting on the network.
    puts "Scraping #{SOURCE}"
    site = scrape

    ActiveRecord::Base.transaction do
      import site
    end

    puts "Imported #{NAME}. Set DEVELOPMENT_EVENT=\"#{NAME}\" to see it locally."
  end

  private

  def scrape
    home = page ""
    start_date, end_date = home.at_css(".hero p").text.match(/(\d+) – (\d+) (\w+ \d{4})/).then do |match|
      [Date.parse("#{match[1]} #{match[3]}"), Date.parse("#{match[2]} #{match[3]}")]
    end

    {
      start_date:,
      end_date:,
      description: home.at_css("meta[name=description]")["content"],
      logo: image("/static/assets/balkanruby-logo.svg"),
      speakers: scrape_speakers,
      schedule: scrape_schedule(start_date),
      sponsors: scrape_sponsors,
      posts: scrape_posts,
      venue: scrape_venue,
    }
  end

  def scrape_speakers
    abstracts = fetch("store.js").force_encoding("UTF-8").scan(/anchor: '(\w+)'.*?description: `(.*?)`/m).to_h do |anchor, html|
      abstract = HTMLToMarkdown.convert Nokogiri::HTML.fragment(html)
      [anchor, (abstract unless abstract.match?(/\Acoming soon/i))]
    end

    page("speakers").css(".thumb[id]").map do |node|
      link = node.at_css(".meta a")&.[]("href")

      {
        anchor: node["id"],
        name: node.at_css("h3").text.strip,
        link:,
        bio: HTMLToMarkdown.convert(node.css(".eight > div").last, base: link),
        avatar: image(node.at_css("img")["src"]),
        abstract: abstracts[node["id"]],
      }
    end
  end

  # Rows with a single cell are the day names, the rest are the slots.
  def scrape_schedule(start_date)
    day = -1

    page("schedule").css(".schedule tr").filter_map do |row|
      time, details = row.css "td"
      unless details
        day += 1
        next
      end

      {
        date: start_date + day,
        time: time.text.strip,
        title: details.at_css("span").text.strip,
        anchor: details.at_css("a")&.[]("href").to_s.split("#", 2).last.presence,
      }
    end
  end

  def scrape_sponsors
    doc = page "sponsors"
    pro, standard = doc.css(".partner-feed").map do |feed|
      feed.css(".partner").map do |node|
        {
          name: node.at_css("h3").text.strip,
          url: node.at_css(".meta a")["href"],
          description: HTMLToMarkdown.convert(node.css(".eight > div").last),
          logo: image(node.at_css("img")["src"]),
        }
      end
    end

    speaker_travel = doc.css(".partner-logos a").map do |node|
      { name: node["title"], url: node["href"], description: nil, logo: image(node.at_css("img")["src"]) }
    end

    { "Pro" => pro, "Standard" => standard, "Speaker travel" => speaker_travel }
  end

  # The blog page lists the published posts. A couple of easter egg posts are
  # only linked from other posts, so follow the links and import them as
  # unpublished. They stay reachable through the links.
  def scrape_posts
    listed = page("blog").css(".article-list h3 a").map { post_slug it["href"] }
    queue = listed.dup
    posts = {}

    while slug = queue.shift
      next if posts.key? slug

      posts[slug] = scrape_post slug, published: listed.include?(slug)
      queue.concat posts[slug][:links]
    end

    posts.values.sort_by { [it[:date], it[:published] ? 0 : 1] }
  end

  def scrape_post(slug, published:)
    doc = page "blog/#{slug}"
    meta = doc.at_css ".article-title .meta"
    images = []

    # Figures become [N] placeholders that render_markdown swaps with the
    # attached images. The venue slider repeats its caption, so show it once.
    # Some .text containers wrap another .text, so skip the nested ones.
    sections = doc.css(".text, figure").reject { it.ancestors(".text").any? }
    sections = sections.chunk_while { |a, b| a.name == "figure" && b.name == "figure" }
    content = sections.map do |nodes|
      next HTMLToMarkdown.convert nodes.first unless nodes.first.name == "figure"

      placeholders = nodes.map do |figure|
        images << image(figure.at_css("img")["src"])
        "[#{images.size}]"
      end
      captions = nodes.filter_map { it.at_css("figcaption")&.text&.strip }.uniq

      [*placeholders, *captions.map { "*#{it}*" }].join("\n\n")
    end

    {
      slug:,
      published:,
      title: doc.at_css(".article-title h1").text.strip,
      date: Date.parse(meta.text[/\d+ \w+ \d{4}/]),
      author: meta.at_css("a").text.strip,
      content: content.compact_blank.join("\n\n"),
      images:,
      links: doc.css(".text a[href^='/blog/']").map { post_slug it["href"] },
    }
  end

  # The venue blog post introduces Generator in its second to fourth
  # paragraphs. The rest is about the conference.
  def scrape_venue
    doc = page "blog/introducing-generator"

    {
      url: doc.at_css(".text a[href*=generator]")["href"],
      description: doc.css(".text p")[1..3].map { HTMLToMarkdown.convert it }.join("\n\n"),
    }
  end

  def import(site)
    # Use the same contacts and invoice sequence as the latest Balkan Ruby.
    latest = Event.where("name LIKE ?", "Balkan Ruby %").order(:start_date).last
    abort "Cannot find a Balkan Ruby event to copy the contacts from." unless latest

    venue = Venue.find_by(name: VENUE) || Venue.new(name: VENUE, **site[:venue])
    new_venue = venue.new_record?
    venue.save!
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
    event.logo.attach site[:logo]
    puts "Created event #{event.name} with id #{event.id}"

    lineup = import_speakers event, site
    import_schedule event, site, lineup
    import_sponsors event, site
    posts = import_posts event, site

    # The venue photos are in the venue blog post.
    if new_venue
      venue.gallery_images.attach posts.fetch("introducing-generator").images.blobs
    end
  end

  def import_speakers(event, site)
    titles = site[:schedule].to_h { [it[:anchor], it[:title]] }

    site[:speakers].to_h do |attributes|
      speaker = Speaker.find_by("lower(name) = lower(?)", attributes[:name]) || Speaker.new(name: attributes[:name])
      created = speaker.new_record?

      speaker.bio = speaker.bio.presence || attributes[:bio]
      if attributes[:link]&.match? %r{\Ahttps://github\.com/}
        speaker.github_url = speaker.github_url.presence || attributes[:link]
      else
        speaker.social_url = speaker.social_url.presence || attributes[:link]
      end
      speaker.save!
      speaker.avatar.attach attributes[:avatar] unless speaker.avatar.attached?

      talk = Talk.create! name: titles.fetch(attributes[:anchor]), description: attributes[:abstract], speakers: [speaker]
      member = event.lineup_members.create! speaker:, talk:, status: :confirmed, announced: true
      puts "#{created ? 'Created' : 'Reused'} speaker #{speaker.name}, talking about #{talk.name}"

      [attributes[:anchor], member]
    end
  end

  def import_schedule(event, site, lineup)
    schedule = event.create_schedule! published: true

    site[:schedule].each do |slot|
      schedule.slots.create!(
        date: slot[:date],
        time: Time.zone.parse("#{slot[:date]} #{slot[:time]}"),
        description: slot[:title],
        lineup_member: (lineup.fetch slot[:anchor] if slot[:anchor]),
      )
    end

    puts "Created a schedule with #{schedule.slots.count} slots"
  end

  def import_sponsors(event, site)
    site[:sponsors].each do |tier, sponsors|
      details = VARIANTS.fetch tier
      package = event.sponsorship_packages.find_or_create_by! name: details[:package]
      variant = package.variants.create! name: tier, price: details[:price], perks: details[:perks]

      sponsors.each do |attributes|
        sponsor = Sponsor.find_by("lower(name) = lower(?)", attributes[:name]) ||
                  Sponsor.new(attributes.slice(:name, :url, :description))
        created = sponsor.new_record?
        sponsor.save!
        sponsor.logo.attach attributes[:logo] unless sponsor.logo.attached?

        event.sponsorships.create!(
          sponsor:,
          variant:,
          price_paid: variant.price,
          reason: "Imported from #{HOST}. The price is the package price, not necessarily what they paid.",
        )
        puts "#{created ? 'Created' : 'Reused'} #{tier} sponsor #{sponsor.name}"
      end
    end
  end

  def import_posts(event, site)
    authors = Hash.new { |hash, name| hash[name] = author name }

    posts = site[:posts].to_h do |post|
      record = event.blog_posts.create!(
        title: post[:title],
        date: post[:date],
        author: authors[post[:author]],
        content: post[:content],
        published_at: (post[:date].in_time_zone if post[:published]),
      )
      record.images.attach post[:images] if post[:images].any?
      puts "Created #{'unpublished ' unless post[:published]}blog post #{record.title} by #{record.author.name}"

      [post[:slug], record]
    end

    # Point the links between the posts to their new addresses.
    posts.each_value do |record|
      record.update! content: record.content.gsub(%r{\(/blog/([\w-]+)\)}) { "(/blogs/#{posts.fetch(Regexp.last_match(1)).id})" }
    end
  end

  # The posts are signed with first names only.
  def author(first_name)
    user = User.find_by "name LIKE ?", "#{first_name} %"
    return user if user

    fallback = User.organizer.order(:id).first
    puts "Cannot find a user named #{first_name}. Using #{fallback.name} as the author of their posts."
    fallback
  end

  def page(path) = Nokogiri::HTML(fetch("docs/#{path}/index.html".squeeze("/")), nil, "UTF-8")
  def image(src) = { io: StringIO.new(fetch("docs#{src}")), filename: File.basename(src) }
  def post_slug(href) = href.delete_prefix("/blog/")

  def fetch(path)
    uri = URI "#{SOURCE}/#{path}"
    response = Net::HTTP.get_response uri
    raise "Cannot download #{uri}: #{response.code} #{response.message}" unless response.is_a? Net::HTTPSuccess

    response.body
  end

  # Converts the bits of HTML the 2018 website uses into Markdown.
  class HTMLToMarkdown
    BLOCKS = %w[p div h2 h3 ul ol blockquote]

    def self.convert(node, base: nil) = new(base).blocks(node)

    # Relative links resolve against the base URL, if given.
    def initialize(base)
      @base = base
    end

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

    def inline(node)
      case node.name
      when "text" then node.text.gsub(/\s+/, " ").gsub("<", "&lt;").gsub(">", "&gt;")
      when "a" then wrap content(node), "[", "](#{url node['href']})"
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

    def url(href) = @base && URI(href).relative? ? URI.join(@base, href).to_s : href
  end
end
