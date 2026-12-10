# frozen_string_literal: true

module DiscourseDualLogin
  # Ends links. Destroying the dormant token is what ends one: the row goes
  # with it through its foreign key, and the token was the only way back into
  # that account. The account in use stays signed in.
  module Ender
    # Each link in its own short transaction (or the caller's), so a job never
    # holds many users' row locks at once. Locks users → token → link, the same
    # order as an exchange. A caller that already holds locks must hold every
    # user of these links, or none.
    def self.end_links!(links, reason:, actor: nil)
      ended = 0
      links.each do |link|
        User.transaction do
          User
            .where(id: [link.active_user_id, link.dormant_user_id].sort)
            .order(:id)
            .lock
            .pluck(:id)
          token = UserAuthToken.lock.find_by(id: link.dormant_token_id)
          current = Link.lock.find_by(id: link.id)
          next if current.nil? || current.dormant_token_id != link.dormant_token_id

          token ? token.destroy! : current.destroy!
          ended += 1

          if reason
            AuditLog.record!(
              "jtech_dual_login_end",
              acting_user: actor || Discourse.system_user,
              target_user: User.find_by(id: link.dormant_user_id),
              reason: reason,
            )
          end
        end
      end
      ended
    end

    # Ends every held account its browser can no longer reach from the
    # account in use. Switching only crosses a live link between two eligible
    # accounts that are both held, so whatever isn't joined to the account in
    # use that way is unreachable. `rows` must be every row of each browser it
    # names. With `log`, each end is logged with why.
    def self.prune!(rows, log: true)
      ended = 0
      unreachable(rows).each do |link, reason|
        ended += end_links!([link], reason: log ? reason : nil)
      end
      ended
    end

    # Every browser that holds one of these accounts.
    def self.prune_for_users!(user_ids, log: true)
      prune!(Link.browsers_holding(user_ids).to_a, log: log)
    end

    # [link, reason] for each row to end. A fixed number of queries, however
    # many browsers. The reason is nil for a browser that signed out, which
    # needs no log entry.
    def self.unreachable(rows)
      return [] if rows.empty?

      user_ids = rows.flat_map { |l| [l.active_user_id, l.dormant_user_id] }.uniq
      reasons = Eligibility.reasons(User.where(id: user_ids).to_a)
      user_ids.each { |id| reasons[id] = :missing unless reasons.key?(id) }
      usable = Link.usable.where(id: rows.map(&:id)).pluck(:id).to_set
      edges = Hash.new { |hash, key| hash[key] = Set.new }
      Grant
        .where(user_id: user_ids, partner_user_id: user_ids)
        .pluck(:user_id, :partner_user_id)
        .each { |a, b| edges[a] << b }

      result = []
      rows
        .group_by(&:active_token_id)
        .each do |token_id, browser|
          if token_id.nil?
            browser.each { |link| result << [link, nil] }
            next
          end

          active_ids = browser.map(&:active_user_id).uniq
          active_id = active_ids.first
          held = browser.select { |l| usable.include?(l.id) }.map(&:dormant_user_id).to_set
          reached = Set[active_id]
          if active_ids.size == 1 && reasons[active_id].nil?
            queue = [active_id]
            while (id = queue.shift)
              edges[id].each do |next_id|
                next if reached.include?(next_id) || !held.include?(next_id) || reasons[next_id]
                reached << next_id
                queue << next_id
              end
            end
          end

          browser.each do |link|
            next if reached.include?(link.dormant_user_id)
            result << [link, end_reason(link, usable, reasons)]
          end
        end
      result
    end

    def self.end_reason(link, usable, reasons)
      return "expired" unless usable.include?(link.id)
      reason = reasons[link.active_user_id] || reasons[link.dormant_user_id]
      reason ? "ineligible:#{reason}" : "no_grant"
    end
    private_class_method :end_reason

    # Removes every link of the account (an admin anonymized it, say) and
    # every held account its browsers can't reach without it.
    def self.end_all_for!(user_id, reason:)
      linked_ids = Grant.linked_ids(user_id)
      return 0 if linked_ids.empty? && !Link.browsers_holding([user_id]).exists?

      User.transaction do
        User.where(id: [user_id, *linked_ids].uniq.sort).order(:id).lock.pluck(:id)
        Grant.delete_all_for!(user_id)
      end

      ended = prune_for_users!([user_id], log: false)
      AuditLog.record!(
        "jtech_dual_login_end",
        acting_user: Discourse.system_user,
        target_user: User.find_by(id: user_id),
        reason: reason,
        linked_user_ids: linked_ids.join(","),
        links_ended: ended,
      )
      ended
    end
  end
end
