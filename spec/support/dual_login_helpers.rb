# frozen_string_literal: true

# Shared by the dual login specs: linked accounts, a browser signed in to one
# of them, and other accounts added through the real login.
module DualLoginSpecHelpers
  DUAL_LOGIN_PASSWORDS = {
    alice: "Alpha-horse-91-quiet!",
    bob: "Bravo-cable-72-yonder!",
    carol: "Charlie-delta-53-zebra!",
    dave: "Delta-river-64-copper!",
  }.freeze

  # Fabricated accounts start with an unconfirmed email, which core's own
  # login refuses too.
  def dual_login_user(key, **attrs)
    Fabricate(:user, password: DUAL_LOGIN_PASSWORDS.fetch(key), **attrs).tap(&:activate)
  end

  def dual_login_password(key)
    DUAL_LOGIN_PASSWORDS.fetch(key)
  end

  def enable_dual_login!
    SiteSetting.jtech_enabled = true
    SiteSetting.dual_login_enabled = true
  end

  # An admin's link between two accounts.
  def pair!(a, b, by: Discourse.system_user)
    User.transaction do
      User.where(id: [a.id, b.id].sort).order(:id).lock.pluck(:id)
      DiscourseDualLogin::Grant.create_pair!(a, b, by: by)
    end
  end

  # Adds `user` to this browser with its password.
  def link_to(user, password, extra = {})
    post "/jtech-dual-login/link.json",
         params: { user_id: user.id, password: password }.merge(extra)
  end

  def switch_to(user_id)
    post "/jtech-dual-login/switch.json", params: { user_id: user_id }
  end

  def current_user_id
    get "/session/current.json"
    response.status == 200 ? response.parsed_body.dig("current_user", "id") : nil
  end

  # Signs `a` in, then adds `b` with its password. The browser ends up as `b`.
  def sign_in_and_link(a, b, password)
    sign_in(a)
    link_to(b, password)
    expect(response.status).to eq(200), response.body
  end

  def dual_login_log(type)
    UserHistory.where(action: UserHistory.actions[:custom_staff], custom_type: type)
  end
end

RSpec.configure { |config| config.include DualLoginSpecHelpers }
