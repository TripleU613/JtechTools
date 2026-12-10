# frozen_string_literal: true

require "rails_helper"

# Links are between two accounts and don't chain: an account linked to two
# others never lets those two reach each other.
RSpec.describe "Dual login with several links" do
  fab!(:admin)

  before { enable_dual_login! }

  def payload_accounts
    get "/session/current.json"
    accounts = response.parsed_body.dig("current_user", "jtech_dual_login", "accounts") || []
    accounts.to_h { |account| [account["id"], account["signed_in"]] }
  end

  def revoke!(a, b)
    grant = DiscourseDualLogin::Grant.find_by(user_id: a.id, partner_user_id: b.id)
    saved = cookies[:_t]
    sign_in(admin)
    delete "/jtech-dual-login/admin/grants/#{grant.id}.json"
    expect(response.status).to eq(200)
    cookies[:_t] = saved
  end

  # I use Work and my Personal; a colleague uses the same Work and his own
  # Personal. Links: mine–Work and his–Work.
  describe "a work account shared by two people" do
    fab!(:mine) { dual_login_user(:alice) }
    fab!(:work) { dual_login_user(:bob) }
    fab!(:his) { dual_login_user(:carol) }

    let(:work_password) { dual_login_password(:bob) }
    let(:his_password) { dual_login_password(:carol) }

    before do
      pair!(mine, work)
      pair!(his, work)
    end

    it "lets each of us reach Work, and never the other's Personal" do
      sign_in_and_link(mine, work, work_password)
      my_browser = cookies[:_t]

      sign_in_and_link(his, work, work_password)
      his_browser = cookies[:_t]
      expect(current_user_id).to eq(work.id)

      # Back in my browser, as Work: his Personal is linked to Work but this
      # browser never signed in to it.
      cookies[:_t] = my_browser
      expect(current_user_id).to eq(work.id)
      switch_to(his.id)
      expect(response.status).to eq(404)
      expect(current_user_id).to eq(work.id)

      # Without his password there's no way in.
      link_to(his, "not-his-password-at-all")
      expect(response.parsed_body["error"]).to eq(
        I18n.t("login.incorrect_username_email_or_password"),
      )
      expect(current_user_id).to eq(work.id)

      # From my Personal, his isn't even linked: not with his password either.
      switch_to(mine.id)
      expect(response.status).to eq(200)
      switch_to(his.id)
      expect(response.status).to eq(409)
      link_to(his, his_password)
      expect(response.status).to eq(404)
      expect(current_user_id).to eq(mine.id)

      # His only session is the one in his own browser.
      expect(UserAuthToken.where(user_id: his.id).count).to eq(1)
      my_rows = DiscourseDualLogin::Link.where(active_user_id: mine.id)
      expect(my_rows.pluck(:dormant_user_id)).to eq([work.id])

      # His browser works the same way round.
      cookies[:_t] = his_browser
      expect(current_user_id).to eq(work.id)
      switch_to(mine.id)
      expect(response.status).to eq(404)
      switch_to(his.id)
      expect(response.status).to eq(200)
      expect(current_user_id).to eq(his.id)
      switch_to(mine.id)
      expect(response.status).to eq(409)
      expect(UserAuthToken.where(user_id: mine.id).count).to eq(1)
    end

    it "shows each Personal only Work, and shows Work both Personals" do
      sign_in(mine)
      expect(payload_accounts).to eq(work.id => false)

      link_to(work, work_password)
      expect(payload_accounts).to eq(mine.id => true, his.id => false)
    end

    it "keeps my link when his is revoked" do
      sign_in_and_link(mine, work, work_password)
      my_browser = cookies[:_t]
      sign_in_and_link(his, work, work_password)
      his_browser = cookies[:_t]

      revoke!(his, work)

      cookies[:_t] = his_browser
      expect(current_user_id).to eq(work.id)
      switch_to(his.id)
      expect(response.status).not_to eq(200)
      expect(DiscourseDualLogin::Link.where(dormant_user_id: his.id).count).to eq(0)

      cookies[:_t] = my_browser
      switch_to(mine.id)
      expect(response.status).to eq(200)
      switch_to(work.id)
      expect(response.status).to eq(200)
      expect(current_user_id).to eq(work.id)
    end
  end

  describe "a browser holding A, B and C with links A–B and B–C" do
    fab!(:a) { dual_login_user(:alice) }
    fab!(:b) { dual_login_user(:bob) }
    fab!(:c) { dual_login_user(:carol) }

    before do
      pair!(a, b)
      pair!(b, c)
    end

    # Signs in as A, adds B, then C from B. The browser ends up as A.
    def hold_all_three
      sign_in_and_link(a, b, dual_login_password(:bob))
      link_to(c, dual_login_password(:carol))
      expect(response.status).to eq(200)
      switch_to(b.id)
      expect(response.status).to eq(200)
      switch_to(a.id)
      expect(response.status).to eq(200)
      expect(current_user_id).to eq(a.id)
    end

    it "never switches straight from A to C" do
      hold_all_three
      expect(payload_accounts).to eq(b.id => true)
      tokens = UserAuthToken.where(user_id: c.id).pluck(:id)

      switch_to(c.id)
      expect(response.status).to eq(409)
      expect(current_user_id).to eq(a.id)
      expect(UserAuthToken.where(user_id: c.id).pluck(:id)).to eq(tokens)

      # Through B it works, one link at a time.
      switch_to(b.id)
      switch_to(c.id)
      expect(response.status).to eq(200)
      expect(current_user_id).to eq(c.id)
    end

    it "signs out of B and C when A–B is revoked, since C was only reachable through B" do
      hold_all_three
      revoke!(a, b)

      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(UserAuthToken.where(user_id: [b.id, c.id]).count).to eq(0)
      expect(current_user_id).to eq(a.id)
    end

    it "keeps B and C when A–B is revoked in a browser using B" do
      hold_all_three
      switch_to(b.id)
      revoke!(a, b)

      expect(current_user_id).to eq(b.id)
      expect(DiscourseDualLogin::Link.pluck(:dormant_user_id)).to eq([c.id])
      switch_to(c.id)
      expect(response.status).to eq(200)
    end

    it "logs out of C along with B" do
      hold_all_three
      delete "/jtech-dual-login/link.json", params: { user_id: b.id }
      expect(response.status).to eq(200)
      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(UserAuthToken.where(user_id: c.id).count).to eq(0)
      expect(current_user_id).to eq(a.id)
    end

    it "signs the browser out of every account when it logs out" do
      hold_all_three
      delete "/session/#{a.username}.json"
      expect(DiscourseDualLogin::Link.where.not(active_token_id: nil).count).to eq(0)

      Jobs::DualLoginSweep.new.execute({})
      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(UserAuthToken.where(user_id: [b.id, c.id]).count).to eq(0)
    end

    it "drops C once B's sessions end, at the next sweep" do
      hold_all_three
      b.reload.update!(password: "A-whole-new-password-77!")
      expect(DiscourseDualLogin::Link.pluck(:dormant_user_id)).to eq([c.id])

      Jobs::DualLoginSweep.new.execute({})
      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(current_user_id).to eq(a.id)
    end

    it "drops B and C when B is suspended, at the next sweep" do
      hold_all_three
      b.update!(suspended_till: 1.year.from_now, suspended_at: Time.zone.now)
      Jobs::DualLoginSweep.new.execute({})
      expect(DiscourseDualLogin::Link.count).to eq(0)
    end

    it "locks every account the browser holds before switching" do
      hold_all_three
      DiscourseDualLogin::AccountsController
        .any_instance
        .expects(:lock_dual_login_users!)
        .with { |ids| ids.uniq.sort == [a.id, b.id, c.id].sort }
        .returns(Set[a.id, b.id, c.id])
      switch_to(b.id)
      expect(response.status).to eq(200)
      expect(current_user_id).to eq(b.id)
    end
  end
end
