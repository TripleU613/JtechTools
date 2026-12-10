# frozen_string_literal: true

# Jtech sub-plugin: Dual login — an admin links two accounts at a time, and
# someone who holds linked accounts stays signed in to them in one browser and
# switches between them. Links don't chain: A–B and A–C never let B reach C.
# Adding an account goes through core's own login (password, two-factor, rate
# limits); the browser keeps core's single session cookie. See
# docs/features/dual-login.md and lib/discourse_dual_login/exchange.rb.

register_asset "stylesheets/dual-login.scss"
register_svg_icon "right-left"

module ::DiscourseDualLogin
  def self.enabled?
    SiteSetting.jtech_enabled && SiteSetting.dual_login_enabled
  end

  # The same condition core's check_local_login_allowed applies to /session.
  def self.local_logins?
    SiteSetting.enable_local_logins && !SiteSetting.enable_discourse_connect
  end

  # The most accounts one browser holds: one account and everything it can be
  # linked to.
  def self.browser_limit
    SiteSetting.dual_login_max_accounts + 1
  end

  def self.linked_ids(user)
    user ? Grant.linked_ids(user.id) : []
  end

  def self.ensure_pair_usable!(a, b)
    raise Error.new(:disabled) unless enabled?
    raise Error.new(:local_logins_off) unless local_logins?
    raise Error.new(:no_grant) if a.nil? || b.nil? || !Grant.pair_exists?(a.id, b.id)

    reasons = Eligibility.reasons([a, b])
    [a, b].each do |user|
      if (reason = reasons[user.id])
        raise Error.new(:ineligible, username: user.username, reason: reason)
      end
    end
  end

  def self.end_all_later(reason)
    Jobs.enqueue(:dual_login_end_all, reason: reason, before: Time.zone.now.iso8601(6))
  end
end

require_relative "../lib/discourse_dual_login/error"
require_relative "../lib/discourse_dual_login/eligibility"
require_relative "../lib/discourse_dual_login/audit_log"
require_relative "../lib/discourse_dual_login/ender"
require_relative "../lib/discourse_dual_login/exchange"
require_relative "../lib/discourse_dual_login/presenter"

# Core runs this when jtech_enabled changes, including when it turns off; a
# plugin `on` hook would not run then. Ending links is always safe.
on_enabled_change do |_old_value, new_value|
  DiscourseDualLogin.end_all_later("disabled") unless new_value
end

after_initialize do
  add_to_serializer(
    :current_user,
    :jtech_dual_login,
    include_condition: -> do
      DiscourseDualLogin::Presenter.current_user_payload(object, scope.request).present?
    end,
  ) { DiscourseDualLogin::Presenter.current_user_payload(object, scope.request) }

  # Moderators open the admin user page too, so admins only.
  add_to_serializer(
    :admin_detailed_user,
    :jtech_dual_login_accounts,
    include_condition: -> { scope.is_admin? && DiscourseDualLogin.enabled? },
  ) do
    ids = DiscourseDualLogin.linked_ids(object)
    User
      .where(id: ids)
      .order(:username_lower)
      .map do |user|
        { id: user.id, username: user.username, avatar_template: user.avatar_template }
      end
  end

  # The plugin is still on when its own switch changes, so a gated hook runs.
  on(:site_setting_changed) do |name, _old_value, new_value|
    DiscourseDualLogin.end_all_later("disabled") if name.to_sym == :dual_login_enabled && !new_value
  end

  on(:user_anonymized) do |payload|
    user = payload.is_a?(Hash) ? payload[:user] : payload
    DiscourseDualLogin::Ender.end_all_for!(user.id, reason: "anonymized") if user.is_a?(User)
  end
end
