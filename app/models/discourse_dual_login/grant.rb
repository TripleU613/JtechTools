# frozen_string_literal: true

module ::DiscourseDualLogin
  # An admin's link between two accounts, stored as two mirrored rows so
  # either account finds the accounts it is linked to with one indexed lookup.
  # Links don't chain: A–B and A–C never link B to C.
  class Grant < ActiveRecord::Base
    self.table_name = "jtech_dual_login_grants"

    belongs_to :user
    belongs_to :partner_user, class_name: "User"
    belongs_to :granted_by, class_name: "User", optional: true

    def self.linked_ids(user_id)
      where(user_id: user_id).order(:partner_user_id).pluck(:partner_user_id)
    end

    def self.pair_exists?(a_id, b_id)
      where(user_id: a_id, partner_user_id: b_id).exists?
    end

    # Call with both users' rows locked (id order), so two grants for the
    # same account can't both pass the limit. The caller's eligibility check
    # ran before the locks, so it runs again on rows read under them.
    def self.create_pair!(a, b, by:)
      raise Error.new(:same_user) if a.id == b.id

      [a, b].each do |user|
        fresh = User.uncached { User.find_by(id: user.id) }
        reason = Eligibility.reason(fresh)
        raise Error.new(:ineligible, username: user.username, reason: reason) if reason
      end

      if pair_exists?(a.id, b.id)
        raise Error.new(:already_linked_accounts, first: a.username, second: b.username)
      end

      max = SiteSetting.dual_login_max_accounts
      counts = where(user_id: [a.id, b.id]).group(:user_id).count
      [a, b].each do |user|
        if counts[user.id].to_i >= max
          raise Error.new(:too_many_links, username: user.username, count: max)
        end
      end

      conflict = ::DiscourseModElections::Pairs.pairing_conflict(a.id, b.id)
      raise Error.new(conflict) if conflict

      # A savepoint, so a unique violation leaves the caller's transaction
      # usable.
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
      raise Error.new(:already_linked_accounts, first: a.username, second: b.username)
    end

    def self.delete_pair!(a_id, b_id)
      where(user_id: [a_id, b_id], partner_user_id: [a_id, b_id]).delete_all
    end

    def self.delete_all_for!(user_id)
      where(user_id: user_id).or(where(partner_user_id: user_id)).delete_all
    end
  end
end

# == Schema Information
#
# Table name: jtech_dual_login_grants
#
#  id              :bigint           not null, primary key
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  granted_by_id   :integer
#  partner_user_id :integer          not null
#  user_id         :integer          not null
#
# Indexes
#
#  idx_jtech_dual_login_grants_mirror_key          (partner_user_id,user_id) UNIQUE
#  idx_jtech_dual_login_grants_pair                (user_id,partner_user_id) UNIQUE
#  index_jtech_dual_login_grants_on_granted_by_id  (granted_by_id)
#
# Foreign Keys
#
#  fk_jtech_dual_login_grants_mirror  ([user_id, partner_user_id] => jtech_dual_login_grants[partner_user_id, user_id]) ON DELETE => cascade DEFERRABLE INITIALLY DEFERRED
#  fk_rails_...                       (granted_by_id => users.id) ON DELETE => nullify
#  fk_rails_...                       (partner_user_id => users.id) ON DELETE => cascade
#  fk_rails_...                       (user_id => users.id) ON DELETE => cascade
#
