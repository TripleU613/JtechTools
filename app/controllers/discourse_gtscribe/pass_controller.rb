# frozen_string_literal: true

module DiscourseGtscribe
  class PassController < ::ApplicationController
    requires_plugin "jtech-tools"
    before_action :ensure_logged_in

    def show
      raise Discourse::NotFound unless DiscourseGtscribe.allowed_for?(current_user)
      pass = DiscourseGtscribe.pass(user: current_user, ip: request.remote_ip)
      raise Discourse::NotFound if pass.blank?

      response.headers["Cache-Control"] = "no-store"
      render json: { pass: pass }
    end
  end
end
