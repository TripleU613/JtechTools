# frozen_string_literal: true

module DiscourseDualLogin
  # Who can be in a pair. Every check returns why not, or nil. There is no
  # setting to loosen any of it: a staff account in a pair would let a member's
  # browser session become a staff session without the staff login checks.
  module Eligibility
    REASONS = %i[
      missing
      bot
      staff
      developer
      staged
      inactive
      unconfirmed
      not_approved
      suspended
      silenced
      anonymous
      anonymized
    ].freeze

    def self.reason(user)
      reasons([user]).values.first || (user.nil? ? :missing : nil)
    end

    # A fixed number of queries, whatever the count.
    def self.reasons(users)
      users = users.compact
      return {} if users.empty?

      ids = users.map(&:id)
      emails = UserEmail.where(user_id: ids, primary: true).pluck(:user_id, :email).to_h
      unconfirmed = unconfirmed_ids(ids, emails)
      shadows = AnonymousUser.where(user_id: ids).pluck(:user_id).to_set
      anonymized = anonymized_ids(ids)

      users.each_with_object({}) do |user, result|
        result[user.id] = basic_reason(user, emails[user.id], unconfirmed) ||
          (:anonymous if shadows.include?(user.id)) || (:anonymized if anonymized.include?(user.id))
      end
    end

    def self.basic_reason(user, email, unconfirmed)
      return :bot unless user.human?
      return :staff if user.staff?
      # Core's log_on_user makes these accounts admins at sign-in.
      return :developer if Developer.configured_email?(email)
      return :staged if user.staged?
      return :inactive unless user.active?
      return :unconfirmed if unconfirmed.include?(user.id)
      return :not_approved if SiteSetting.must_approve_users? && !user.approved?
      return :suspended if user.suspended?
      :silenced if user.silenced?
    end

    # Core's User#email_confirmed?, for many users at once.
    def self.unconfirmed_ids(ids, emails)
      with_tokens = EmailToken.where(user_id: ids).distinct.pluck(:user_id).to_set
      confirmed =
        EmailToken
          .where(user_id: ids, confirmed: true)
          .pluck(:user_id, :email)
          .map { |id, email| [id, email.to_s.downcase] }
          .to_set
      external =
        SingleSignOnRecord
          .where(user_id: ids)
          .pluck(:user_id, :external_email)
          .map { |id, email| [id, email.to_s.downcase] }
          .to_set

      ids
        .select do |id|
          key = [id, emails[id].to_s.downcase]
          with_tokens.include?(id) && !confirmed.include?(key) && !external.include?(key)
        end
        .to_set
    end
    private_class_method :unconfirmed_ids

    private_class_method :basic_reason

    # Anonymizing leaves an account active, so the staff log is what says.
    def self.anonymized_ids(user_ids)
      UserHistory
        .where(action: UserHistory.actions[:anonymize_user], target_user_id: user_ids)
        .distinct
        .pluck(:target_user_id)
        .to_set
    end
  end
end
