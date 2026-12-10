# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseDualLogin::Grant do
  fab!(:alice) { dual_login_user(:alice) }
  fab!(:bob) { dual_login_user(:bob) }
  fab!(:carol) { dual_login_user(:carol) }

  before { enable_dual_login! }

  # The mirror key is deferred to commit, which a transactional example never
  # reaches; make it check each statement instead.
  def check_mirror_now
    DB.exec("SET CONSTRAINTS fk_jtech_dual_login_grants_mirror IMMEDIATE")
  end

  it "writes two mirrored rows" do
    pair!(alice, bob)
    expect(described_class.pluck(:user_id, :partner_user_id)).to contain_exactly(
      [alice.id, bob.id],
      [bob.id, alice.id],
    )
    expect(described_class.partner_id(alice.id)).to eq(bob.id)
    expect(described_class.partner_id(bob.id)).to eq(alice.id)
  end

  it "refuses a second pair for either account, and chains" do
    pair!(alice, bob)
    [[alice, carol], [carol, bob], [bob, carol]].each do |a, b|
      expect { pair!(a, b) }.to raise_error(DiscourseDualLogin::Error) { |e|
        expect(e.reason).to eq(:already_paired)
      }
    end
    expect(described_class.count).to eq(2)
  end

  it "refuses an account paired with itself, in the database too" do
    expect { pair!(alice, alice) }.to raise_error(DiscourseDualLogin::Error)
    expect {
      described_class.insert_all!(
        [
          {
            user_id: alice.id,
            partner_user_id: alice.id,
            created_at: Time.zone.now,
            updated_at: Time.zone.now,
          },
        ],
      )
    }.to raise_error(ActiveRecord::StatementInvalid, /not_self/)
  end

  it "refuses a row without its mirror" do
    check_mirror_now
    expect { described_class.create!(user_id: alice.id, partner_user_id: bob.id) }.to raise_error(
      ActiveRecord::InvalidForeignKey,
    )
  end

  it "deletes the mirror with either row" do
    pair!(alice, bob)
    check_mirror_now
    described_class.where(user_id: alice.id).delete_all
    expect(described_class.count).to eq(0)
  end

  it "goes when either account is deleted" do
    pair!(alice, bob)
    UserDestroyer.new(Discourse.system_user).destroy(bob)
    expect(described_class.count).to eq(0)
  end

  it "re-checks eligibility on the rows it reads" do
    stale = User.find(bob.id)
    bob.update!(moderator: true)
    expect { pair!(alice, stale) }.to raise_error(DiscourseDualLogin::Error) { |e|
      expect(e.reason).to eq(:ineligible)
    }
  end
end
