class Event < ApplicationRecord
  belongs_to :invoice_sequence
  belongs_to :venue, optional: true
  has_one :schedule
  has_one :slideshow
  has_one :media_gallery
  has_many :orders
  has_many :ticket_types, -> { order :price }
  has_many :tickets, through: :orders
  has_many :lineup_members
  has_many :blog_posts
  has_many :community_partners
  has_many :event_notes
  has_many :sponsorship_packages
  has_many :sponsorship_variants, through: :sponsorship_packages, source: :variants
  has_many :sponsorships
  has_many :contract_templates
  has_many :contracts
  has_many :job_postings
  has_many :announcements
  has_many :communication_drafts
  has_one :event_activity
  has_many :proposals
  has_many :communications, through: :communication_drafts
  has_many :speakers, -> { merge(LineupMember.confirmed) }, through: :lineup_members
  has_one_attached :logo
  has_one_attached :ogp_image
  has_many_attached :hero_images

  time_as_boolean :announced

  def self.announced = where.not(announced_at: nil)
  def self.past = where(end_date: ...Date.current)

  validates :name, presence: true
  validates :start_date, presence: true
  validates :end_date, presence: true

  def active_announcement = announcements.active_for self

  def sponsors = sponsorships.includes(:sponsor).order(price_paid: :desc)

  def speaker_applications_countdown = FinalCountdown.until speaker_applications_end_date
  def beginning_countdown = FinalCountdown.until start_date

  def upcoming? = Date.current.before? start_date
  def sales_tickets? = ticket_types.any? && Time.current.before?(end_date.end_of_day)
  def accepts_speaking_applications? = speaker_applications_countdown.ongoing?
end
