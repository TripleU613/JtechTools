# frozen_string_literal: true

module DiscourseDualLogin
  module Presenter
    CACHE_KEY = "jtech.dual_login.current_user"

    # Only ever about the requester, and only for a browser cookie session:
    # impersonation, API keys, user API keys (third-party apps) and the
    # shared-session header never see the linked accounts. It lists the
    # accounts linked directly to this one, never their own links.
    def self.current_user_payload(user, request)
      return nil if user.nil? || request.nil?

      cache = (request.env[CACHE_KEY] ||= {})
      return cache[user.id] if cache.key?(user.id)

      cache[user.id] = build_current_user_payload(user, request)
    end

    def self.build_current_user_payload(user, request)
      return nil unless DiscourseDualLogin.enabled?

      linked_ids = Grant.linked_ids(user.id)
      return nil if linked_ids.empty?

      token = Auth::SessionConfirmation.browser_token(request, user)
      return nil if token.nil?

      linked = User.where(id: linked_ids).order(:username_lower).to_a
      reasons = Eligibility.reasons([user, *linked])
      return nil if reasons[user.id]

      accounts = linked.reject { |u| reasons[u.id] }
      return nil if accounts.empty?

      rows = Link.where(active_token_id: token.id, active_user_id: user.id)
      signed_in = rows.usable.pluck(:dormant_user_id).to_set
      limit = DiscourseDualLogin.browser_limit

      {
        accounts:
          accounts.map do |account|
            {
              id: account.id,
              username: account.username,
              name: account.name,
              avatar_template: account.avatar_template,
              signed_in: signed_in.include?(account.id),
            }
          end,
        browser_limit: limit,
        browser_full: rows.usable.count + 1 >= limit,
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
      users = grants.flat_map { |g| [g.user, g.partner_user] }.compact.uniq
      reasons = Eligibility.reasons(users)

      # Which accounts each browser holds, in use or not.
      held = Hash.new { |hash, key| hash[key] = Set.new }
      Link
        .where.not(active_token_id: nil)
        .pluck(:active_token_id, :active_user_id, :dormant_user_id)
        .each { |token_id, active_id, dormant_id| held[token_id] << active_id << dormant_id }

      # A switch writes switched_at on the row it switched through, whose two
      # accounts are the link it crossed.
      last_switched = {}
      Link
        .where.not(switched_at: nil)
        .group(:active_user_id, :dormant_user_id)
        .maximum(:switched_at)
        .each do |(a, b), at|
          key = [a, b].sort
          last_switched[key] = [last_switched[key], at].compact.max
        end

      {
        enabled: DiscourseDualLogin.enabled?,
        local_logins: DiscourseDualLogin.local_logins?,
        max_accounts: SiteSetting.dual_login_max_accounts,
        grants:
          grants.map do |grant|
            pair = [grant.user, grant.partner_user]
            ids = [grant.user_id, grant.partner_user_id]
            {
              id: grant.id,
              users: pair.map { |u| admin_user(u, reasons[u.id]) },
              granted_by:
                grant.granted_by &&
                  { id: grant.granted_by.id, username: grant.granted_by.username },
              created_at: grant.created_at,
              browsers: held.count { |_token, accounts| ids.all? { |id| accounts.include?(id) } },
              last_switched_at: last_switched[ids.sort],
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
