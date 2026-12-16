class HistoriesController < ApplicationController
  def show
    @events =
      Event.announced.past
        .includes(:venue, lineup_members: { speaker: { avatar_attachment: :blob } }, media_gallery: { photos_attachments: :blob })
        .with_attached_hero_images
        .order(start_date: :desc)
  end
end
