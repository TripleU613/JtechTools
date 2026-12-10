# frozen_string_literal: true

module DiscourseModElections
  # Accounts an admin paired for dual login are one person: one ballot and
  # one candidacy between them. This holds while the pair exists, whatever
  # the dual login switch says, because refusing a second vote is the safe
  # direction.
  module Pairs
    def self.partner_id(user_id)
      ::DiscourseDualLogin::Grant.partner_id(user_id)
    end

    # Call under the election's lock.
    def self.partner_voted?(partner_id, election)
      Ballot.counted.where(election_id: election.id, user_id: partner_id).exists?
    end

    # Call under the election's lock.
    def self.partner_running?(partner_id, election)
      Candidate.running.where(election_id: election.id, user_id: partner_id).exists?
    end

    # Before two accounts are paired, with both users locked. Running and
    # voting lock only the election, so the unfinished elections are locked
    # here too (users → elections, the only order anything takes them in):
    # otherwise a ballot cast while the pair is being made would be missed by
    # both checks.
    def self.pairing_conflict(a_id, b_id)
      ids = Election.unfinished.order(:id).lock.pluck(:id)
      return nil if ids.empty?

      both_voted =
        Ballot
          .counted
          .where(election_id: Election.where(id: ids, previewed_at: nil).select(:id))
          .where(user_id: [a_id, b_id])
          .group(:election_id)
          .having("COUNT(DISTINCT user_id) = 2")
          .exists?
      return :both_voted if both_voted

      both_running =
        Candidate
          .running
          .where(election_id: ids, user_id: [a_id, b_id])
          .group(:election_id)
          .having("COUNT(DISTINCT user_id) = 2")
          .exists?
      :both_running if both_running
    end
  end
end
