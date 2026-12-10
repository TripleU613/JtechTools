# frozen_string_literal: true

require "rails_helper"

# Accounts paired for dual login are one person in an election: one ballot
# and one candidacy between them.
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

    it "refuses the partner's ballot once one account has voted" do
      pair!(alice, bob)
      voting.cast!(alice, election, [candidate.id])
      expect(reason_for { voting.cast!(bob, election, [candidate.id]) }).to eq(
        :linked_account_voted,
      )
    end

    it "does not restore a ballot while the partner holds a live one" do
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

    it "treats ranking the partner as voting for yourself" do
      pair!(alice, other)
      expect(reason_for { voting.cast!(alice, election, [candidate.id]) }).to eq(:self_vote)
    end

    it "leaves accounts without a pair alone" do
      voting.cast!(alice, election, [candidate.id])
      expect(reason_for { voting.cast!(bob, election, [candidate.id]) }).to be_nil
    end

    it "holds while the pair exists even with dual login switched off" do
      pair!(alice, bob)
      SiteSetting.dual_login_enabled = false
      voting.cast!(alice, election, [candidate.id])
      expect(reason_for { voting.cast!(bob, election, [candidate.id]) }).to eq(
        :linked_account_voted,
      )
    end

    it "does not pair two accounts that both hold live ballots" do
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

    it "refuses the partner's candidacy while the other runs" do
      pair!(alice, bob)
      nominations.run!(alice, election, "")
      expect(reason_for { nominations.run!(bob, election, "") }).to eq(:linked_account_running)
    end

    it "does not reinstate the partner while the other runs" do
      nominations.run!(alice, election, "")
      bob_candidate = nominations.run!(bob, election, "")
      nominations.disqualify!(bob_candidate, "Same person", admin)
      pair!(alice, bob)

      expect(reason_for { nominations.reinstate!(bob_candidate, admin) }).to eq(
        :linked_account_running,
      )
    end

    it "does not pair two accounts that are both running" do
      nominations.run!(alice, election, "")
      nominations.run!(bob, election, "")
      expect { pair!(alice, bob) }.to raise_error(DiscourseDualLogin::Error) { |e|
        expect(e.reason).to eq(:both_running)
      }
    end
  end

  it "locks the unfinished elections while pairing" do
    election = start_election
    queries = track_sql_queries { pair!(alice, bob) }
    expect(queries.join("\n")).to match(/FROM "jtech_elections".*FOR UPDATE/m)
    expect(election.reload).to be_present
  end
end
