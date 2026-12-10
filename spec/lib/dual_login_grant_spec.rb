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
    expect(described_class.linked_ids(alice.id)).to eq([bob.id])
    expect(described_class.linked_ids(bob.id)).to eq([alice.id])
  end

  it "links an account to several others without linking those to each other" do
    pair!(alice, bob)
    pair!(alice, carol)

    expect(described_class.linked_ids(alice.id)).to contain_exactly(bob.id, carol.id)
    expect(described_class.linked_ids(bob.id)).to eq([alice.id])
    expect(described_class.linked_ids(carol.id)).to eq([alice.id])
    expect(described_class.pair_exists?(bob.id, carol.id)).to eq(false)
  end

  it "refuses the same two accounts twice, either way round" do
    pair!(alice, bob)
    [[alice, bob], [bob, alice]].each do |a, b|
      expect { pair!(a, b) }.to raise_error(DiscourseDualLogin::Error) { |e|
        expect(e.reason).to eq(:already_linked_accounts)
      }
    end
    expect(described_class.count).to eq(2)
  end

  it "keeps the unordered pair unique in the database too" do
    pair!(alice, bob)
    expect {
      described_class.insert_all!(
        [
          {
            user_id: bob.id,
            partner_user_id: alice.id,
            created_at: Time.zone.now,
            updated_at: Time.zone.now,
          },
        ],
      )
    }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  describe "dual_login_max_accounts" do
    fab!(:dave) { dual_login_user(:dave) }

    before { SiteSetting.dual_login_max_accounts = 2 }

    it "refuses a link that would take either account past the limit" do
      pair!(alice, bob)
      pair!(alice, carol)

      expect { pair!(alice, dave) }.to raise_error(DiscourseDualLogin::Error) { |e|
        expect(e.reason).to eq(:too_many_links)
        expect(e.details[:username]).to eq(alice.username)
      }
      expect { pair!(dave, alice) }.to raise_error(DiscourseDualLogin::Error) { |e|
        expect(e.reason).to eq(:too_many_links)
        expect(e.details[:username]).to eq(alice.username)
      }
      expect(described_class.linked_ids(dave.id)).to be_empty

      # Bob has one link, so it can take another.
      pair!(bob, dave)
      expect(described_class.linked_ids(bob.id)).to contain_exactly(alice.id, dave.id)
    end

    it "keeps links made before the limit was lowered" do
      pair!(alice, bob)
      pair!(alice, carol)
      SiteSetting.dual_login_max_accounts = 1
      expect(described_class.linked_ids(alice.id)).to contain_exactly(bob.id, carol.id)
      expect { pair!(alice, dave) }.to raise_error(DiscourseDualLogin::Error)
    end
  end

  it "deletes one link and leaves the account's others" do
    pair!(alice, bob)
    pair!(alice, carol)
    described_class.delete_pair!(alice.id, bob.id)
    expect(described_class.linked_ids(alice.id)).to eq([carol.id])
    expect(described_class.linked_ids(bob.id)).to be_empty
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
    pair!(alice, carol)
    check_mirror_now
    described_class.where(user_id: alice.id, partner_user_id: bob.id).delete_all
    expect(described_class.pluck(:user_id, :partner_user_id)).to contain_exactly(
      [alice.id, carol.id],
      [carol.id, alice.id],
    )
  end

  it "goes when either account is deleted, leaving the other's other links" do
    pair!(alice, bob)
    pair!(alice, carol)
    UserDestroyer.new(Discourse.system_user).destroy(bob)
    expect(described_class.linked_ids(alice.id)).to eq([carol.id])
  end

  it "re-checks eligibility on the rows it reads" do
    stale = User.find(bob.id)
    bob.update!(moderator: true)
    expect { pair!(alice, stale) }.to raise_error(DiscourseDualLogin::Error) { |e|
      expect(e.reason).to eq(:ineligible)
    }
  end
end
