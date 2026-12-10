# frozen_string_literal: true

require "rails_helper"

# Two accounts linked directly for dual login are one person in an election:
# they can't both vote or both run, and neither ranks the other. Accounts
# linked only through a third account are separate people.
RSpec.describe DiscourseModElections::Pairs do
  fab!(:admin)
  fab!(:moderator) do
    Fabricate(
      :moderator,
      trust_level: TrustLevel[3],
      created_at: 1.year.ago,
      refresh_auto_groups: true,
    )
  end
  fab!(:alice) { member }
  fab!(:bob) { member }
  fab!(:other) { member }
  fab!(:carol) { member }

  def member
    Fabricate(
      :user,
      trust_level: TrustLevel[2],
      created_at: 1.year.ago,
      refresh_auto_groups: true,
    ).tap(&:activate)
  end

  let(:voting) { DiscourseModElections::Voting }
  let(:nominations) { DiscourseModElections::Nominations }

  before do
    SiteSetting.jtech_enabled = true
    SiteSetting.mod_elections_enabled = true
    enable_dual_login!
  end

  def start_election
    DiscourseModElections::Lifecycle.create!(
      admin,
      seats: 1,
      nominations_open_at: 1.minute.ago,
      voting_open_at: 3.days.from_now,
      voting_close_at: 6.days.from_now,
    )
  end

  def next_phase(election)
    DiscourseModElections::Lifecycle.end_phase!(election, admin)
    election.reload
  end

  def reason_for
    yield
    nil
  rescue DiscourseModElections::Error => e
    e.reason
  end

  describe "voting" do
    let!(:election) { start_election }
    let!(:candidate) { nominations.run!(other, election, "") }
    let(:mod_candidate) { election.candidates.find_by(user: moderator) }

    before { next_phase(election) }

    it "refuses a linked account's ballot once one account has voted" do
      pair!(alice, bob)
      voting.cast!(alice, election, [candidate.id])
      expect(reason_for { voting.cast!(bob, election, [candidate.id]) }).to eq(
        :linked_account_voted,
      )
    end

    it "does not restore a ballot while a linked account holds a live one" do
      voting.cast!(alice, election, [candidate.id])
      voting.cast!(bob, election, [candidate.id])
      next_phase(election)
      voting.void!(DiscourseModElections::Ballot.find_by(user: bob), "One person", admin)

      pair!(alice, bob)
      ballot = DiscourseModElections::Ballot.find_by(user: bob)
      expect(reason_for { voting.restore!(ballot, admin) }).to eq(:linked_account_voted)

      voting.void!(DiscourseModElections::Ballot.find_by(user: alice), "Keep the other", admin)
      expect(reason_for { voting.restore!(ballot.reload, admin) }).to be_nil
    end

    it "treats ranking a linked account as voting for yourself" do
      pair!(alice, other)
      expect(reason_for { voting.cast!(alice, election, [candidate.id]) }).to eq(:self_vote)
    end

    it "leaves accounts without links alone" do
      voting.cast!(alice, election, [candidate.id])
      expect(reason_for { voting.cast!(bob, election, [candidate.id]) }).to be_nil
    end

    it "holds while the link exists even with dual login switched off" do
      pair!(alice, bob)
      SiteSetting.dual_login_enabled = false
      voting.cast!(alice, election, [candidate.id])
      expect(reason_for { voting.cast!(bob, election, [candidate.id]) }).to eq(
        :linked_account_voted,
      )
    end

    it "checks every link of an account" do
      pair!(alice, bob)
      pair!(alice, carol)
      voting.cast!(carol, election, [candidate.id])
      expect(reason_for { voting.cast!(alice, election, [candidate.id]) }).to eq(
        :linked_account_voted,
      )
    end

    it "counts two accounts linked only through a shared one as two people" do
      pair!(alice, bob)
      pair!(carol, bob)
      voting.cast!(alice, election, [candidate.id])
      expect(reason_for { voting.cast!(carol, election, [candidate.id]) }).to be_nil
      expect(reason_for { voting.cast!(bob, election, [candidate.id]) }).to eq(
        :linked_account_voted,
      )
    end

    it "does not link two accounts that both hold live ballots" do
      voting.cast!(alice, election, [candidate.id])
      voting.cast!(bob, election, [candidate.id])
      expect { pair!(alice, bob) }.to raise_error(DiscourseDualLogin::Error) { |e|
        expect(e.reason).to eq(:both_voted)
      }
      expect(DiscourseDualLogin::Grant.count).to eq(0)
    end
  end

  describe "running" do
    let!(:election) { start_election }

    it "refuses a linked account's candidacy while the other runs" do
      pair!(alice, bob)
      nominations.run!(alice, election, "")
      expect(reason_for { nominations.run!(bob, election, "") }).to eq(:linked_account_running)
    end

    it "does not reinstate a linked account while the other runs" do
      nominations.run!(alice, election, "")
      bob_candidate = nominations.run!(bob, election, "")
      nominations.disqualify!(bob_candidate, "Same person", admin)
      pair!(alice, bob)

      expect(reason_for { nominations.reinstate!(bob_candidate, admin) }).to eq(
        :linked_account_running,
      )
    end

    it "lets two accounts linked only through a shared one both run, and rank each other" do
      pair!(alice, bob)
      pair!(carol, bob)
      nominations.run!(alice, election, "")
      expect(reason_for { nominations.run!(carol, election, "") }).to be_nil
      expect(reason_for { nominations.run!(bob, election, "") }).to eq(:linked_account_running)

      next_phase(election)
      alice_candidate = election.candidates.find_by(user: alice)
      carol_candidate = election.candidates.find_by(user: carol)
      expect(reason_for { voting.cast!(carol, election, [alice_candidate.id]) }).to be_nil
      expect(reason_for { voting.cast!(bob, election, [carol_candidate.id]) }).to eq(:self_vote)
    end

    it "does not link two accounts that are both running" do
      nominations.run!(alice, election, "")
      nominations.run!(bob, election, "")
      expect { pair!(alice, bob) }.to raise_error(DiscourseDualLogin::Error) { |e|
        expect(e.reason).to eq(:both_running)
      }
    end
  end

  it "locks the unfinished elections while linking" do
    election = start_election
    queries = track_sql_queries { pair!(alice, bob) }
    expect(queries.join("\n")).to match(/FROM "jtech_elections".*FOR UPDATE/m)
    expect(election.reload).to be_present
  end
end
