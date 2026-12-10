# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseDualLogin::AccountsController do
  fab!(:alice) { dual_login_user(:alice) }
  fab!(:bob) { dual_login_user(:bob) }
  fab!(:carol) { dual_login_user(:carol) }
  fab!(:admin)

  let(:bob_password) { DualLoginSpecHelpers::DUAL_LOGIN_PASSWORDS[:bob] }

  before do
    enable_dual_login!
    pair!(alice, bob)
  end

  # After this the browser is Bob, with Alice dormant.
  def linked_browser
    sign_in_and_link(alice, bob, bob_password)
    DiscourseDualLogin::Link.sole
  end

  describe "#switch" do
    it "switches back and forth with brand-new tokens each time" do
      link = linked_browser
      seen_cookies = [cookies[:_t]]
      seen_tokens = [link.active_token_id, link.dormant_token_id]

      switch_to(alice.id)
      expect(response.status).to eq(200)
      expect(current_user_id).to eq(alice.id)
      seen_cookies << cookies[:_t]

      switch_to(bob.id)
      expect(response.status).to eq(200)
      expect(current_user_id).to eq(bob.id)

      link.reload
      expect(seen_tokens).not_to include(link.active_token_id)
      expect(seen_tokens).not_to include(link.dormant_token_id)
      expect(UserAuthToken.where(id: seen_tokens).count).to eq(0)
      expect(UserAuthToken.where(user_id: alice.id).count).to eq(1)
      expect(UserAuthToken.where(user_id: bob.id).count).to eq(1)

      seen_cookies.each do |old|
        cookies[:_t] = old
        expect(current_user_id).to be_nil
      end

      expect(dual_login_log("jtech_dual_login_switch").count).to eq(2)
      log = dual_login_log("jtech_dual_login_switch").order(:id).first
      expect([log.acting_user_id, log.target_user_id]).to eq([bob.id, alice.id])
      expect(log.admin_only).to eq(true)
      expect(log.ip_address).to be_present
    end

    it "has no lifetime of its own: an old link switches while both sessions are live" do
      link = linked_browser
      link.update_columns(linked_at: 1.year.ago)

      switch_to(alice.id)
      expect(response.status).to eq(200)
      expect(current_user_id).to eq(alice.id)
    end

    it "treats a late request with the outgoing cookie as signed out, without deleting the new one" do
      linked_browser
      outgoing = cookies[:_t]
      switch_to(alice.id)
      incoming = cookies[:_t]

      cookies[:_t] = outgoing
      get "/session/current.json"
      expect(response.status).to eq(404)
      expect(response.headers["Set-Cookie"].to_s).not_to include("_t=;")
      cookies[:_t] = incoming
      expect(current_user_id).to eq(alice.id)
    end

    it "refuses a replayed pre-switch cookie" do
      linked_browser
      outgoing = cookies[:_t]
      switch_to(alice.id)
      tokens = UserAuthToken.pluck(:id).sort

      cookies[:_t] = outgoing
      switch_to(alice.id)
      expect(response.status).to eq(403)
      expect(UserAuthToken.pluck(:id).sort).to eq(tokens)
    end

    it "gives 409 for an account not linked to the one in use, and leaves it alone" do
      linked_browser
      switch_to(carol.id)
      expect(response.status).to eq(409)
      expect(UserAuthToken.where(user_id: carol.id).count).to eq(0)
      expect(current_user_id).to eq(bob.id)
    end

    it "gives 404 to another browser of the same account" do
      linked_browser
      sign_in(bob)
      switch_to(alice.id)
      expect(response.status).to eq(404)
      expect(current_user_id).to eq(bob.id)
    end

    it "refuses from a blocked IP" do
      linked_browser
      ScreenedIpAddress.create!(
        ip_address: "127.0.0.1",
        action_type: ScreenedIpAddress.actions[:block],
      )
      switch_to(alice.id)
      expect(response.status).to eq(422)
      expect(current_user_id).to eq(bob.id)
    end

    it "refuses when the other account's dormant token went in core's session cap" do
      link = linked_browser
      DiscourseDualLogin::Link.where(id: link.id).update_all(updated_at: Time.zone.now)
      UserAuthToken.where(id: link.dormant_token_id).update_all(rotated_at: 1.hour.ago)
      UserAuthToken::MAX_SESSION_COUNT.times { UserAuthToken.generate!(user_id: alice.id) }

      switch_to(alice.id)

      expect(response.status).to eq(404)
      expect(current_user_id).to eq(bob.id)
    end

    {
      "the link is revoked" => ->(a, b) { DiscourseDualLogin::Grant.delete_pair!(a.id, b.id) },
      "the module is off" => ->(_a, _b) { SiteSetting.dual_login_enabled = false },
      "local logins are off" => ->(_a, _b) { SiteSetting.enable_local_logins = false },
      "the other account is suspended" => ->(a, _b) do
        a.update!(suspended_till: 1.year.from_now, suspended_at: Time.zone.now)
      end,
      "the other account is silenced" => ->(a, _b) { a.update!(silenced_till: 1.year.from_now) },
      "the other account is made a moderator" => ->(a, _b) { a.update!(moderator: true) },
      "the other account is deactivated" => ->(a, _b) { a.update!(active: false) },
      "the current account is silenced" => ->(_a, b) { b.update!(silenced_till: 1.year.from_now) },
      "the dormant token is past maximum_session_age" => ->(a, _b) do
        UserAuthToken.where(user_id: a.id).update_all(
          rotated_at: (SiteSetting.maximum_session_age + 1).hours.ago,
        )
      end,
    }.each do |what, change|
      it "refuses straight after #{what}, with no sweep" do
        linked_browser
        change.call(alice, bob)
        switch_to(alice.id)
        expect(response.status).not_to eq(200)
        expect(current_user_id).to eq(bob.id).or be_nil
        expect(UserAuthToken.where(user_id: alice.id).count).to be <= 1
      end
    end

    it "refuses straight after jtech_enabled is turned off" do
      linked_browser
      SiteSetting.jtech_enabled = false
      switch_to(alice.id)
      expect(response.status).to eq(404)
    end

    it "refuses after the other account is anonymized" do
      linked_browser
      UserAnonymizer.make_anonymous(alice, admin)
      switch_to(alice.id)
      expect(response.status).not_to eq(200)
      expect(DiscourseDualLogin::Grant.count).to eq(0)
    end

    it "ends the link when the other account changes its password or logs out everywhere" do
      linked_browser
      alice.reload.update!(password: "A-whole-new-password-77!")
      expect(DiscourseDualLogin::Link.count).to eq(0)
      switch_to(alice.id)
      expect(response.status).to eq(404)
      expect(current_user_id).to eq(bob.id)

      sign_in(alice)
      link_to(bob, bob_password)
      expect(response.status).to eq(200)
      # Now Bob is in use and Alice dormant: Alice logging out everywhere
      # ends the link, and Bob stays signed in alone.
      alice.reload.revoke_family_sessions!
      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(current_user_id).to eq(bob.id)
      switch_to(alice.id)
      expect(response.status).to eq(404)
    end

    it "leaves nothing that reaches the other account when the browser logs out" do
      link = linked_browser
      delete "/session/#{bob.username}.json"
      expect(link.reload.active_token_id).to be_nil
      switch_to(alice.id)
      expect(response.status).to eq(403)

      Jobs::DualLoginSweep.new.execute({})
      expect(UserAuthToken.exists?(link.dormant_token_id)).to eq(false)
    end

    it "refuses an admin impersonating a linked account" do
      sign_in(admin)
      post "/admin/impersonate.json", params: { username_or_email: bob.username }
      switch_to(alice.id)
      expect(response.status).to eq(403).or eq(404)
      expect(UserAuthToken.where(user_id: alice.id).count).to eq(0)
    end

    it "refuses API keys, even with the linked browser's cookie" do
      linked_browser
      api_key = Fabricate(:api_key, user: bob)
      post "/jtech-dual-login/switch.json",
           params: {
             user_id: alice.id,
           },
           headers: {
             "Api-Key" => api_key.key,
             "Api-Username" => bob.username,
           }
      expect(response.status).to eq(403)
      expect(current_user_id).to eq(bob.id)
    end

    it "refuses a user API key" do
      user_api_key = Fabricate(:readonly_user_api_key, user: bob)
      post "/jtech-dual-login/switch.json",
           params: {
             user_id: alice.id,
           },
           headers: {
             "User-Api-Key" => user_api_key.key,
           }
      expect(response.status).to eq(403)
    end

    it "refuses an anonymous-mode session of a linked account" do
      SiteSetting.allow_anonymous_mode = true
      SiteSetting.anonymous_posting_allowed_groups = Group::AUTO_GROUPS[:trust_level_0].to_s
      bob.update!(trust_level: TrustLevel[1])
      Group.refresh_automatic_groups!
      linked_browser
      post "/u/toggle-anon.json"
      expect(response.status).to eq(200)
      tokens = UserAuthToken.pluck(:id).sort

      switch_to(alice.id)
      expect(response.status).not_to eq(200)
      expect(UserAuthToken.pluck(:id).sort).to eq(tokens)
    end

    it "doesn't carry the outgoing account's fresh login over" do
      linked_browser
      switch_to(alice.id)
      expect(server_session[Auth::SessionConfirmation::FRESH_LOGIN_SESSION_KEY]).to be_nil
    end

    it "deletes the outgoing token's push subscriptions" do
      link = linked_browser
      PushSubscription.create!(
        user_id: bob.id,
        user_auth_token_id: link.active_token_id,
        data: { endpoint: "https://push.example/1", keys: { p256dh: "x", auth: "y" } }.to_json,
      )
      switch_to(alice.id)
      expect(PushSubscription.where(user_auth_token_id: link.active_token_id).count).to eq(0)
    end

    it "publishes nothing on MessageBus and sends no email" do
      linked_browser
      messages = MessageBus.track_publish { switch_to(alice.id) }
      expect(messages.map(&:channel)).not_to include("/logout/#{bob.id}", "/logout/#{alice.id}")
      expect(Jobs::UserEmail.jobs.size).to eq(0)
      expect(Jobs::SuspiciousLogin.jobs.size).to eq(0)
    end

    it "is rate limited" do
      RateLimiter.enable
      linked_browser
      stub_const(described_class, "SWITCH_PER_PAIR_PER_MINUTE", 1) do
        switch_to(alice.id)
        expect(response.status).to eq(200)
        switch_to(bob.id)
        expect(response.status).to eq(429)
      end
    ensure
      RateLimiter.disable
    end

    it "works on an archived site" do
      linked_browser
      SiteSetting.site_archived = true
      switch_to(alice.id)
      expect(response.status).to eq(200)
    end
  end

  describe "#unlink" do
    def unlink(user_id)
      delete "/jtech-dual-login/link.json", params: { user_id: user_id }
    end

    it "signs the browser out of the other account and keeps this one" do
      link = linked_browser
      unlink(alice.id)
      expect(response.status).to eq(200)
      expect(UserAuthToken.exists?(link.dormant_token_id)).to eq(false)
      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(current_user_id).to eq(bob.id)
      expect(dual_login_log("jtech_dual_login_unlink").count).to eq(1)
    end

    it "gives 404 when not linked and 409 for the wrong account" do
      sign_in(bob)
      unlink(alice.id)
      expect(response.status).to eq(404)

      linked_browser
      unlink(carol.id)
      expect(response.status).to eq(409)
      expect(DiscourseDualLogin::Link.count).to eq(1)
    end

    it "works with the module switch off" do
      linked_browser
      SiteSetting.dual_login_enabled = false
      unlink(alice.id)
      expect(response.status).to eq(200)
      expect(DiscourseDualLogin::Link.count).to eq(0)
    end

    it "refuses an API key" do
      linked_browser
      api_key = Fabricate(:api_key, user: bob)
      delete "/jtech-dual-login/link.json",
             params: {
               user_id: alice.id,
             },
             headers: {
               "Api-Key" => api_key.key,
               "Api-Username" => bob.username,
             }
      expect(response.status).to eq(403)
      expect(DiscourseDualLogin::Link.count).to eq(1)
    end
  end
end
