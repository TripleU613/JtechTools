# frozen_string_literal: true

module DiscourseModElections
  # Two accounts an admin linked directly for dual login are one person: no
  # ballot or candidacy for both, and neither ranks the other. Only direct
  # links count. Two accounts that are each linked to a third (a personal
  # account each, sharing a work account) are still two people. This holds
  # while the link exists, whatever the dual login switch says, because
  # refusing a second vote is the safe direction.
  module Pairs
    def self.linked_ids(user_id)
      ::DiscourseDualLogin::Grant.linked_ids(user_id)
    end

    # Call under the election's lock.
    def self.linked_voted?(linked_ids, election)
      return false if linked_ids.empty?
      Ballot.counted.where(election_id: election.id, user_id: linked_ids).exists?
    end

    # Call under the election's lock.
    def self.linked_running?(linked_ids, election)
      return false if linked_ids.empty?
      Candidate.running.where(election_id: election.id, user_id: linked_ids).exists?
    end

    # Before two accounts are linked, with both users locked. Running and
    # voting lock only the election, so the unfinished elections are locked
    # here too (users → elections, the only order anything takes them in):
    # otherwise a ballot cast while the link is being made would be missed by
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
