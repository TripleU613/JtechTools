# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseDualLogin::AdminController do
  fab!(:admin)
  fab!(:moderator)
  fab!(:alice) { dual_login_user(:alice) }
  fab!(:bob) { dual_login_user(:bob) }
  fab!(:carol) { dual_login_user(:carol) }

  before { enable_dual_login! }

  def create_pair(a, b)
    post "/jtech-dual-login/admin/grants.json", params: { usernames: [a.username, b.username] }
  end

  it "lets an admin pair, list and unpair, and logs both for admins only" do
    sign_in(admin)
    create_pair(alice, bob)
    expect(response.status).to eq(200)
    expect(DiscourseDualLogin::Grant.partner_id(alice.id)).to eq(bob.id)

    get "/jtech-dual-login/admin.json"
    grant = response.parsed_body["grants"].sole
    expect(grant["users"].map { |u| u["username"] }).to contain_exactly(
      alice.username,
      bob.username,
    )
    expect(grant.dig("granted_by", "id")).to eq(admin.id)

    delete "/jtech-dual-login/admin/grants/#{grant["id"]}.json"
    expect(response.status).to eq(200)
    expect(DiscourseDualLogin::Grant.count).to eq(0)

    logs = dual_login_log("jtech_dual_login_grant") + dual_login_log("jtech_dual_login_revoke")
    expect(logs.size).to eq(2)
    expect(logs.map(&:admin_only)).to all(eq(true))

    sign_in(moderator)
    get "/admin/logs/staff_action_logs.json"
    expect(response.body).not_to include("jtech_dual_login")
  end

  it "gives 404 to moderators, members and visitors on every route" do
    pair!(alice, bob)
    id = DiscourseDualLogin::Grant.first.id
    [moderator, carol, nil].each do |user|
      user ? sign_in(user) : delete("/session/#{admin.username}.json")
      get "/jtech-dual-login/admin.json"
      expect(response.status).to eq(404)
      create_pair(carol, admin)
      expect(response.status).to eq(404)
      delete "/jtech-dual-login/admin/grants/#{id}.json"
      expect(response.status).to eq(404)
    end
    expect(DiscourseDualLogin::Grant.count).to eq(2)
  end

  it "refuses ineligible accounts, the same account twice and an account already paired" do
    sign_in(admin)
    create_pair(alice, moderator)
    expect(response.status).to eq(422)
    expect(response.parsed_body["errors"].first).to include(I18n.t("dual_login.reasons.staff"))

    create_pair(alice, alice)
    expect(response.status).to eq(422)

    bob.update!(silenced_till: 1.year.from_now)
    create_pair(alice, bob)
    expect(response.status).to eq(422)

    bob.update!(silenced_till: nil)
    create_pair(alice, bob)
    create_pair(carol, bob)
    expect(response.status).to eq(422)
    expect(response.parsed_body.dig("extras", "reason")).to eq("already_paired")
  end

  it "does not pair while the module is off, but still lists and unpairs" do
    pair!(alice, bob)
    SiteSetting.dual_login_enabled = false
    sign_in(admin)
    create_pair(carol, dual_login_user(:alice).tap { |u| u.update!(username: "alice2") })
    expect(response.status).to eq(422)
    get "/jtech-dual-login/admin.json"
    expect(response.status).to eq(200)
    delete "/jtech-dual-login/admin/grants/#{DiscourseDualLogin::Grant.first.id}.json"
    expect(DiscourseDualLogin::Grant.count).to eq(0)
  end

  it "ends every browser link of the pair on unpair and leaves the sessions in use" do
    pair!(alice, bob)
    sign_in_and_link(alice, bob, DualLoginSpecHelpers::DUAL_LOGIN_PASSWORDS[:bob])
    bob_cookie = cookies[:_t]
    link = DiscourseDualLogin::Link.sole

    sign_in(admin)
    delete "/jtech-dual-login/admin/grants/#{DiscourseDualLogin::Grant.first.id}.json"
    expect(UserAuthToken.exists?(link.dormant_token_id)).to eq(false)
    expect(DiscourseDualLogin::Link.count).to eq(0)

    cookies[:_t] = bob_cookie
    expect(current_user_id).to eq(bob.id)
  end

  it "ends the pair when an account is anonymized" do
    pair!(alice, bob)
    UserAnonymizer.make_anonymous(bob, admin)
    expect(DiscourseDualLogin::Grant.count).to eq(0)
    expect(dual_login_log("jtech_dual_login_end").last.details).to include("anonymized")
  end

  it "lists pairs with a fixed number of queries" do
    sign_in(admin)
    pair!(alice, bob)
    get "/jtech-dual-login/admin.json"
    one = track_sql_queries { get "/jtech-dual-login/admin.json" }.size

    4.times { |i| pair!(Fabricate(:user).tap(&:activate), Fabricate(:user).tap(&:activate)) }
    many = track_sql_queries { get "/jtech-dual-login/admin.json" }.size
    expect(many).to eq(one)
  end
end
