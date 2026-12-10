# frozen_string_literal: true

require "rails_helper"

# Only the signed-in owner, in a browser session, and admins ever learn who
# is paired with whom.
RSpec.describe "Dual login privacy" do
  fab!(:admin)
  fab!(:moderator)
  fab!(:alice) { dual_login_user(:alice) }
  fab!(:bob) { dual_login_user(:bob) }
  fab!(:carol) { dual_login_user(:carol) }

  before do
    enable_dual_login!
    pair!(alice, bob)
  end

  def dual_field
    get "/session/current.json"
    response.parsed_body.dig("current_user", "jtech_dual_login")
  end

  it "shows the owner the partner, linked only in the linked browser" do
    sign_in(alice)
    expect(dual_field).to include("partner" => include("id" => bob.id), "linked" => false)

    link_to(DualLoginSpecHelpers::DUAL_LOGIN_PASSWORDS[:bob])
    expect(dual_field).to include("partner" => include("id" => alice.id), "linked" => true)

    UserAuthToken.where(id: DiscourseDualLogin::Link.sole.dormant_token_id).update_all(
      rotated_at: (SiteSetting.maximum_session_age + 1).hours.ago,
    )
    expect(dual_field["linked"]).to eq(false)
  end

  it "shows nothing to a user without a pair, with the module off, or while impersonated" do
    sign_in(carol)
    expect(dual_field).to be_nil

    sign_in(alice)
    SiteSetting.dual_login_enabled = false
    expect(dual_field).to be_nil
    SiteSetting.dual_login_enabled = true

    sign_in(admin)
    post "/admin/impersonate.json", params: { username_or_email: alice.username }
    expect(dual_field).to be_nil
  end

  it "shows nothing to API and user API keys" do
    api_key = Fabricate(:api_key, user: alice)
    get "/session/current.json",
        headers: {
          "Api-Key" => api_key.key,
          "Api-Username" => alice.username,
        }
    expect(response.parsed_body.dig("current_user", "jtech_dual_login")).to be_nil

    sign_in(alice)
    get "/session/current.json",
        headers: {
          "Api-Key" => api_key.key,
          "Api-Username" => alice.username,
        }
    expect(response.parsed_body.dig("current_user", "jtech_dual_login")).to be_nil

    user_api_key = Fabricate(:readonly_user_api_key, user: alice)
    get "/session/current.json", headers: { "User-Api-Key" => user_api_key.key }
    expect(response.parsed_body.dig("current_user", "jtech_dual_login")).to be_nil
  end

  it "never mentions the partner in public user data" do
    [carol, moderator, nil].each do |viewer|
      viewer ? sign_in(viewer) : delete("/session/#{carol.username}.json")
      ["/u/#{alice.username}.json", "/u/#{alice.username}/card.json"].each do |path|
        get path
        expect(response.body).not_to include("jtech_dual_login")
        expect(response.body).not_to include(bob.username)
      end
    end
  end

  it "shows the partner on the admin user page to admins only" do
    sign_in(admin)
    get "/admin/users/#{alice.id}.json"
    expect(response.parsed_body.dig("jtech_dual_login_partner", "id")).to eq(bob.id)

    sign_in(moderator)
    get "/admin/users/#{alice.id}.json"
    expect(response.parsed_body).not_to have_key("jtech_dual_login_partner")
  end

  it "answers a user without a pair exactly as a disabled module" do
    sign_in(carol)
    post "/jtech-dual-login/switch.json", params: { user_id: alice.id }
    no_pair = [response.status, response.body]

    SiteSetting.dual_login_enabled = false
    sign_in(alice)
    post "/jtech-dual-login/switch.json", params: { user_id: bob.id }
    expect([response.status, response.body]).to eq(no_pair)
  end

  it "publishes nothing and sends no email when linking" do
    sign_in(alice)
    messages =
      MessageBus.track_publish { link_to(DualLoginSpecHelpers::DUAL_LOGIN_PASSWORDS[:bob]) }
    expect(messages.map(&:channel).grep(%r{/logout})).to be_empty
    expect(Jobs::UserEmail.jobs.size).to eq(0)
    expect(Jobs::SuspiciousLogin.jobs.size).to eq(0)
  end
end
