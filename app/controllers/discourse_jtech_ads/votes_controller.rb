# frozen_string_literal: true

module DiscourseJtechAds
  # A member's thumbs up or down on an ad they can see; one vote per member
  # and ad, final once cast.
  class VotesController < ::ApplicationController
    requires_plugin "jtech-tools"

    before_action :ensure_logged_in

    def update
      raise Discourse::NotFound unless DiscourseJtechAds.enabled?

      key = params.require(:key).to_s
      ad = DiscourseJtechAds.visible_to(guardian).find { it.key == key }
      # the forum's own (house) content has no thumbs
      raise Discourse::NotFound if ad.nil? || ad.house

      value = params.require(:value).to_i
      raise Discourse::InvalidParameters.new(:value) if VOTE_VALUES.exclude?(value)

      RateLimiter.new(current_user, "jtech-ad-vote", 30, 1.minute).performed!

      existing = Vote.find_by(user_id: current_user.id, ad_key: key)
      return render json: { v: existing.value }, status: :conflict if existing

      begin
        Vote.create!(user_id: current_user.id, ad_key: key, value: value)
      rescue ActiveRecord::RecordNotUnique
        existing = Vote.find_by!(user_id: current_user.id, ad_key: key)
        return render json: { v: existing.value }, status: :conflict
      end

      # No counts here, for anyone: admins see them on the Ads tab
      render json: { v: value }
    end
  end
end
