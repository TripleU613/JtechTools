# frozen_string_literal: true

require "rails_helper"
require "rotp"

RSpec.describe DiscourseDualLogin::LinkController do
  fab!(:alice) { dual_login_user(:alice) }
  fab!(:bob) { dual_login_user(:bob) }
  fab!(:carol) { dual_login_user(:carol) }
  fab!(:admin)

  let(:bob_password) { DualLoginSpecHelpers::DUAL_LOGIN_PASSWORDS[:bob] }
  let(:carol_password) { DualLoginSpecHelpers::DUAL_LOGIN_PASSWORDS[:carol] }

  before do
    enable_dual_login!
    pair!(alice, bob)
  end

  it "adds the partner after its full login, keeping the first account as the other half" do
    sign_in(alice)
    alice_cookie = cookies[:_t]
    alice_token = UserAuthToken.find_by(user_id: alice.id)

    link_to(bob_password)

    expect(response.status).to eq(200)
    expect(current_user_id).to eq(bob.id)

    link = DiscourseDualLogin::Link.sole
    expect(link.active_user_id).to eq(bob.id)
    expect(link.dormant_user_id).to eq(alice.id)
    expect(UserAuthToken.find(link.active_token_id).user_id).to eq(bob.id)
    dormant = UserAuthToken.find(link.dormant_token_id)
    expect(dormant.user_id).to eq(alice.id)
    expect(UserAuthToken.exists?(alice_token.id)).to eq(false)

    log = dual_login_log("jtech_dual_login_link").sole
    expect([log.acting_user_id, log.target_user_id]).to eq([alice.id, bob.id])
    expect(log.admin_only).to eq(true)

    # The old cookie no longer signs anything in.
    cookies[:_t] = alice_cookie
    expect(current_user_id).to be_nil
  end

  it "doesn't link with a wrong password, and logs the failure" do
    sign_in(alice)
    link_to("wrong-password-entirely")

    expect(response.parsed_body["error"]).to eq(
      I18n.t("login.incorrect_username_email_or_password"),
    )
    expect(DiscourseDualLogin::Link.count).to eq(0)
    expect(current_user_id).to eq(alice.id)
    expect(dual_login_log("jtech_dual_login_link_failed").sole.details).to include("password")
  end

  it "never reaches an account other than the partner, whatever login is sent" do
    sign_in(alice)
    [carol.username, carol.email, "@#{carol.username}", [carol.username]].each do |login|
      link_to(carol_password, login: login)
      expect(response.parsed_body["error"]).to eq(
        I18n.t("login.incorrect_username_email_or_password"),
      )
    end

    expect(UserAuthToken.where(user_id: carol.id).count).to eq(0)
    expect(DiscourseDualLogin::Link.count).to eq(0)
    expect(current_user_id).to eq(alice.id)
  end

  it "forces the partner's name before any of core's callbacks run" do
    filters =
      described_class._process_action_callbacks.select { |c| c.kind == :before }.map(&:filter)
    first = filters.index(:dual_login_force_partner)
    %i[check_local_login_allowed rate_limit_login verify_authenticity_token].each do |core|
      expect(first).to be < filters.index(core), core.to_s
    end
  end

  it "never signs in another account that core resolved in a rename race" do
    sign_in(alice)
    User.stubs(:find_by_username_or_email).returns(carol)
    link_to(carol_password)
    User.unstub(:find_by_username_or_email)

    expect(response.parsed_body["error"]).to eq(
      I18n.t("login.incorrect_username_email_or_password"),
    )
    expect(UserAuthToken.where(user_id: carol.id).count).to eq(0)
    expect(DiscourseDualLogin::Link.count).to eq(0)
  end

  it "leaves the partner's session untrusted, so its sensitive changes still ask for its password" do
    sign_in_and_link(alice, bob, bob_password)
    expect(server_session[Auth::SessionConfirmation::FRESH_LOGIN_SESSION_KEY]).to be_nil
  end

  describe "two-factor on the partner" do
    fab!(:totp) { Fabricate(:user_second_factor_totp, user: bob) }
    fab!(:backup) { Fabricate(:user_second_factor_backup, user: bob) }

    it "asks for the second factor, and the password alone links nothing" do
      sign_in(alice)
      link_to(bob_password)
      expect(response.parsed_body["totp_enabled"]).to eq(true)
      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(current_user_id).to eq(alice.id)
    end

    it "refuses a wrong code and logs it" do
      sign_in(alice)
      link_to(
        bob_password,
        second_factor_token: "000000",
        second_factor_method: UserSecondFactor.methods[:totp],
      )
      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(dual_login_log("jtech_dual_login_link_failed").last.details).to include(
        "second_factor",
      )
    end

    it "links with the right code" do
      sign_in(alice)
      link_to(
        bob_password,
        second_factor_token: ROTP::TOTP.new(totp.data).now,
        second_factor_method: UserSecondFactor.methods[:totp],
      )
      expect(response.status).to eq(200)
      expect(response.parsed_body["success"]).to eq("OK")
      expect(current_user_id).to eq(bob.id)
    end

    it "links with a backup code" do
      sign_in(alice)
      link_to(
        bob_password,
        second_factor_token: "iAmValidBackupCode",
        second_factor_method: UserSecondFactor.methods[:backup_codes],
      )
      expect(response.parsed_body["success"]).to eq("OK")
      expect(current_user_id).to eq(bob.id)
    end
  end

  describe "a security key on the partner" do
    fab!(:key) do
      Fabricate(
        :user_security_key,
        user: bob,
        credential_id: valid_security_key_data[:credential_id],
        public_key: valid_security_key_data[:public_key],
      )
    end

    before do
      DiscourseWebauthn.stubs(:origin).returns("http://localhost:3000")
      sign_in(alice)
      link_to(bob_password)
      server_session[
        DiscourseWebauthn.session_challenge_key(bob)
      ] = valid_security_key_challenge_data[:challenge]
    end

    it "links with a valid assertion" do
      link_to(
        bob_password,
        second_factor_token: valid_security_key_auth_post_data,
        second_factor_method: UserSecondFactor.methods[:security_key],
      )
      expect(response.parsed_body["success"]).to eq("OK")
      expect(current_user_id).to eq(bob.id)
    end

    it "links nothing without one" do
      link_to(bob_password, second_factor_method: UserSecondFactor.methods[:security_key])
      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(current_user_id).to eq(alice.id)
    end
  end

  describe "who can't link" do
    it "gives 404 to a user without a pair, and when the module is off" do
      sign_in(carol)
      link_to(bob_password)
      expect(response.status).to eq(404)
      body = response.body

      SiteSetting.dual_login_enabled = false
      sign_in(alice)
      link_to(bob_password)
      expect(response.status).to eq(404)
      expect(response.body).to eq(body)
    end

    it "refuses a visitor" do
      link_to(bob_password)
      expect(response.status).to eq(403)
    end

    %i[suspended silenced inactive staff].each do |kind|
      it "names no reason when the partner is #{kind}" do
        case kind
        when :suspended
          bob.update!(suspended_till: 1.year.from_now, suspended_at: Time.zone.now)
        when :silenced
          bob.update!(silenced_till: 1.year.from_now)
        when :inactive
          bob.update!(active: false)
        when :staff
          bob.update!(moderator: true)
        end
        sign_in(alice)
        link_to(bob_password)
        expect(response.status).to eq(422)
        expect(response.parsed_body["errors"]).to eq(
          [I18n.t("dual_login.errors.partner_unavailable")],
        )
        expect(DiscourseDualLogin::Link.count).to eq(0)
      end
    end

    it "tells the caller its own reason" do
      alice.update!(silenced_till: 1.year.from_now)
      sign_in(alice)
      link_to(bob_password)
      expect(response.status).to eq(422)
      expect(response.parsed_body["errors"].first).to include(I18n.t("dual_login.reasons.silenced"))
    end

    it "refuses an anonymous-mode session of a paired account" do
      SiteSetting.allow_anonymous_mode = true
      SiteSetting.anonymous_posting_allowed_groups = Group::AUTO_GROUPS[:trust_level_0].to_s
      alice.update!(trust_level: TrustLevel[1])
      Group.refresh_automatic_groups!
      sign_in_and_switch_to_anonymous_mode(alice)
      link_to(bob_password)
      expect(response.status).to eq(403)
      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(UserAuthToken.where(user_id: bob.id).count).to eq(0)
    end

    it "refuses an admin impersonating a paired account" do
      sign_in(admin)
      post "/admin/impersonate.json", params: { username_or_email: alice.username }
      expect(current_user_id).to eq(alice.id)
      link_to(bob_password)
      expect(response.status).to eq(403)
      expect(UserAuthToken.where(user_id: bob.id).count).to eq(0)
    end

    it "refuses an API key, even with a valid cookie on the same request" do
      api_key = Fabricate(:api_key, user: alice)
      sign_in(alice)
      post "/jtech-dual-login/link.json",
           params: {
             password: bob_password,
           },
           headers: {
             "Api-Key" => api_key.key,
             "Api-Username" => alice.username,
           }
      expect(response.status).to eq(403)
      expect(UserAuthToken.where(user_id: bob.id).count).to eq(0)
    end

    it "refuses a user API key" do
      user_api_key = Fabricate(:readonly_user_api_key, user: alice)
      post "/jtech-dual-login/link.json",
           params: {
             password: bob_password,
           },
           headers: {
             "User-Api-Key" => user_api_key.key,
           }
      expect(response.status).to eq(403)
      expect(UserAuthToken.where(user_id: bob.id).count).to eq(0)
    end

    it "refuses the shared-session header" do
      sign_in(alice)
      get "/session/hp.json"
      key = SecureRandom.hex
      post "/jtech-dual-login/link.json",
           params: {
             password: bob_password,
           },
           headers: {
             "X-Shared-Session-Key" => key,
           }
      expect(response.status).to eq(403)
      expect(UserAuthToken.where(user_id: bob.id).count).to eq(0)
    end

    it "refuses with DiscourseConnect on" do
      SiteSetting.discourse_connect_url = "https://example.com/sso"
      SiteSetting.discourse_connect_secret = "a" * 20
      SiteSetting.enable_discourse_connect = true
      sign_in(alice)
      link_to(bob_password)
      expect(response.status).to eq(403)
      expect(DiscourseDualLogin::Link.count).to eq(0)
    end

    it "refuses a browser that is already linked" do
      sign_in_and_link(alice, bob, bob_password)
      link_to(DualLoginSpecHelpers::DUAL_LOGIN_PASSWORDS[:alice])
      expect(response.status).to eq(422)
      expect(response.parsed_body.dig("extras", "reason")).to eq("already_linked")
    end

    it "keeps the partner's email and activation state out of the answer for an unconfirmed partner" do
      sign_in(alice)
      DiscourseDualLogin::Eligibility.stubs(:reason).returns(nil)
      User.any_instance.stubs(:email_confirmed?).returns(false)
      link_to(bob_password)
      expect(response.parsed_body["error"]).to eq(I18n.t("dual_login.errors.partner_unavailable"))
      expect(response.body).not_to include(bob.email)
      expect(session["activate_user"]).to be_nil
    end
  end

  it "re-links when this browser's other session has run out" do
    sign_in_and_link(alice, bob, bob_password)
    old = DiscourseDualLogin::Link.sole
    UserAuthToken.where(id: old.dormant_token_id).update_all(
      rotated_at: (SiteSetting.maximum_session_age + 1).hours.ago,
    )

    link_to(DualLoginSpecHelpers::DUAL_LOGIN_PASSWORDS[:alice])

    expect(response.status).to eq(200)
    expect(UserAuthToken.exists?(old.dormant_token_id)).to eq(false)
    expect(DiscourseDualLogin::Link.sole.id).not_to eq(old.id)
    expect(current_user_id).to eq(alice.id)
  end

  it "rolls everything back when the exchange fails after signing the partner in" do
    sign_in(alice)
    DiscourseDualLogin::Link.stubs(:create!).raises(
      DiscourseDualLogin::Error.new(:partner_unavailable),
    )

    link_to(bob_password)

    expect(response.status).to eq(422)
    expect(response.headers["Set-Cookie"].to_s).not_to include("_t=")
    expect(UserAuthToken.where(user_id: bob.id).count).to eq(0)
    DiscourseDualLogin::Link.unstub(:create!)
    expect(current_user_id).to eq(alice.id)
  end

  it "refuses a developer-email partner before signing it in" do
    Rails.configuration.stubs(:developer_emails).returns([bob.email])
    sign_in(alice)
    link_to(bob_password)
    expect(response.status).to eq(422)
    expect(bob.reload.admin).to eq(false)
    expect(UserAuthToken.where(user_id: bob.id).count).to eq(0)
  end

  it "rolls back if the partner became staff while signing in" do
    sign_in(alice)
    DiscourseDualLogin::Eligibility.stubs(:reasons).returns({})
    DiscourseDualLogin::Eligibility.stubs(:reason).returns(nil)
    Rails.configuration.stubs(:developer_emails).returns([bob.email])

    link_to(bob_password)

    expect(response.status).to eq(422)
    expect(bob.reload.admin).to eq(false)
    expect(UserAuthToken.where(user_id: bob.id).count).to eq(0)
    expect(response.headers["Set-Cookie"].to_s).not_to include("_t=")
  end

  describe "rate limits" do
    before { RateLimiter.enable }

    it "limits attempts per user" do
      sign_in(alice)
      SiteSetting.max_logins_per_ip_per_minute = 100
      SiteSetting.max_logins_per_ip_per_hour = 100
      10.times { link_to("wrong-password-entirely") }
      link_to("wrong-password-entirely")
      expect(response.status).to eq(429)
    end

    it "shares core's per-IP login budget" do
      sign_in(alice)
      SiteSetting.max_logins_per_ip_per_minute = 2
      2.times { post "/session.json", params: { login: carol.username, password: "x" * 10 } }
      link_to(bob_password)
      expect(response.status).to eq(429)
    end
  end

  it "requires a CSRF token" do
    sign_in(alice)
    ActionController::Base.allow_forgery_protection = true
    link_to(bob_password)
    expect(response.status).to eq(403)
    expect(DiscourseDualLogin::Link.count).to eq(0)
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  it "works on an archived site" do
    SiteSetting.site_archived = true
    sign_in_and_link(alice, bob, bob_password)
    expect(current_user_id).to eq(bob.id)
  end

  describe "guards" do
    it "relies on core names that still exist" do
      expect(SessionController.private_method_defined?(:login)).to eq(true)
      expect(SessionController.instance_method(:login).parameters).to include(
        %i[key second_factor_auth_result],
      )
      %i[authenticate_second_factor invalid_credentials not_activated].each do |name|
        expect(SessionController.private_method_defined?(name)).to eq(true), name.to_s
      end
      expect(Auth::DefaultCurrentUserProvider.private_method_defined?(:replaced_cookie_key)).to eq(
        true,
      )
      expect(ApplicationController.private_method_defined?(:with_authenticated_session)).to eq(true)
    end

    it "refuses log_on_user outside the exchange" do
      controller = described_class.new
      expect { controller.send(:log_on_user, bob) }.to raise_error(Discourse::InvalidAccess)
    end

    it "refuses to create a link from the switch controller" do
      controller = DiscourseDualLogin::AccountsController.new
      controller.instance_variable_set(:@dual_login_verified_user_id, bob.id)
      controller.stubs(:ensure_dual_login_browser_session!).returns(stub(id: 1))
      controller.stubs(:current_user).returns(alice)
      controller.stubs(:with_authenticated_session).yields(alice)
      controller.stubs(:request).returns(stub(remote_ip: "1.2.3.4"))
      expect { controller.send(:dual_login_link!, to_user_id: bob.id) }.to raise_error(
        Discourse::InvalidAccess,
      )
      expect(DiscourseDualLogin::Link.count).to eq(0)
    end
  end
end
