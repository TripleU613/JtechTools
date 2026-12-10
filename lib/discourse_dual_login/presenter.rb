# frozen_string_literal: true

module DiscourseDualLogin
  module Presenter
    CACHE_KEY = "jtech.dual_login.current_user"

    # Only ever about the requester, and only for a browser cookie session:
    # impersonation, API keys, user API keys (third-party apps) and the
    # shared-session header never see the partner.
    def self.current_user_payload(user, request)
      return nil if user.nil? || request.nil?

      cache = (request.env[CACHE_KEY] ||= {})
      return cache[user.id] if cache.key?(user.id)

      cache[user.id] = build_current_user_payload(user, request)
    end

    def self.build_current_user_payload(user, request)
      return nil unless DiscourseDualLogin.enabled?

      partner_id = Grant.partner_id(user.id)
      return nil if partner_id.nil?

      token = Auth::SessionConfirmation.browser_token(request, user)
      return nil if token.nil?

      partner = User.find_by(id: partner_id)
      reasons = Eligibility.reasons([user, partner].compact)
      return nil if partner.nil? || reasons.values.any?

      {
        partner: {
          id: partner.id,
          username: partner.username,
          name: partner.name,
          avatar_template: partner.avatar_template,
        },
        linked:
          Link
            .usable
            .where(active_token_id: token.id, active_user_id: user.id, dormant_user_id: partner.id)
            .exists?,
      }
    end
    private_class_method :build_current_user_payload

    def self.admin_index
      grants =
        Grant
          .where("user_id < partner_user_id")
          .includes(:user, :partner_user, :granted_by)
          .order(created_at: :desc)
          .to_a
      users = grants.flat_map { |g| [g.user, g.partner_user] }.compact
      reasons = Eligibility.reasons(users)
      ids = users.map(&:id)

      browsers =
        Link.where(active_user_id: ids).where.not(active_token_id: nil).group(:active_user_id).count
      last_switched = Link.where(active_user_id: ids).group(:active_user_id).maximum(:switched_at)

      {
        enabled: DiscourseDualLogin.enabled?,
        local_logins: DiscourseDualLogin.local_logins?,
        grants:
          grants.map do |grant|
            pair = [grant.user, grant.partner_user]
            {
              id: grant.id,
              users: pair.map { |u| admin_user(u, reasons[u.id]) },
              granted_by:
                grant.granted_by &&
                  { id: grant.granted_by.id, username: grant.granted_by.username },
              created_at: grant.created_at,
              browsers: pair.sum { |u| browsers[u.id].to_i },
              last_switched_at: pair.filter_map { |u| last_switched[u.id] }.max,
            }
          end,
      }
    end

    def self.admin_user(user, reason)
      {
        id: user.id,
        username: user.username,
        name: user.name,
        avatar_template: user.avatar_template,
        cant_use: reason && I18n.t("dual_login.reasons.#{reason}"),
      }
    end
    private_class_method :admin_user
  end
end
