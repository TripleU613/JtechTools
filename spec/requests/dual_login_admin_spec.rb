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

  it "lets an admin link, list and unlink, and logs both for admins only" do
    sign_in(admin)
    create_pair(alice, bob)
    expect(response.status).to eq(200)
    expect(DiscourseDualLogin::Grant.linked_ids(alice.id)).to eq([bob.id])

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

  it "refuses ineligible accounts, the same account twice and the same link twice" do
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
    expect(response.status).to eq(200)
    create_pair(bob, alice)
    expect(response.status).to eq(422)
    expect(response.parsed_body.dig("extras", "reason")).to eq("already_linked_accounts")
  end

  it "links an account to several others, up to dual_login_max_accounts" do
    SiteSetting.dual_login_max_accounts = 2
    sign_in(admin)
    create_pair(alice, bob)
    create_pair(carol, bob)
    expect(response.status).to eq(200)
    expect(DiscourseDualLogin::Grant.linked_ids(bob.id)).to contain_exactly(alice.id, carol.id)
    expect(response.parsed_body["max_accounts"]).to eq(2)
    expect(response.parsed_body["grants"].size).to eq(2)

    dave = dual_login_user(:dave)
    create_pair(dave, bob)
    expect(response.status).to eq(422)
    expect(response.parsed_body.dig("extras", "reason")).to eq("too_many_links")
    expect(response.parsed_body["errors"].first).to include(bob.username)
    expect(DiscourseDualLogin::Grant.linked_ids(dave.id)).to be_empty
  end

  it "counts, per link, the browsers holding both of its accounts" do
    pair!(alice, bob)
    pair!(alice, carol)
    sign_in_and_link(alice, bob, DualLoginSpecHelpers::DUAL_LOGIN_PASSWORDS[:bob])
    switch_to(alice.id)

    sign_in(admin)
    get "/jtech-dual-login/admin.json"
    rows =
      response.parsed_body["grants"].to_h do |grant|
        [grant["users"].map { |u| u["id"] }.sort, grant]
      end
    with_bob = rows[[alice.id, bob.id].sort]
    with_carol = rows[[alice.id, carol.id].sort]
    expect(with_bob["browsers"]).to eq(1)
    expect(with_bob["last_switched_at"]).to be_present
    expect(with_carol["browsers"]).to eq(0)
    expect(with_carol["last_switched_at"]).to be_nil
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

  it "ends every browser link of the pair on unlink and leaves the sessions in use" do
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

  it "ends every link of an account that is anonymized, and no one else's" do
    pair!(alice, bob)
    pair!(alice, carol)
    pair!(carol, dual_login_user(:dave))
    UserAnonymizer.make_anonymous(alice, admin)
    expect(DiscourseDualLogin::Grant.where(user_id: alice.id).count).to eq(0)
    expect(DiscourseDualLogin::Grant.where(partner_user_id: alice.id).count).to eq(0)
    expect(DiscourseDualLogin::Grant.count).to eq(2)
    expect(dual_login_log("jtech_dual_login_end").last.details).to include("anonymized")
  end

  it "lists links with a fixed number of queries" do
    sign_in(admin)
    pair!(alice, bob)
    get "/jtech-dual-login/admin.json"
    one = track_sql_queries { get "/jtech-dual-login/admin.json" }.size

    4.times { |i| pair!(Fabricate(:user).tap(&:activate), Fabricate(:user).tap(&:activate)) }
    many = track_sql_queries { get "/jtech-dual-login/admin.json" }.size
    expect(many).to eq(one)
  end
end
