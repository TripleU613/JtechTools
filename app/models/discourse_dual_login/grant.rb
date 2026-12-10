# frozen_string_literal: true

module ::DiscourseDualLogin
  # An admin's pairing of two accounts, stored as two mirrored rows so either
  # account finds its partner with one indexed lookup.
  class Grant < ActiveRecord::Base
    self.table_name = "jtech_dual_login_grants"

    belongs_to :user
    belongs_to :partner_user, class_name: "User"
    belongs_to :granted_by, class_name: "User", optional: true

    def self.partner_id(user_id)
      where(user_id: user_id).pick(:partner_user_id)
    end

    def self.pair_exists?(a_id, b_id)
      where(user_id: a_id, partner_user_id: b_id).exists?
    end

    # Call with both users' rows locked (id order). The caller's eligibility
    # check ran before the locks, so it runs again on rows read under them.
    def self.create_pair!(a, b, by:)
      raise Error.new(:same_user) if a.id == b.id

      [a, b].each do |user|
        fresh = User.uncached { User.find_by(id: user.id) }
        reason = Eligibility.reason(fresh)
        raise Error.new(:ineligible, username: user.username, reason: reason) if reason
      end

      conflict = ::DiscourseModElections::Pairs.pairing_conflict(a.id, b.id)
      raise Error.new(conflict) if conflict

      # A savepoint, so a unique violation leaves the caller's transaction
      # usable for the lookup below.
      transaction(requires_new: true) do
        now = Time.zone.now
        rows =
          [[a.id, b.id], [b.id, a.id]].map do |user_id, partner_id|
            {
              user_id: user_id,
              partner_user_id: partner_id,
              granted_by_id: by&.id,
              created_at: now,
              updated_at: now,
            }
          end
        insert_all!(rows)
      end
    rescue ActiveRecord::RecordNotUnique
      taken = where(user_id: [a.id, b.id]).pick(:user_id)
      raise Error.new(:already_paired, username: (taken == b.id ? b : a).username)
    end

    def self.delete_pair!(a_id, b_id)
      where(user_id: [a_id, b_id], partner_user_id: [a_id, b_id]).delete_all
    end
  end
end

# == Schema Information
#
# Table name: jtech_dual_login_grants
#
#  id              :bigint           not null, primary key
#  user_id         :integer          not null
#  partner_user_id :integer          not null
#  granted_by_id   :integer
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#
# Indexes
#
#  idx_jtech_dual_login_grants_mirror_key             (partner_user_id,user_id) UNIQUE
#  index_jtech_dual_login_grants_on_granted_by_id     (granted_by_id)
#  index_jtech_dual_login_grants_on_partner_user_id   (partner_user_id) UNIQUE
#  index_jtech_dual_login_grants_on_user_id           (user_id) UNIQUE
#
