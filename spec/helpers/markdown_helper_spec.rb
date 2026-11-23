require "rails_helper"

RSpec.case MarkdownHelper, type: :helper do
  test "render_markdown replaces the inline image placeholders without changing the content" do
    content = +"[1]\n\nHello"

    assert_eq helper.render_markdown(content, images: ["/cover.jpg"]),
              %(<p><img src="/cover.jpg" title="" alt="image 1" class="max-w-full h-auto border-2 border-brand-line rounded-md"></p>\n\n<p>Hello</p>\n)
    assert_eq content, "[1]\n\nHello"
  end

  test "render_plain strips the markdown" do
    assert_eq helper.render_plain("## Sofia\n\nWe are **happy** to [announce](https://balkanruby.com) it!"),
              "Sofia\n\nWe are happy to announce it!"
  end

  test "render_plain drops the inline image placeholders" do
    assert_eq helper.render_plain("[1]\n\nWe are happy to announce **Balkan Ruby 2020**!\n\n[2]\n\nSee you in Sofia."),
              "We are happy to announce Balkan Ruby 2020!\n\nSee you in Sofia."
  end

  test "render_plain keeps the brackets in code" do
    assert_eq helper.render_plain("Take `ARGV[1]`."), "Take ARGV[1]."
  end

  test "render_plain drops the markdown images" do
    assert_eq helper.render_plain("![Sofia](/sofia.jpg)\n\nSee you in Sofia."), "See you in Sofia."
  end

  test "render_plain drops the HTML tags and keeps their text" do
    assert_eq helper.render_plain(%(Get <a href="/checkouts"><b>36% off</b></a> now!\n\n<iframe src="https://maps.google.com"></iframe>\n\n<div>See you in Sofia.</div>)),
              "Get 36% off now!\n\nSee you in Sofia."
  end

  test "render_plain does not escape the text" do
    assert_eq helper.render_plain("Svetlio & Svetlio &amp; 1 < 2 &mdash; \"quoted\""), %(Svetlio & Svetlio & 1 < 2 — "quoted")
  end
end
