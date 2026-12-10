# frozen_string_literal: true

module DiscourseDualLogin
  # A rule said no. `reason` keys the message under dual_login.errors;
  # `details` fills it in.
  class Error < StandardError
    attr_reader :reason, :details

    # Answered exactly as core answers a missing page, so a user without a
    # grant can't tell it apart from a disabled feature.
    NOT_FOUND = %i[disabled no_grant].freeze

    STATUS = { not_linked: 404, stale: 409 }.freeze

    def initialize(reason, **details)
      @reason = reason
      @details = details
      super(reason.to_s)
    end

    def not_found?
      NOT_FOUND.include?(reason)
    end

    def status
      STATUS.fetch(reason, 422)
    end

    def message_text
      values = details.dup
      values[:reason] = I18n.t("dual_login.reasons.#{values[:reason]}") if values[:reason]
      I18n.t("dual_login.errors.#{reason}", **values)
    end
  end

  # Shared by the plugin's controllers.
  module RenderErrors
    extend ActiveSupport::Concern

    included do
      rescue_from DiscourseDualLogin::Error do |e|
        if e.not_found?
          rescue_discourse_actions(:not_found, 404)
        else
          render_json_error(e.message_text, status: e.status, extras: { reason: e.reason })
        end
      end
    end
  end
end
