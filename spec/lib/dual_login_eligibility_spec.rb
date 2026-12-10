# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseDualLogin::Eligibility do
  fab!(:member) { dual_login_user(:alice) }
  fab!(:admin)

  it "accepts an active member in good standing" do
    expect(described_class.reason(member)).to be_nil
  end

  {
    staff: ->(u) { u.update!(moderator: true) },
    staged: ->(u) { u.update!(staged: true) },
    inactive: ->(u) { u.update!(active: false) },
    unconfirmed: ->(u) { u.email_tokens.update_all(confirmed: false) },
    not_approved: ->(u) do
      SiteSetting.must_approve_users = true
      u.update_columns(approved: false)
    end,
    suspended: ->(u) { u.update!(suspended_till: 1.year.from_now, suspended_at: Time.zone.now) },
    silenced: ->(u) { u.update!(silenced_till: 1.year.from_now) },
  }.each do |reason, change|
    it "refuses #{reason} accounts" do
      change.call(member)
      expect(described_class.reason(member.reload)).to eq(reason)
    end
  end

  it "refuses admins, bots, the system account and nobody" do
    expect(described_class.reason(admin)).to eq(:staff)
    expect(described_class.reason(Discourse.system_user)).to eq(:bot)
    expect(described_class.reason(Fabricate(:bot))).to eq(:bot)
    expect(described_class.reason(nil)).to eq(:missing)
  end

  it "refuses developer-email accounts, which core makes admins at sign-in" do
    Rails.configuration.stubs(:developer_emails).returns([member.email])
    expect(described_class.reason(member)).to eq(:developer)
  end

  it "refuses anonymous-mode shadows and anonymized accounts" do
    SiteSetting.allow_anonymous_mode = true
    shadow = AnonymousShadowCreator.get(Fabricate(:user, trust_level: TrustLevel[1]))
    expect(described_class.reason(shadow)).to eq(:anonymous).or eq(:unconfirmed)

    UserAnonymizer.make_anonymous(member, admin)
    expect(described_class.reason(member.reload)).to eq(:anonymized)
  end

  it "answers in batch with a fixed number of queries" do
    users = Array.new(3) { |i| Fabricate(:user).tap(&:activate) }
    described_class.reasons(users.first(1))
    one = track_sql_queries { described_class.reasons(users.first(1)) }.size
    three = track_sql_queries { described_class.reasons(users) }.size
    expect(three).to eq(one)
    expect(described_class.reasons(users)).to eq(users.to_h { |u| [u.id, nil] })
  end

  it "refuses to use a pair while local logins are off or DiscourseConnect is on" do
    enable_dual_login!
    bob = dual_login_user(:bob)
    pair!(member, bob)
    expect { DiscourseDualLogin.ensure_pair_usable!(member, bob) }.not_to raise_error

    SiteSetting.enable_local_logins = false
    expect { DiscourseDualLogin.ensure_pair_usable!(member, bob) }.to raise_error(
      DiscourseDualLogin::Error,
      "local_logins_off",
    )
  end
end
