# frozen_string_literal: true

module ::Jobs
  # The backstop. Every switch re-checks everything under lock, so nothing
  # here is needed to keep a link safe; it tidies up held accounts nobody can
  # switch to any more, so their dormant tokens leave the accounts' device
  # lists.
  class DualLoginSweep < ::Jobs::Scheduled
    every 15.minutes

    def execute(_args)
      links = DiscourseDualLogin::Link

      # While off, it only removes.
      unless DiscourseDualLogin.enabled?
        DiscourseDualLogin::Ender.end_links!(links.all.to_a, reason: "disabled")
        return
      end

      unless DiscourseDualLogin.local_logins?
        DiscourseDualLogin::Ender.end_links!(links.all.to_a, reason: "local_logins_off")
        return
      end

      # In each browser, every held account the account in use can't reach
      # through live links between eligible accounts it holds: signed out
      # through core, sessions run out, links revoked, accounts restricted,
      # and whatever was only reachable through one of those.
      DiscourseDualLogin::Ender.prune!(links.all.to_a)
    end
  end
end
