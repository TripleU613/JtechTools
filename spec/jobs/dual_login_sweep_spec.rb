# frozen_string_literal: true

require "rails_helper"

RSpec.describe Jobs::DualLoginSweep do
  fab!(:alice) { dual_login_user(:alice) }
  fab!(:bob) { dual_login_user(:bob) }
  fab!(:carol) { dual_login_user(:carol) }

  before do
    enable_dual_login!
    pair!(alice, bob)
  end

  # A link made the way the exchange makes one: Bob in use, Alice dormant.
  def make_link(linked_at: Time.zone.now)
    active = UserAuthToken.generate!(user_id: bob.id)
    dormant = UserAuthToken.generate!(user_id: alice.id)
    DiscourseDualLogin::Link.create!(
      active_token_id: active.id,
      active_user_id: bob.id,
      dormant_token_id: dormant.id,
      dormant_user_id: alice.id,
      linked_at: linked_at,
    )
  end

  # One browser using `active` and holding each of `held`.
  def make_browser(active, *held)
    token = UserAuthToken.generate!(user_id: active.id)
    held.map do |user|
      DiscourseDualLogin::Link.create!(
        active_token_id: token.id,
        active_user_id: active.id,
        dormant_token_id: UserAuthToken.generate!(user_id: user.id).id,
        dormant_user_id: user.id,
        linked_at: Time.zone.now,
      )
    end
  end

  def sweep
    described_class.new.execute({})
  end

  describe "a browser holding several accounts" do
    it "ends only the account whose session ran out" do
      pair!(bob, carol)
      to_alice, to_carol = make_browser(bob, alice, carol)
      UserAuthToken.where(id: to_alice.dormant_token_id).update_all(
        rotated_at: (SiteSetting.maximum_session_age + 1).hours.ago,
      )
      sweep
      expect(DiscourseDualLogin::Link.pluck(:id)).to eq([to_carol.id])
      expect(dual_login_log("jtech_dual_login_end").sole.details).to include("expired")
    end

    it "ends what was only reachable through a revoked link, and keeps the rest" do
      pair!(bob, carol)
      to_bob, to_carol = make_browser(alice, bob, carol)
      other_browser = make_browser(bob, carol)
      DiscourseDualLogin::Grant.delete_pair!(alice.id, bob.id)

      sweep

      expect(DiscourseDualLogin::Link.exists?(to_bob.id)).to eq(false)
      expect(DiscourseDualLogin::Link.exists?(to_carol.id)).to eq(false)
      expect(DiscourseDualLogin::Link.pluck(:id)).to eq(other_browser.map(&:id))
      expect(dual_login_log("jtech_dual_login_end").count).to eq(2)
    end

    it "ends everything when the account in use can't use dual login" do
      pair!(bob, carol)
      make_browser(bob, alice, carol)
      bob.update!(silenced_till: 1.year.from_now)
      sweep
      expect(DiscourseDualLogin::Link.count).to eq(0)
    end

    it "ends everything in a browser that signed out" do
      pair!(bob, carol)
      rows = make_browser(bob, alice, carol)
      UserAuthToken.find(rows.first.active_token_id).destroy!
      sweep
      expect(DiscourseDualLogin::Link.count).to eq(0)
      expect(UserAuthToken.where(user_id: [alice.id, carol.id]).count).to eq(0)
    end
  end

  it "keeps healthy links" do
    link = make_link
    sweep
    expect(DiscourseDualLogin::Link.exists?(link.id)).to eq(true)
    expect(dual_login_log("jtech_dual_login_end").count).to eq(0)
  end

  it "ends links whose browser signed out, without logging" do
    link = make_link
    UserAuthToken.find(link.active_token_id).destroy!
    sweep
    expect(UserAuthToken.exists?(link.dormant_token_id)).to eq(false)
    expect(dual_login_log("jtech_dual_login_end").count).to eq(0)
  end

  {
    "dormant token too old" => ->(link) do
      UserAuthToken.where(id: link.dormant_token_id).update_all(
        rotated_at: (SiteSetting.maximum_session_age + 1).hours.ago,
      )
    end,
    "unpaired" => ->(_link) { DiscourseDualLogin::Grant.delete_all },
  }.each do |what, change|
    it "ends links that are #{what}, and logs it" do
      link = make_link
      change.call(link)
      sweep
      expect(DiscourseDualLogin::Link.exists?(link.id)).to eq(false)
      expect(dual_login_log("jtech_dual_login_end").count).to eq(1)
    end
  end

  %i[suspended silenced staff].each do |kind|
    it "ends links with a #{kind} account" do
      link = make_link
      case kind
      when :suspended
        alice.update!(suspended_till: 1.year.from_now, suspended_at: Time.zone.now)
      when :silenced
        bob.update!(silenced_till: 1.year.from_now)
      when :staff
        alice.update!(moderator: true)
      end
      sweep
      expect(DiscourseDualLogin::Link.exists?(link.id)).to eq(false)
      expect(dual_login_log("jtech_dual_login_end").last.details).to include("ineligible:")
    end
  end

  it "ends every link while the module or the master is off, or local logins are off" do
    [
      -> { SiteSetting.dual_login_enabled = false },
      -> { SiteSetting.jtech_enabled = false },
      -> { SiteSetting.enable_local_logins = false },
    ].each do |change|
      enable_dual_login!
      SiteSetting.enable_local_logins = true
      link = make_link
      change.call
      sweep
      expect(DiscourseDualLogin::Link.exists?(link.id)).to eq(false)
    end
  end

  it "ends each link on its own, so one failing re-check doesn't keep the others" do
    first = make_link
    second = make_link
    UserAuthToken.where(id: [first.dormant_token_id, second.dormant_token_id]).update_all(
      rotated_at: (SiteSetting.maximum_session_age + 1).hours.ago,
    )
    UserAuthToken.where(id: second.dormant_token_id).delete_all
    sweep
    expect(DiscourseDualLogin::Link.count).to eq(0)
    expect(UserAuthToken.exists?(first.dormant_token_id)).to eq(false)
  end

  it "runs a fixed number of queries per kind of check" do
    make_link
    sweep
    one = track_sql_queries { sweep }.size
    3.times { make_link }
    many = track_sql_queries { sweep }.size
    expect(many).to eq(one)
  end

  describe Jobs::DualLoginEndAll do
    it "ends every link made before the cutoff, even with the feature back on" do
      old = make_link(linked_at: 1.minute.ago)
      cutoff = Time.zone.now
      fresh = make_link(linked_at: 1.minute.from_now)
      described_class.new.execute(reason: "disabled", before: cutoff.iso8601(6))
      expect(DiscourseDualLogin::Link.exists?(old.id)).to eq(false)
      expect(DiscourseDualLogin::Link.exists?(fresh.id)).to eq(true)
    end

    it "is enqueued when either switch is turned off" do
      expect_enqueued_with(job: :dual_login_end_all) { SiteSetting.dual_login_enabled = false }
      SiteSetting.dual_login_enabled = true
      expect_enqueued_with(job: :dual_login_end_all) { SiteSetting.jtech_enabled = false }
    end
  end
end
